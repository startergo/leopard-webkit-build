#!/bin/bash
# Regenerates the YouTube-shaped seek test media used by
# tests/offline/webcore/js/{87-mse-seek-unbuffered,88-mse-seek-back-buffered,102-mse-seek-forward-buffered}.html:
#   * VP9 Profile 0, 8-bit 4:2:0 (yuv420p) 320x240 @ 30 fps, 20 s, closed 2 s GOPs
#   * Opus 48 kHz mono, 20 s
#   * DASH WebM: one init segment + 2 s headerless Cluster media segments per track
#     (v-init.webm, v-01..10.webm, a-init.webm, a-01..10.webm + the muxer's tiny trailing a-11.webm)
# The previous media in that directory was VP9 Profile 1 (gbrp, planar RGB) because its
# source was RGB.  YouTube only ever sends Profile 0 yuv420p, and the direct present
# pipeline only converts YUV formats, so the frames of the old media were never shown.
#
# Requires ffmpeg (Homebrew, with libvpx/libopus) in PATH.  Usage:
#   Tools/LeopardMSETests/make_seek_webm_media.sh [output-dir]
# (default: <outer repo>/tests/offline/webcore/js/media/seek, found relative to this tree).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$HERE/../../../tests/offline/webcore/js/media/seek}"
mkdir -p "$OUT"
TMP="$(mktemp -d /tmp/seekwebm.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"

# ---- video: VP9 profile 0, yuv420p, 2 s GOP ----------------------------------------------
# Explicit -pix_fmt yuv420p keeps libvpx-vp9 on Profile 0 (testsrc2 is yuv420p already, but
# RGB lavfi sources silently produce Profile 1).  -g/-keyint_min 60 = one keyframe per 2 s
# segment, as YouTube's DASH segments do.
ffmpeg -v error -y -f lavfi -i "testsrc2=size=320x240:rate=30:duration=20" \
  -pix_fmt yuv420p -c:v libvpx-vp9 -profile:v 0 -b:v 300k -g 60 -keyint_min 60 \
  -row-mt 1 -threads 4 v-full.webm

# ---- audio: Opus 48 kHz mono ------------------------------------------------------------
ffmpeg -v error -y -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=20" \
  -ac 1 -c:a libopus -b:a 48k a-full.webm

# ---- DASH WebM: init + 2 s media segments -----------------------------------------------
# The dash muxer writes an init segment (EBML header + Segment Info + Tracks, no Clusters)
# and headerless Cluster-only media segments, exactly the layout the pages append.
for s in v a; do
  ffmpeg -v error -y -i $s-full.webm \
    -c copy -f dash -seg_duration 2 -dash_segment_type webm -use_template 1 -use_timeline 0 \
    -remove_at_exit 0 -window_size 0 \
    -init_seg_name "$s-init.webm" -media_seg_name "$s-\$Number%02d\$.webm" "manifest-$s.mpd"
done

rm -f "$OUT"/v-*.webm "$OUT"/a-*.webm "$OUT"/v.mpd "$OUT"/a.mpd
cp v-init.webm "$OUT"/
cp a-init.webm "$OUT"/
# Keep the segment inventory the pages index into: v-01..v-10, a-01..a-10 (+ the tiny a-11
# stub the muxer emits for Opus' priming tail, which the pages never append).
for f in v-*.webm a-*.webm; do cp "$f" "$OUT"/; done
cp manifest-v.mpd "$OUT"/v.mpd
cp manifest-a.mpd "$OUT"/a.mpd

echo
for f in v-init.webm a-init.webm v-*.webm a-*.webm; do
  printf "%-12s %8d bytes\n" "$f" "$(stat -f %z "$OUT/$f")"
done
echo
echo "Video profile/pix_fmt (must be Profile 0 / yuv420p):"
ffprobe -v error -show_entries stream=codec_name,profile,pix_fmt,width,height,r_frame_rate \
  -of compact=p=0:nk=0 "$TMP/v-full.webm"
