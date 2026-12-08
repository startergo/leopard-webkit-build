#!/bin/bash
# Pixel check for the GPU video present path, which page 116 cannot do (it only counts presented frames:
# it passed while the GPU path drew pure black). Plays the colour-bar clip visibly on the test Mac through
# the GPU path and through the Direct (CPU) path, screenshots each, and compares the solid bars.
# Usage: WK_TEST_HOST=macmini tests/offline/gpu-colour-check.sh <fw-name> [bars.mp4|bars709.mp4] [present|vda]
#   present (default): GPU present vs Direct (CPU) present. vda: hardware (VDA) decode vs software decode,
#   both through the GPU present path.
# TEST_ENV="VAR=value ..." adds environment to the tested side only.
# Needs a prior `run-webcore-gate.sh <tree> --no-build` deploy. Screenshots are deleted on the test Mac.
set -e
HOST="${WK_TEST_HOST:-macmini}"; FW="${1:?fw dir name, e.g. fw-gpu-present}"; CLIP="${2:-bars709.mp4}"; MODE="${3:-present}"
if [ "$MODE" = vda ]; then ALT=LEOPARD_SOFTWARE_DECODE=1; else ALT=LEOPARD_DIRECT_PRESENT=1; fi
ssh -o BatchMode=yes "$HOST" "bash -s" <<REMOTE
cd /tmp/wkgate
(python js/rangeserver.py 8657 > /dev/null 2>&1 & echo \$! > /tmp/rs8657.pid); sleep 1
for mode in gpu direct; do
  if [ \$mode = direct ]; then E=$ALT; else E="X=1 ${TEST_ENV:-}"; fi
  env \$E WEBPROBE_SHOW=1 DYLD_FRAMEWORK_PATH=/tmp/wkgate/$FW DYLD_LIBRARY_PATH=/tmp/wkgate/$FW perl -e 'alarm 30; exec @ARGV' ./webprobe "http://127.0.0.1:8657/js/gpu-perf.html?v=$CLIP&secs=9" window.RESULT 18 >/dev/null 2>&1 &
  wp=\$!; sleep 7; screencapture -x -m /tmp/gcc-\$mode.png; wait \$wp
done
kill \$(cat /tmp/rs8657.pid)
REMOTE
T=$(mktemp -d); scp -q "$HOST:/tmp/gcc-gpu.png" "$HOST:/tmp/gcc-direct.png" "$T/"; ssh "$HOST" 'rm -f /tmp/gcc-gpu.png /tmp/gcc-direct.png'
SH=$(ssh "$HOST" "system_profiler SPDisplaysDataType | awk '/Resolution/{print \$4; exit}'")
for m in gpu direct; do ffmpeg -loglevel error -y -i "$T/gcc-$m.png" -vf "crop=960:540:0:$((SH-1024))" -f rawvideo -pix_fmt rgb24 "$T/$m.rgb"; done
python3 - "$T" <<'PY'
import sys
t=sys.argv[1]; a=open(t+'/gpu.rgb','rb').read(); b=open(t+'/direct.rgb','rb').read(); W=960
worst=0
for x in range(60,960,120):           # one sample per bar, in rows clear of the moving marker and boxes
    i=(200*W+x)*3; d=max(abs(p-q) for p,q in zip(a[i:i+3],b[i:i+3])); worst=max(worst,d)
    print("bar x=%d test=%s reference=%s diff=%d" % (x, tuple(a[i:i+3]), tuple(b[i:i+3]), d))
dark=sum(1 for i in range(0,len(a),3) if a[i]+a[i+1]+a[i+2] < 30)*100//(len(a)//3)
print("gpu black pixels %d%%" % dark)
ok = worst <= 8 and dark < 50
print(("PASS" if ok else "FAIL") + " gpu-colour-check worst=%d" % worst)
sys.exit(0 if ok else 1)
PY
rm -rf "$T"
