#!/bin/bash
# Regenerate the deterministic test clips + BGRA golden with the ffmpeg CLI.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; cd "$HERE"
mkdir -p clips golden
ffmpeg -hide_banner -loglevel error -f lavfi -i "testsrc2=size=320x240:rate=8:duration=2" \
  -c:v libvpx-vp9 -b:v 300k -pix_fmt yuv420p -y clips/testsrc_vp9.webm
ffmpeg -hide_banner -loglevel error -f lavfi -i "testsrc2=size=320x240:rate=8:duration=2" \
  -c:v libx264 -preset ultrafast -pix_fmt yuv420p -y clips/testsrc_h264.mp4
ffmpeg -hide_banner -loglevel error -i clips/testsrc_vp9.webm -f rawvideo -pix_fmt bgra -y golden/testsrc_vp9.bgra
echo "regenerated clips/ + golden/"
