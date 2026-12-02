#!/usr/bin/env python3
"""
glm_worker.py — autonomous coding agent for one MGL domain, driven by GLM (Z.AI)
through the Anthropic-compatible tool-use API (see llm_client.py; AGENT_PROVIDER
=anthropic also works).

The agent gets a task brief (agents/tasks/<domain>.md) plus agents/BRIEF.md and works
inside ONE git worktree with four tools:

    run_shell(command, timeout)     bash in the worktree (per-command timeout, output trimmed)
    read_file(path, offset, limit)  numbered lines
    write_file(path, content)       create/overwrite (inside the worktree only)
    str_replace(path, old, new)     exact single-occurrence replacement

It stops when the model ends its turn without a tool call (that final text is the
report, written to <worktree>/agent_report.md) or after --max-turns.

    python3 agents/glm_worker.py --domain texdata            # worktree wt/texdata
    python3 agents/glm_worker.py --domain tess --max-turns 400
    python3 agents/glm_worker.py --domain geom --resume       # continue from saved transcript

Logs: <worktree>/agent.log (human), <worktree>/.agent/transcript.json (resume state).
"""

import argparse
import datetime
import json
import os
import re
import signal
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import config        # noqa: E402
import llm_client    # noqa: E402

WORKTREE_ROOT = config.WORKTREE_ROOT
TASKS_DIR = config.AGENTS_DIR / "tasks"
MAX_TOOL_OUTPUT = int(os.environ.get("GLM_MAX_TOOL_OUTPUT", "20000"))
# Ledger-window context model: each request = system + a header (task restart note + the worker's
# own .agent/LEDGER.md + git state) + the turns since the window anchor. When the window passes the
# budget, the anchor jumps forward to keep only the last KEEP_TURNS turns (the ledger carries the
# rest). Jumping in chunks (not sliding every turn) keeps the request prefix stable between jumps.
# 2026-11-30 tuning (replay of webkit + Ptolemy transcripts, work/ctx_sim3): 80K/6 turns/500-char old parts with
# FROZEN shrinking (old parts are shrunk only at a jump, so between jumps the request only grows by appending and
# the provider prompt cache serves the whole prefix) - ~20-40% fewer total and ~35% fewer uncached chars than
# Ptolemy's compact+rollover, ~45% fewer total than the 150K first cut.
CONTEXT_BUDGET_CHARS = int(os.environ.get("GLM_CONTEXT_BUDGET_CHARS", "80000"))
KEEP_TURNS = int(os.environ.get("GLM_KEEP_TURNS", "6"))
LEDGER_HEAD_CHARS, LEDGER_TAIL_CHARS = 4000, 4000
LEDGER_STALE_TURNS = int(os.environ.get("GLM_LEDGER_STALE_TURNS", "12"))
OLD_PART_CHARS = 500
DEFAULT_CMD_TIMEOUT = 300
MAX_CMD_TIMEOUT = 10800  # full browser (WebCore) gate builds can exceed 1 h when two workers compile at once

# Commands the agent may never run (it works in a git worktree on the user's machine).
DENY = [
    r"\bgit\s+push\b", r"\bgit\s+remote\b", r"\bgit\s+(reset\s+--hard|clean\s+-[a-z]*f)",
    r"\bgit\s+checkout\s+(gl46-port|main|master)\b", r"\bgit\s+worktree\b", r"\bgit\s+branch\s+-[dD]\b",
    r"\brm\s+-[a-zA-Z]*r[a-zA-Z]*\s+(/|~|\.\.|\$HOME)", r"\bsudo\b", r"\bcurl\b", r"\bwget\b",
    r"\bssh\b", r"\bscp\b", r"\bnc\b", r"\blaunchctl\b", r"\bdefaults\s+write\b",
    r"(^|\s)(cd|pushd)\s+(/|~|\.\.)", r"\bactivate_project\b",
    r"\bpkill\b", r"\bkillall\b",   # 2026-11-30: `pkill -f lldb` killed the OTHER worker's clang (-debugger-tuning=lldb)
    r"\bbuild_610\.sh\b", r"\bninja\b", r"\bcmake\b", r"\brsync\b", r"\bosascript\b",
]

TOOLS = [
    {"name": "run_shell",
     "description": "Run a bash command in the worktree root (cwd is reset every call). Use it to build "
                    "(make -j8 lib), run tests (tests/headless/run.sh test_x), grep, sed -n, git status/diff/"
                    "add/commit/merge. Output is trimmed. Commands are killed after `timeout` seconds.",
     "input_schema": {"type": "object", "properties": {
         "command": {"type": "string"},
         "timeout": {"type": "integer", "description": "seconds, default 300, max 3600"}},
         "required": ["command"]}},
    {"name": "read_file",
     "description": "Read a text file inside the worktree, with line numbers. Use offset/limit for large files.",
     "input_schema": {"type": "object", "properties": {
         "path": {"type": "string", "description": "relative to the worktree root"},
         "offset": {"type": "integer", "description": "1-based first line"},
         "limit": {"type": "integer", "description": "max lines, default 400"}},
         "required": ["path"]}},
    {"name": "write_file",
     "description": "Create or overwrite a file inside the worktree with the full content given.",
     "input_schema": {"type": "object", "properties": {
         "path": {"type": "string"}, "content": {"type": "string"}},
         "required": ["path", "content"]}},
    {"name": "str_replace",
     "description": "Replace an exact string that occurs exactly once in a file inside the worktree. "
                    "Include enough surrounding context to make old_str unique.",
     "input_schema": {"type": "object", "properties": {
         "path": {"type": "string"}, "old_str": {"type": "string"}, "new_str": {"type": "string"}},
         "required": ["path", "old_str", "new_str"]}},
]

SYSTEM_TEMPLATE = """You are an autonomous senior systems engineer working on leopard-webkit-build:
a cross-compiled WebKit 610.1.15 for Mac OS X 10.6 Snow Leopard (x86_64).
You are the '{domain}' task agent. Your TASK FILE (below the brief) defines the area of work,
your WRITABLE AREA (the only directories you may edit) and your VERIFICATION GATE.

You work ONLY inside your git worktree (the cwd of every tool call), a checkout of the
sources_610 WebKit tree on branch ffmpeg/{domain}, on macOS. You have four tools:
run_shell, read_file, write_file, str_replace. Paths are relative to the worktree root.

Building: you never run ./build_610.sh, ninja or cmake yourself (they are blocked). The full
browser build and the 10.6 test machine belong to the supervisor, who merges your branch,
builds once and tests on real hardware. The ONLY build you may trigger is the offline gate
script your task file names (it builds a host test binary from your worktree internally);
run it exactly as the task file says, as often as you need.

Working rules:
- Explore before editing: grep / sed -n / read_file the relevant code, understand the existing
  design, and cite upstream/reference designs where the task asks you to.
- You may EDIT ONLY files inside the writable area stated in your task file. If a change truly
  needs a file outside it, DO NOT edit it: describe it in your report as a MANUAL item
  (file + exact change + reason) for the supervisor.
- Make small, reviewable commits on your branch as you finish logical pieces, staging files by
  EXPLICIT path (never `git add -A`, never `git add .`):
      git add <path/to/file> && git commit -m "{domain}: ..."
  Do not push. Do not merge. Do not rebase. Do not touch other worktrees or other branches.
- Real implementations only: no empty bodies, no `(void)arg;`-only stubs, no assert(0), no
  TODO placeholders. Match exact signatures of any API you call against the actual headers.
- Verify with the gate your task file names; where the gate cannot cover something (other
  architectures, JIT tiers, the real browser), verify by careful reading and say so explicitly.
- LEDGER (mandatory): keep .agent/LEDGER.md (write_file it whole) as your durable memory. Your
  conversation history is periodically DROPPED to save context; only the ledger, the code and git
  survive. Keep it under ~6 KB with these sections:
    ## Goal            (one paragraph: what "done" means for this task)
    ## Done            (what is implemented: files + functions, committed or not)
    ## Gate status     (last gate run: per mode, which tests pass/fail, build errors)
    ## Current focus   (the bug/feature you are on right now, current hypothesis, evidence)
    ## Dead ends       (approaches tried and rejected, and why - do not retry these)
    ## Next steps      (ordered)
  Update it every ~10 turns, after every gate run, before any long build/test, and whenever you
  are told the context will be trimmed. Prefer few, well-aimed tool calls over many tiny ones.
- When finished, reply WITHOUT any tool call with your final report, whose FIRST LINE is exactly
  `FINAL REPORT` (a reply without tool calls that lacks that line is treated as a pause and you are told to continue): what you changed and why,
  the exact files + functions, the gate output, any MANUAL items outside your writable area,
  and what still needs build/runtime verification by the supervisor.

The brief below may mention remote-shell tooling (ToolSearch, serena, activate_project): ignore
that; your run_shell / read_file / write_file / str_replace tools run directly on the Mac in
your worktree. The brief describes the media work done earlier; your task file takes precedence.

=== PROJECT BRIEF (agents/BRIEF.md) ===
{brief}

=== YOUR TASK (agents/tasks/{domain}.md) ===
{task}
"""


def log(fp, text):
    stamp = datetime.datetime.now().strftime("%H:%M:%S")
    fp.write(f"[{stamp}] {text}\n")
    fp.flush()


def inside(worktree: Path, rel: str) -> Path:
    p = (worktree / rel).resolve()
    if p != worktree and worktree not in p.parents:
        raise ValueError(f"path escapes the worktree: {rel}")
    if (worktree / "external") in p.parents or p == worktree / "external":
        raise ValueError("external/ is read-only (shared prebuilt dependencies)")
    return p


def trim(text: str) -> str:
    text = config.scrub(text)
    if len(text) <= MAX_TOOL_OUTPUT:
        return text
    half = MAX_TOOL_OUTPUT // 2
    return text[:half] + f"\n... [{len(text) - MAX_TOOL_OUTPUT} chars trimmed] ...\n" + text[-half:]


def tool_run_shell(worktree: Path, args: dict) -> str:
    cmd = args.get("command", "")
    for pat in DENY:
        if re.search(pat, cmd):
            return f"REFUSED: command matches a blocked pattern ({pat}). Work inside the worktree only."
    timeout = max(1, min(int(args.get("timeout") or DEFAULT_CMD_TIMEOUT), MAX_CMD_TIMEOUT))
    try:
        proc = subprocess.Popen(["/bin/bash", "-c",
                                 # CPU guard (user rule: never use all the CPU): per-process CPU-time cap,
                                 # 4 parallel make jobs, lowest scheduling priority
                                 "ulimit -t ${MGL_CPU_LIMIT_S:-1500}; export MAKEFLAGS=-j${MGL_JOBS:-4}; "
                                 "renice -n 15 $$ >/dev/null 2>&1; " + cmd], cwd=worktree, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True, start_new_session=True,
                                env={**os.environ, "WK_SOURCE_DIR": str(worktree)})
        try:
            out, _ = proc.communicate(timeout=timeout)
            rc = proc.returncode
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid, signal.SIGKILL)
            out, _ = proc.communicate()
            rc = f"TIMEOUT after {timeout}s (process group killed)"
    except Exception as e:  # noqa: BLE001
        return f"ERROR: {e}"
    return trim(f"exit={rc}\n{out}")


def tool_read_file(worktree: Path, args: dict) -> str:
    p = inside(worktree, args["path"])
    if not p.is_file():
        return f"ERROR: not a file: {args['path']}"
    lines = p.read_text(errors="replace").splitlines()
    off = max(1, int(args.get("offset") or 1))
    lim = max(1, int(args.get("limit") or 400))
    chunk = lines[off - 1:off - 1 + lim]
    body = "\n".join(f"{off + i:6d}\t{line}" for i, line in enumerate(chunk))
    more = f"\n[{len(lines) - (off - 1 + len(chunk))} more lines]" if off - 1 + len(chunk) < len(lines) else ""
    return trim(body + more)


def tool_write_file(worktree: Path, args: dict) -> str:
    p = inside(worktree, args["path"])
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(args["content"])
    return f"wrote {args['path']} ({len(args['content'])} bytes)"


def tool_str_replace(worktree: Path, args: dict) -> str:
    p = inside(worktree, args["path"])
    if not p.is_file():
        return f"ERROR: not a file: {args['path']}"
    text = p.read_text()
    n = text.count(args["old_str"])
    if n != 1:
        return f"ERROR: old_str occurs {n} times in {args['path']} (must be exactly 1)"
    p.write_text(text.replace(args["old_str"], args["new_str"], 1))
    return f"replaced 1 occurrence in {args['path']}"


HANDLERS = {"run_shell": tool_run_shell, "read_file": tool_read_file,
            "write_file": tool_write_file, "str_replace": tool_str_replace}


def block_to_dict(b):
    d = b.model_dump() if hasattr(b, "model_dump") else dict(b)
    return {k: v for k, v in d.items() if v is not None}


def _git(worktree, *a):
    try:
        return subprocess.run(["git", *a], cwd=worktree, capture_output=True, text=True, timeout=60).stdout.strip()
    except Exception as e:  # noqa: BLE001
        return f"(git {' '.join(a)} failed: {e})"


def build_header(worktree: Path, intro: str) -> str:
    ledger = worktree / ".agent" / "LEDGER.md"
    led = ledger.read_text(errors="replace").strip() if ledger.exists() else \
        "(no ledger yet - create .agent/LEDGER.md now, in the format the system prompt gives)"
    if len(led) > LEDGER_HEAD_CHARS + LEDGER_TAIL_CHARS:      # (mesa-metal-host) head = state, tail = newest
        led = (led[:LEDGER_HEAD_CHARS] + "\n\n[... middle of the ledger omitted - read_file it if needed ...]\n\n"
               + led[-LEDGER_TAIL_CHARS:])
    status = "\n".join(_git(worktree, "status", "--short").splitlines()[:60])
    return (f"{intro}\n\n=== YOUR LEDGER (.agent/LEDGER.md) ===\n{led}\n\n"
            f"=== git log --oneline -5 ===\n{_git(worktree, 'log', '--oneline', '-5')}\n\n"
            f"=== git status --short ===\n{status}\n\n"
            f"=== git diff --stat ===\n{_git(worktree, 'diff', '--stat')[-3000:]}")


def _shrink_str(v):
    return v if not isinstance(v, str) or len(v) <= OLD_PART_CHARS else \
        v[:200] + f"\n[... {len(v) - 200} chars cut - TRUNCATED OLD OUTPUT, never copy this into a file; re-read the source ...]"


def api_messages(messages: list, anchor: int, header: str, mark: int = 0) -> list:
    """Request view (transcript untouched): header + turns since anchor. Thinking is kept only on the last
    assistant turn (Ptolemy). Big tool inputs/outputs are shrunk only for messages before `mark`, which moves
    only at a window jump - so between jumps every request is the previous one plus appended turns and the
    prompt cache covers the whole prefix."""
    win = json.loads(json.dumps(messages[anchor:], default=str))
    last_asst = max((i for i, m in enumerate(win) if m["role"] == "assistant"), default=-1)
    for i, msg in enumerate(win):
        if not isinstance(msg["content"], list):
            continue
        old = anchor + i < mark
        parts = []
        for part in msg["content"]:
            t = part.get("type")
            if t in ("thinking", "redacted_thinking") and i != last_asst:
                continue
            if old and t == "tool_result":
                part["content"] = _shrink_str(part.get("content"))
            if old and t == "tool_use" and isinstance(part.get("input"), dict):
                part["input"] = {k: (v if not isinstance(v, str) or len(v) <= 400 else f"<{len(v)} chars, not shown here: read the file on disk for its current text before reusing or editing it>") for k, v in part["input"].items()}  # never show cut text the worker wrote: it gets copied back to disk
            parts.append(part)
        msg["content"] = parts or [{"type": "text", "text": "(no output)"}]
    if win and win[0]["role"] == "user":     # (mesa-metal-host) never two user messages in a row
        first = win.pop(0)
        extra = first["content"] if isinstance(first["content"], str) else json.dumps(first["content"])[:4000]
        return [{"role": "user", "content": header + "\n\n" + extra}] + win
    return [{"role": "user", "content": header}] + win


def size_of(msgs) -> int:
    return len(json.dumps(msgs, default=str))


def new_anchor(messages: list, anchor: int) -> int:
    """Index of the assistant message that starts the last KEEP_TURNS turns."""
    idx = [i for i in range(anchor, len(messages)) if messages[i]["role"] == "assistant"]
    return idx[-KEEP_TURNS] if len(idx) > KEEP_TURNS else anchor




def _zai_code(msg: str, code: str) -> bool:
    # True when the provider error carries this Z.AI code ('[1308]' or 'code': '1308'). Never a bare
    # substring test: request ids such as 20261130221113d69 contain digit runs like 1113 / 1308 / 1302.
    import re as _re
    return bool(_re.search(r"[\['\"]" + code + r"[\]'\"]", msg))


def create_with_retry(client, **kwargs):
    delay = 5
    attempt = -1
    while True:
        attempt += 1
        try:
            return client.messages.create(**kwargs)
        except Exception as e:  # noqa: BLE001  (rate limits, overload, network)
            msg = str(e)
            # Z.AI 1113 = account has no balance / resource package: retrying cannot help. Match the CODE
            # ([1113] / 'code': '1113'), not a substring: request ids like 20261130221113d69... contain it.
            if re.search(r"[\['\"]1113[\]'\"]", msg) or "Insufficient balance" in msg or "invalid api key" in msg.lower() \
                    or getattr(e, "status_code", None) in (401, 403):
                raise SystemExit(f"FATAL provider error, not retrying: {msg[:200]}\n"
                                 "Fix the account/key, then re-run agents/run_glm_domains.sh <domains> "
                                 "(workers resume from their saved transcripts).")
            # Z.AI 1308 = plan usage window exhausted ("will reset at YYYY-MM-DD HH:MM:SS", server time
            # UTC+8 by default, GLM_RESET_TZ_OFFSET to override): sleep until the reset, then retry
            m = re.search(r"reset at (\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})", msg)
            if _zai_code(msg, "1308") and m:
                tz = datetime.timezone(datetime.timedelta(hours=float(os.environ.get("GLM_RESET_TZ_OFFSET", "8"))))
                reset = datetime.datetime.strptime(m.group(1), "%Y-%m-%d %H:%M:%S").replace(tzinfo=tz)
                wait = (reset - datetime.datetime.now(datetime.timezone.utc)).total_seconds() + 120
                if 0 < wait <= 6 * 3600:
                    print(f"  usage limit (1308); sleeping {int(wait)}s until {reset.isoformat()}", flush=True)
                    time.sleep(wait)
                    continue
            # Z.AI 1302 / HTTP 429 = request-rate limit (e.g. two workers in parallel): transient,
            # wait it out instead of burning the attempt budget (and never end the task over it).
            if _zai_code(msg, "1302") or getattr(e, "status_code", None) == 429 or "rate_limit" in msg.lower():
                print(f"  rate limited (1302/429); waiting {delay}s", flush=True)
                time.sleep(delay)
                delay = min(delay * 2, 120)
                continue
            if attempt == 11:
                raise
            print(f"  API error ({type(e).__name__}: {str(e)[:160]}); retry in {delay}s", flush=True)
            time.sleep(delay)
            delay = min(delay * 2, 120)


def take_inbox(state_dir):
    """Supervisor messages: text dropped in <worktree>/.agent/inbox.md is delivered once."""
    f = state_dir / "inbox.md"
    if not f.exists():
        return ""
    text = f.read_text().strip()
    f.rename(state_dir / f"inbox.delivered.{int(time.time())}.md")
    return text


def main():
    ap = argparse.ArgumentParser(description="GLM coding agent for one leopard-webkit-build task")
    ap.add_argument("--domain", required=True)
    ap.add_argument("--worktree", help="default: $MGL_WORKTREE_ROOT/<domain>")
    ap.add_argument("--task", help="default: agents/tasks/<domain>.md")
    ap.add_argument("--max-turns", type=int, default=int(os.environ.get("GLM_MAX_TURNS", "300")))
    ap.add_argument("--max-tokens", type=int, default=int(os.environ.get("GLM_MAX_TOKENS", "16384")))
    ap.add_argument("--resume", action="store_true", help="continue from .agent/transcript.json")
    args = ap.parse_args()

    worktree = Path(args.worktree).resolve() if args.worktree else (WORKTREE_ROOT / args.domain).resolve()
    if not (worktree / ".git").exists():
        raise SystemExit(f"not a git worktree: {config.rel(worktree)} (run agents/tools/setup_worktrees.sh)")
    task_path = Path(args.task) if args.task else TASKS_DIR / f"{args.domain}.md"
    brief = (config.AGENTS_DIR / "BRIEF.md").read_text()
    task = task_path.read_text()
    state_dir = worktree / ".agent"
    state_dir.mkdir(exist_ok=True)
    transcript = state_dir / "transcript.json"
    logf = open(worktree / "agent.log", "a")

    client, model = llm_client.get_client(), llm_client.get_model()
    system = SYSTEM_TEMPLATE.format(domain=args.domain, brief=brief, task=task)
    ledger = state_dir / "LEDGER.md"
    if args.resume and transcript.exists():
        messages = json.loads(transcript.read_text())
        if messages and messages[-1]["role"] == "assistant" and any(
                b.get("type") == "tool_use" for b in messages[-1]["content"] if isinstance(b, dict)):
            messages.pop()                     # dangling tool call without results (killed mid-turn)
        anchor = len(messages)                 # fresh window: the ledger carries the history
        note = take_inbox(state_dir)
        intro = ("RESUMING. Your earlier conversation is not shown; your ledger below is your memory of it. "
                 "Your uncommitted work is in the worktree (see git status/diff). Continue from the ledger's "
                 "'Current focus' / 'Next steps'.")
        if note:
            intro += "\n\nMESSAGE FROM THE SUPERVISOR (takes priority over earlier plans):\n" + note
        log(logf, f"resume ({len(messages)} messages in transcript, ledger={'yes' if ledger.exists() else 'no'})")
    else:
        messages, anchor = [], 0
        intro = "Start the task. Begin by reading the relevant code, then create your ledger."
        log(logf, f"start domain={args.domain} model={model} provider={llm_client.get_provider()}")
    header = build_header(worktree, intro)
    ledger_mtime = ledger.stat().st_mtime if ledger.exists() else 0
    turns_since_ledger, warned = 0, False
    mark = 0

    gen = llm_client.generation_kwargs(args.max_tokens)
    last_sig, repeats = None, 0
    empty_finals = 0
    premature = 0
    for turn in range(1, args.max_turns + 1):
        req = api_messages(messages, anchor, header, mark)
        if size_of(req) > CONTEXT_BUDGET_CHARS:
            na = new_anchor(messages, anchor)
            if na != anchor:
                anchor, warned, mark = na, False, max(na, len(messages) - 4)
                header = build_header(worktree, "CONTEXT TRIMMED: older turns were dropped. Your ledger below is "
                                      "the record of them; the most recent turns follow.")
                log(logf, f"turn {turn}: window trimmed, anchor={anchor}")
                req = api_messages(messages, anchor, header, mark)
        resp = create_with_retry(client, model=model, system=system, messages=req, tools=TOOLS,
                                 timeout=float(os.environ.get("GLM_REQUEST_TIMEOUT", "1200")), **gen)
        u = getattr(resp, "usage", None)          # (Ptolemy) measure the real cost and the cache hit rate
        if u is not None:
            log(logf, f"turn {turn} usage in={getattr(u, 'input_tokens', None)} "
                      f"cache_read={getattr(u, 'cache_read_input_tokens', None)} "
                      f"out={getattr(u, 'output_tokens', None)} req_chars={size_of(req)}")
        content = [block_to_dict(b) for b in resp.content]
        if not content:  # an empty assistant turn would make the next request invalid
            content = [{"type": "text", "text": "(no output)"}]
        messages.append({"role": "assistant", "content": content})
        text = "".join(b.get("text", "") for b in content if b.get("type") == "text").strip()
        if text:
            log(logf, f"turn {turn} says: {text[:600]}")
        calls = [b for b in content if b.get("type") == "tool_use"]
        if not calls and len(text) < 200 and empty_finals < 3:
            # An empty / near-empty answer without tool calls is not a report (seen after API
            # rate-limit retries): ask the model to continue instead of ending the task.
            empty_finals += 1
            log(logf, f"turn {turn}: empty answer without tool calls ({len(text)} chars) - nudging to continue [{empty_finals}/3]")
            messages.append({"role": "user", "content": "Your last reply contained no tool call and no report. "
                             "You have not finished: continue the task with your tools (run the gate, edit, commit). "
                             "Only when the task is complete, reply without a tool call with your full final report."})
            continue
        if not calls and "FINAL REPORT" not in text[:200].upper() and premature < 5:
            # (2026-11-30) GLM sometimes narrates its next step and ends the turn without a tool call; that is not
            # a report. Only a reply that starts with FINAL REPORT ends the task.
            premature += 1
            log(logf, f"turn {turn}: no tool call and no FINAL REPORT ({len(text)} chars) - continuing [{premature}/5]")
            messages.append({"role": "user", "content": "That was not a final report (it does not start with FINAL REPORT). "
                             "Continue the task now with your tools. Only when everything is done, reply without a tool call "
                             "starting with the line FINAL REPORT."})
            transcript.write_text(json.dumps(messages, default=str))
            continue
        if not calls:
            (worktree / "agent_report.md").write_text(text + "\n")
            log(logf, f"finished after {turn} turns; report in agent_report.md")
            transcript.write_text(json.dumps(messages, default=str))
            print(f"[{args.domain}] done in {turn} turns")
            return 0
        sig = json.dumps([[c["name"], c.get("input")] for c in calls], sort_keys=True, default=str)
        repeats = repeats + 1 if sig == last_sig else 0
        last_sig = sig
        if repeats >= 5:
            (worktree / "agent_report.md").write_text(
                "STOPPED BY LOOP GUARD: the same tool call was issued 6 turns in a row.\n\n" + (text or "") + "\n")
            log(logf, f"turn {turn} loop guard: identical tool call x{repeats + 1}; stopping")
            transcript.write_text(json.dumps(messages, default=str))
            print(f"[{args.domain}] stopped by loop guard")
            return 3
        results = []
        for c in calls:
            name, inp = c["name"], c.get("input") or {}
            brief_inp = json.dumps(inp)[:300]
            try:
                out = HANDLERS[name](worktree, inp) if name in HANDLERS else f"ERROR: unknown tool {name}"
            except Exception as e:  # noqa: BLE001
                out = f"ERROR: {type(e).__name__}: {e}"
            log(logf, f"turn {turn} {name} {brief_inp} -> {out[:200].replace(chr(10), ' | ')}")
            results.append({"type": "tool_result", "tool_use_id": c["id"], "content": out})
        if repeats >= 2:
            results.append({"type": "text", "text": f"WARNING: you have issued the identical tool call {repeats + 1} turns in a row. "
                            "It is not making progress. Do something different (inspect the result, run the test, commit, or report)."})
        mt = ledger.stat().st_mtime if ledger.exists() else 0
        if mt != ledger_mtime:
            ledger_mtime, turns_since_ledger = mt, 0
        else:
            turns_since_ledger += 1
        if turns_since_ledger >= LEDGER_STALE_TURNS and turns_since_ledger % 6 == LEDGER_STALE_TURNS % 6:
            results.append({"type": "text", "text": f"REMINDER: .agent/LEDGER.md has not been updated for "
                            f"{turns_since_ledger} turns. Update it now (write_file, whole file)."})
        if not warned and size_of(api_messages(messages + [{"role": "user", "content": results}], anchor, header, mark)) \
                > 0.8 * CONTEXT_BUDGET_CHARS:
            warned = True
            results.append({"type": "text", "text": "CONTEXT WILL BE TRIMMED SOON: older turns will be dropped. "
                            "Update .agent/LEDGER.md NOW with everything you need to keep (findings, hypothesis, "
                            "dead ends, next steps)."})
        note = take_inbox(state_dir)
        if note:
            results.append({"type": "text", "text": "MESSAGE FROM THE SUPERVISOR (takes priority over earlier plans):\n" + note})
            log(logf, f"turn {turn} inbox delivered: {note[:200]}")
        messages.append({"role": "user", "content": results})
        transcript.write_text(json.dumps(messages, default=str))
    log(logf, f"stopped: reached --max-turns {args.max_turns} (resume with --resume)")
    print(f"[{args.domain}] max turns reached; resume with --resume")
    return 2


if __name__ == "__main__":
    sys.exit(main())
