#!/bin/bash
# Launch one GLM worker per task (nohup, low priority), each in its own sources_610 worktree.
#   agents/run_glm_tasks.sh audio ffmpegmalloc    # start (or --resume if a transcript exists)
#   agents/run_glm_tasks.sh --status
#   agents/run_glm_tasks.sh --stop
set -uo pipefail
ROOT="${WK_PROJECT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
SRC="${WK_SOURCE_DIR:-$ROOT/sources_610}"
WT="${WK_WORKTREE_ROOT:-$SRC/wt}"
cd "$ROOT"
[ -f agents/.env ] && { set -a; . agents/.env; set +a; }

status() {
    for pidf in "$WT"/*/.agent/worker.pid; do
        [ -f "$pidf" ] || continue
        t="$(basename "$(dirname "$(dirname "$pidf")")")"; pid="$(cat "$pidf")"
        if kill -0 "$pid" 2>/dev/null; then st="running"; else st="stopped"; fi
        [ -f "$WT/$t/agent_report.md" ] && st="$st, report ready"
        echo "== $t ($st) — $(git -C "$WT/$t" log --oneline -1 2>/dev/null | cut -c1-70)"
        tail -n 3 "$WT/$t/agent.log" 2>/dev/null | cut -c1-200 | sed 's/^/   /'
    done
}
case "${1:-}" in
    --status) status; exit 0 ;;
    --stop) for pidf in "$WT"/*/.agent/worker.pid; do [ -f "$pidf" ] && kill "$(cat "$pidf")" 2>/dev/null && echo "stopped $(basename "$(dirname "$(dirname "$pidf")")")"; done; exit 0 ;;
    "") status; echo; echo "usage: $0 <task>... (start/resume) | --status | --stop"; exit 0 ;;
    -h|--help) echo "usage: $0 <task>... | --status | --stop"; exit 0 ;;
esac

PY="${AGENT_PYTHON:-}"
if [ -z "$PY" ]; then
    for name in python3 python3.14 python3.13 python3.12 python3.15; do
        for c in $(which -a "$name" 2>/dev/null); do
            "$c" -c 'import anthropic' 2>/dev/null && { PY="$c"; break 2; }
        done
    done
fi
[ -n "$PY" ] || { echo "No Python with the anthropic SDK: pip3 install anthropic --break-system-packages (or set AGENT_PYTHON)"; exit 1; }

if [ "${AGENT_PROVIDER:-glm}" = "glm" ] && [ -z "${ANTHROPIC_AUTH_TOKEN:-}${ANTHROPIC_API_KEY:-}" ]; then
    echo "No Z.AI key: put ANTHROPIC_AUTH_TOKEN=<key> in agents/.env (git-ignored)."; exit 1
fi

for t in "$@"; do
    [ -d "$WT/$t/.git" ] || [ -f "$WT/$t/.git" ] || { echo "skip $t: no worktree (agents/tools/setup_worktrees.sh)"; continue; }
    [ -f "agents/tasks/$t.md" ] || { echo "skip $t: no agents/tasks/$t.md"; continue; }
    mkdir -p "$WT/$t/.agent"
    if [ -f "$WT/$t/.agent/worker.pid" ] && kill -0 "$(cat "$WT/$t/.agent/worker.pid")" 2>/dev/null; then echo "$t already running"; continue; fi
    resume=""; [ -f "$WT/$t/.agent/transcript.json" ] && resume="--resume"
    running=$(for x in "$WT"/*/.agent/worker.pid; do kill -0 "$(cat "$x")" 2>/dev/null && echo x; done | wc -l | tr -d ' ')
    if [ "$running" -ge "${WK_MAX_WORKERS:-2}" ]; then echo "skip $t: $running workers already running (WK_MAX_WORKERS=${WK_MAX_WORKERS:-2})"; continue; fi
    nohup taskpolicy -b nice -n 15 perl -e 'use POSIX qw(setsid); setsid(); exec @ARGV' "$PY" agents/glm_worker.py --domain "$t" $resume > "$WT/$t/.agent/worker.out" 2>&1 &
    echo $! > "$WT/$t/.agent/worker.pid"
    echo "started $t (pid $!) $resume"
done
