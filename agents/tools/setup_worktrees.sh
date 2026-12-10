#!/bin/bash
# Create one git worktree per task for parallel FFmpeg work.
#   agents/tools/setup_worktrees.sh [base-branch] [task...]
# Worktrees are of the sources_610 submodule (that is where the branches live).
# Env: WK_SOURCE_DIR (default: <repo>/sources_610), WK_WORKTREE_ROOT (default: $WK_SOURCE_DIR/wt)
set -euo pipefail
ROOT="${WK_PROJECT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
SRC="${WK_SOURCE_DIR:-$ROOT/sources_610}"
WT="${WK_WORKTREE_ROOT:-$SRC/wt}"
BASE="${1:-$(git -C "$SRC" rev-parse --abbrev-ref HEAD)}"; shift || true
TASKS=("$@")
[ ${#TASKS[@]} -gt 0 ] || TASKS=(audio ffmpegmalloc)

mkdir -p "$WT"
for t in "${TASKS[@]}"; do
    dir="$WT/$t"
    if [ -d "$dir" ]; then echo "exists: $t"; continue; fi
    git -C "$SRC" worktree add -q -b "ffmpeg/$t" "$dir" "$BASE"
    echo "created: $t -> ffmpeg/$t  ($dir)"
done
