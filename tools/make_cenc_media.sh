#!/bin/bash
# CENC ('cenc', AES-CTR) encrypted fMP4 for EME gate page 114 (ClearKey).
# Video: libx264 High 640x360 30 fps testsrc2; audio: AAC-LC 48 kHz stereo sine; 8 s each,
# DASH-packaged (init + 2 s media segments, like media/h264abr) and encrypted with ffmpeg's
# native mp4 CENC muxing (-encryption_scheme cenc-aes-ctr). Key material is fixed and public:
#   key = 000102030405060708090a0b0c0d0e0f   KID = 100102030405060708090a0b0c0d0e0f
# ffmpeg 9 writes tenc/senc/saiz/saio for the tracks but NO 'pssh' box (and has no option for
# one), so the script appends a version-1 'pssh' box (ClearKey system ID, the KID, no data)
# to the END of each init segment's moov and fixes the moov size. The demuxer rebuilds the box
# for the page's 'encrypted' event (initDataType "cenc"); ClearKey's license request then
# carries the KID and the page answers with a JWK set.
# Requires ffmpeg >= 5 (cenc muxing) with libx264 + aac; python3 (stdlib only) for the pssh.
set -euo pipefail
FFMPEG="${FFMPEG:-ffmpeg}"
OUT="$(cd "$(dirname "$0")/.." && pwd)/tests/offline/webcore/js/media/eme/cenc"
KEY=000102030405060708090a0b0c0d0e0f
KID=100102030405060708090a0b0c0d0e0f
# Common Encryption SystemID for "cenc" (the generic, unencrypted-system identifier).
SYSTEM_ID=1077efecc0b24d02ace33c1e52e2fb4b

rm -rf "$OUT"; mkdir -p "$OUT"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for t in v a; do
  if [ $t = v ]; then
    "$FFMPEG" -v error -y -f lavfi -i "testsrc2=size=640x360:rate=30:duration=8" -an \
      -c:v libx264 -profile:v high -pix_fmt yuv420p -g 30 -keyint_min 30 -sc_threshold 0 -b:v 300k \
      -encryption_scheme cenc-aes-ctr -encryption_key "$KEY" -encryption_kid "$KID" \
      -f dash -seg_duration 2 -dash_segment_type mp4 -use_template 1 -use_timeline 0 \
      -window_size 4 -remove_at_exit 0 \
      -init_seg_name "$t-init.mp4" -media_seg_name "$t-\$Number\$.m4s" "$TMP/manifest-$t.mpd"
  else
    "$FFMPEG" -v error -y -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=8" -vn \
      -c:a aac -b:a 48k -ac 2 \
      -encryption_scheme cenc-aes-ctr -encryption_key "$KEY" -encryption_kid "$KID" \
      -f dash -seg_duration 2 -dash_segment_type mp4 -use_template 1 -use_timeline 0 \
      -window_size 4 -remove_at_exit 0 \
      -init_seg_name "$t-init.mp4" -media_seg_name "$t-\$Number\$.m4s" "$TMP/manifest-$t.mpd"
  fi
  cp "$TMP/$t-init.mp4" "$OUT/"
  cp "$TMP/$t-"*.m4s "$OUT/"
done

# Append a v1 'pssh' box to the end of moov in each init segment (python3, stdlib only).
python3 - "$OUT" "$KID" "$SYSTEM_ID" <<'EOF'
import struct, sys
out, kid, system_id = sys.argv[1], bytes.fromhex(sys.argv[2]), bytes.fromhex(sys.argv[3])
# full box: version (1 byte) = 1, flags (3 bytes) = 0 -- packing the version+flags as one
# big-endian uint32 would make it a version-0 box whose "flags" are 1 and whose KID list
# is then read as the (empty) data size: the page would get a pssh without key IDs.
pssh = struct.pack(">I4s", 52, b"pssh") + bytes([1, 0, 0, 0]) + system_id + struct.pack(">I", 1) + kid + struct.pack(">I", 0)
assert len(pssh) == 52
for name in ("v-init.mp4", "a-init.mp4"):
    path = f"{out}/{name}"
    d = bytearray(open(path, "rb").read())
    off = 0
    done = False
    while off + 8 <= len(d):
        size, typ = struct.unpack(">I4s", d[off:off + 8])
        if typ == b"moov":
            d[off:off + 4] = struct.pack(">I", size + len(pssh))
            d[off + size:off + size] = pssh
            done = True
            break
        off += size
    assert done, name
    open(path, "wb").write(d)
    print(name, "moov += pssh (52 bytes)")
EOF
ls -la "$OUT"
