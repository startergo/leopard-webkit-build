#!/bin/bash
# Fullscreen redraw check on the test Mac (run ON the Mac mini from /tmp/wkgate): direct fullscreen surface vs the
# CAOpenGLLayer path, real draw counts from the logs. Usage: fs-direct-check.sh <fw-dir> <clip> <busy-ms> [extra env]
FW="${1:-fw-main}"; CLIP="${2:-perf720p60-a.mp4}"; BUSY="${3:-0}"; shift 3 2>/dev/null
cd /tmp/wkgate || exit 1
(python js/rangeserver.py 8657 >/dev/null 2>&1 & echo $! > /tmp/rs8657.pid); sleep 1
for mode in direct layer; do
  if [ $mode = layer ]; then M=LEOPARD_DIRECT_FULLSCREEN=0; else M=X=1; fi
  env $M "$@" WEBPROBE_ACTIVATE=1 WEBPROBE_CLICK="2 400 300" WEBPROBE_SHOW=1 DYLD_FRAMEWORK_PATH=/tmp/wkgate/$FW DYLD_LIBRARY_PATH=/tmp/wkgate/$FW \
    perl -e 'alarm 40; exec @ARGV' ./webprobe "http://127.0.0.1:8657/js/fs-perf.html?secs=22&fs=1&busy=$BUSY&v=$CLIP" window.RESULT 32 2>/tmp/fsd-$mode.err >/tmp/fsd-$mode.out
  echo "== $mode: $(cut -c1-80 /tmp/fsd-$mode.out)"
  grep -E "fullscreen path|fullscreen GL timing|CAGL timing" /tmp/fsd-$mode.err | cut -c1-140 | tail -5
  grep -m1 -E "Terminating|uncaught" /tmp/fsd-$mode.err | cut -c1-160
done
kill $(cat /tmp/rs8657.pid) 2>/dev/null
ls -t ~/Library/Logs/DiagnosticReports | head -1
