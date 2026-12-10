# LEDGER — apple-dev-player (branch ffmpeg/apple-dev-player, worktree sources_610/wt/apple-dev-player, base 421d0a86c8)

## Goal
Diagnose, with evidence, why developer.apple.com/videos/play/tech-talks/111456/ never calls addSourceBuffer
(MediaSource open, 0 SourceBuffers, first .cmfv/.cmfa segments downloaded, no console/JS error). Fix a web API in
Source/WebCore/ or Source/WebKitLegacy/ if evidence supports (or scoped Quirks.cpp quirk). DONE = root cause w/ evidence
+ committed fix (if any) + agent_report.md at WORKTREE ROOT (committed, latest bd6e7463b6) with verification steps.
NO browser build; supervisor runs webprobe on Mac mini. Final reply FIRST LINE exactly "FINAL REPORT", no tool calls.

## Environment facts
- BLOCKED for me: curl, ssh, launching any app/binary of the browser. python3 urllib for downloads; node v18 (`node --check`).
  write_file ONLY inside worktree (no /tmp) -> harness lives at .agent/fakewindow-test.js (untracked, never commit).
- Supervisor cmd: scp .agent/prelude-adp.js macmini:/tmp/ ; ssh macmini 'cd /tmp/wkgate && WEBPROBE_PRELUDE=/tmp/prelude-adp.js
  DYLD_FRAMEWORK_PATH=/tmp/wkgate/fw-main DYLD_LIBRARY_PATH=/tmp/wkgate/fw-main perl -e "alarm 50; exec @ARGV" ./webprobe
  "https://developer.apple.com/videos/play/tech-talks/111456/" "window.__out" 40'   (NEVER WEBPROBE_SHOW / lsof / apps on mini)
- Downloads in /tmp/apple-player/: play.js (1309 lines), hls.min.js, hls.pretty.js (57802 lines), rtc.min.js, hls-dist.js.
- NO supervisor runtime output received so far. Untracked junk, never commit: .agent/transcript.json, .agent/worker.out,
  .agent/worker.pid, .agent/fakewindow-test.js, agent.log. (.agent/LEDGER.md + .agent/prelude-adp.js + agent_report.md tracked.)

## Findings (static; line numbers = hls.pretty.js unless "play.js")
- play.js L898-935 `new Hls({enablePerformanceLogging:false, fragLoadPolicy, enableRtcReporting:true, debug:false,
  condenseSubtitleTrack:true, useViewportSizeForLevelCap:false, allowFastSwitchUp:true, nativeControlsEnabled:true})`. ERROR handler
  logs ONLY if data.fatal => "no console message" = no fatal hls error => pipeline stuck on a pending RPC/promise.
- Chain: main invoke("demuxer.init",[typeSupported,cfg,id],[]) .pipe(Se(id => xo[id] = new jp)) -> jp.push
  invoke("demuxer.push",[id,13 args],[seg.buffer]) (TRANSFER). Worker Gt.init -> new Gt (ctor trivial), reply(id). Gt.push
  (L7122-68): probe demux/remux pairs, create, append; events forwarded r.on(t,e => N.invoke("demuxer.event",[id,t,e])(()=>{}))
  (empty transfer => structured-clone COPY). INIT_SEGMENT payload (L6036-45) = plain objects + Uint8Array => cloneable.
- RPC Xt (L7225-7290, both threads): Invoke handler runs inside try; ANY sync throw (logger rethrow, DataCloneError posting
  an event) is CAUGHT and answered with MISLEADING error "command X not found" (RPCWorkerCommandNotFound) => sync failure is NOT
  a silent hang; it becomes an RxJS error (qp L27485) hls.js should report. ye()/ge() postMessage itself is OUTSIDE try =>
  double fault => uncaught, no reply => silent hang. Result -> deferers[id](result,error).
- Main Fo handler (L27543-46) for "demuxer.event" IGNORES its reply => missing Result for demuxer.event is NORMAL (leak only).
- Worker logger (L7313-45): each level -> invoke("logger.log",[ns,level,...args])((res,err)=>{ if(err!=null) throw err }) =>
  error reply throws at the log call site: sync inside Gt.push => caught; ASYNC context (promise/timer) => uncaught in worker
  global, pending demuxer.push never answered => SILENT HANG (H5-async).
- Main logger.log handler (L27656-66): walks a.child(path[k]) (throw => error reply), typeof-guarded level call. Logger is
  browser-pino (L21540-21660): root HAS child() (L21628, throws only w/o bindings; hls always passes {name}) => H-logger DEAD.
- Worker blob singleton zp (L27638-68): Gp = new Worker(URL.createObjectURL(Blob(["var exports = {};var module = { exports: exports };
  function define(f){f()};define.amd = true;(" + p0.toString() + ")(true);"], {type:"text/javascript"}))). NO worker.onerror
  attached => script load failure invisible. Throw inside zp => t.error("Failed to create WebWorker.") + RETHROW; Yp(zp,Wp)
  (L27672-85) inline fallback. RPC service created SYNCHRONOUSLY in Hls ctor (this.Lo, L52313-23, Xp(this.logger)) => a throw
  escaping would be an uncaught main-thread exception (symptom says none) => Worker ctor did NOT throw.
- WebCore (this tree) Worker.cpp: create() L81-112 -> WorkerScriptLoader::loadAsynchronously with CSP EnforceChildSrcDirective,
  FetchOptions SameOrigin/Default/Follow/Destination::Worker. validateWorkerResponse (WorkerScriptLoader.cpp L156-172): non-2xx,
  nosniff, or MIME not script => ResourceError. Worker::notifyFinished (L196-224): if loader failed => queueTaskToDispatchEvent
  plain Event("error") (NOT ErrorEvent) => NO console message at all; only an `error` listener on the Worker object sees it.
  dispatchEvent (L226+) reports to console only for ErrorEvent (runtime errors). => "worker script never loaded" is 100% silent
  for hls.js and matches the symptom exactly. CSP of developer.apple.com unknown (prelude reads it back via XHR).
- Ruled out: ManagedMediaSource (fallback L4655), worker-only syntax (same source both threads), DataCloneError on init args,
  isTypeSupported answers, getVideoPlaybackQuality (guarded), worker ctor throw (inline fallback), logger child(). Bundle API
  scan: no WASM/Atomics/SAB/BigInt/structuredClone/queueMicrotask/WeakRef/Proxy/importScripts/fetch/MessageChannel/indexedDB/
  rVTC/canConstructInDedicatedWorker. Worker.cpp L88: nested workers unsupported (not relevant: page worker is top-level).

## Done
- .agent/prelude-adp.js COMMITTED (bd1f2febb1, 36d4e00294, 10376fcb4e, bd6e7463b6): MSE/XHR/fetch hooks, Worker ctor wrap
  (blob worker tracer: k:'start' with 39 feature keys + 23 JSC syntax probes; hooks self.postMessage/onmessage; RPC msgs
  {__probe:o}; k:'out' flush done = module.exports populated), worker-object 'error' listener now labels plain-Event load
  failures as "worker-load-failed", pino re-arm, CSP XHR, at 22 s sets window.__out JSON. node --check PASS; offline harness
  .agent/fakewindow-test.js PASSES (identical output to before).
- agent_report.md at worktree root: REPLACED + committed 00740e19cb, updated bd6e7463b6 (§2.2 nuance on sync throws/no onerror/
  child(); §5 outcome->fix table incl. async-throw + double-fault rows, demuxer.event fire-and-forget note). No Source/ edits.

## Gate status
- No offline gate. Verification = supervisor webprobe run with /tmp/prelude-adp.js (__out JSON + stderr "console:" lines).

## Current focus / hypotheses (ranked; prelude output decides)
- H-script (PRIME): worker blob script load fails (CSP child-src w/o blob:, MIME/nosniff, blob fetch in WorkerScriptLoader) =>
  Worker::notifyFinished dispatches plain Event, hls.js has no listener, no console => silent. Evidence: worker record with
  "worker-load-failed" and no 'start'. Fix candidate: find why blob: worker script fails in this build (read
  WorkerScriptLoader::loadAsynchronously / blob handling in CachedResourceLoader or LoaderStrategy; CSP of the page).
- H5-async: worker runs ('start' present) but logger.log error reply thrown in async context => push never answered.
- Double fault: postMessage throws in Result path. Evidence: push sent, no Result, error/tracer-throw records.
- H-main: everything green through INIT_SEGMENT event but no addSourceBuffer => main-thread fork logic (next prelude iteration).

## Dead ends
- curl/ssh/apps blocked; no jsc shell. ManagedMediaSource missing alone is not a blocker. Worker ctor throw => inline fallback.
- Worker-only syntax gap ruled out; static API scan found nothing worker-specific -> do not re-scan.
- Sync throws inside worker handlers are caught and replied (misleading text) => cannot alone explain a SILENT hang.
- Logger default lacks child(): FALSE (browser-pino has it) -> do not re-check.
- Harness lessons: Blob parts join with ""; fake Blob must flatten nested Blob parts; tracer msgs are {__probe:o} wrapped;
  "sent record false" in harness output is a harness-regex artifact (JSON drops undefined), tracer is correct.

## Next steps
1. If supervisor output arrives: analyse per agent_report.md §5 — "worker-load-failed"? 'start' from worker? done flag? invoke/
   result pairs for demuxer.init/push/logger.log? tracer-throw/error records? CSP meta? -> pick hypothesis.
2. For H-script: read WorkerScriptLoader::loadAsynchronously + ContentSecurityPolicy child-src/blob handling in this tree, find
   the 10.6-specific or blob-specific bug, implement fix in Source/WebCore or Source/WebKitLegacy (or Quirks.cpp scoped to
   developer.apple.com), update report + ledger, commit by explicit path.
3. Otherwise (no output): reply FINAL REPORT (first line "FINAL REPORT", no tool calls): findings + supervisor verification
   steps + MANUAL items.
