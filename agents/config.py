"""
Central configuration for the leopard-webkit-build GLM agents (ported from the MGL
agents). Everything comes from environment variables; defaults are relative to the
repository so nothing machine- or user-specific is stored here.

  WK_PROJECT_DIR    outer repo root            (default: parent of agents/)
  WK_SOURCE_DIR     the git repo the worktrees branch from = sources_610 submodule
  WK_BUILD_DIR      build output dir            (default: $WK_PROJECT_DIR/build-610)
  WK_WORKTREE_ROOT  domain worktrees            (default: $WK_SOURCE_DIR/wt)

LLM settings live in llm_client.py (AGENT_PROVIDER — glm by default,
ANTHROPIC_AUTH_TOKEN, ANTHROPIC_BASE_URL, AGENT_MODEL, AGENT_REASONING_EFFORT).
Put them in an untracked agents/.env (see .env.example) — never in a tracked file.

NOTE (A1 model): workers in this project EDIT + COMMIT + REPORT only. They do NOT
build: build_610.sh lives in the outer repo and drives the single shared build-610/
output against sources_610, so a worktree cannot build in isolation. The supervisor
(human + Claude) merges branches, builds once with ./build_610.sh (incremental,
never --clean), deploys to the test box, and runs the video tests.
"""

import os
from pathlib import Path


def _env_path(name: str, default: Path) -> Path:
    value = os.environ.get(name)
    return Path(value).expanduser().resolve() if value else default


AGENTS_DIR = Path(__file__).resolve().parent
PROJECT_DIR = _env_path("WK_PROJECT_DIR", AGENTS_DIR.parent)
SOURCE_DIR = _env_path("WK_SOURCE_DIR", PROJECT_DIR / "sources_610")
BUILD_DIR = _env_path("WK_BUILD_DIR", PROJECT_DIR / "build-610")

# Worktrees are worktrees of the sources_610 submodule (that is where the branches live).
WORKTREE_ROOT = _env_path("WK_WORKTREE_ROOT", SOURCE_DIR / "wt")

# Agents may edit only these (relative to the worktree = a sources_610 checkout).
WRITABLE_PREFIXES = ("Source/WebCore/platform/graphics/ffmpeg/",)
# Never modified by agents.
PROTECTED_PREFIXES = (".git", "WebKitLibraries/", "Source/ThirdParty/")


def rel(path) -> str:
    """Path relative to the source repo, for logs and reports (never absolute)."""
    try:
        return str(Path(path).resolve().relative_to(SOURCE_DIR))
    except ValueError:
        try:
            return str(Path(path).resolve().relative_to(PROJECT_DIR))
        except ValueError:
            return Path(path).name


def scrub(text: str) -> str:
    """Strip project/home prefixes from tool output before it is logged, saved to a
    report, or sent to the model."""
    if not text:
        return text
    for prefix, repl in ((str(PROJECT_DIR) + "/", ""), (str(PROJECT_DIR), "."),
                         (str(Path.home()), "~")):
        text = text.replace(prefix, repl)
    return text
