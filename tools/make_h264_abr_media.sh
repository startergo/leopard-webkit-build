#!/bin/bash
# Two H.264 renditions at the SAME resolution whose PPS differ (CABAC vs CAVLC), DASH-packaged
# (styp+sidx+moof+mdat, like ESPN / media/h264bf) as 2 s segments on an identical timeline:
# {a,b}-init.mp4 + {a,b}-1..4.m4s. Gate page 106 appends A's init + segments 1-2, then B's init +
# segments 3-4 (an ESPN-style ABR switch); the decoder must pick up B's SPS/PPS.
set -euo pipefail
OUT="$(cd "$(dirname "$0")/.." && pwd)/tests/offline/webcore/js/media/h264abr"
rm -rf "$OUT"; mkdir -p "$OUT"
TMP=$(mktemp -d); cd "$TMP"
for r in a b; do
  if [ $r = a ]; then X="cabac=1"; else X="cabac=0:ref=2"; fi
  ffmpeg -v error -y -f lavfi -i testsrc2=size=640x360:rate=30:duration=8 \
    -c:v libx264 -profile:v high -bf 3 -g 60 -keyint_min 60 -sc_threshold 0 -x264-params "$X" \
    -pix_fmt yuv420p -b:v 700k $r-full.mp4
  ffmpeg -v error -y -i $r-full.mp4 -c copy -f dash -seg_duration 2 -dash_segment_type mp4 \
    -use_template 1 -use_timeline 0 -remove_at_exit 0 -window_size 4 \
    -init_seg_name "$r-init.mp4" -media_seg_name "$r-\$Number\$.m4s" manifest-$r.mpd
  cp $r-init.mp4 $r-[1-4].m4s "$OUT/"
done
cd /; rm -rf "$TMP"
ls -la "$OUT"
