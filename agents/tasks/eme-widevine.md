# Task: eme-widevine STAGE 2 — run the Widevine CDM in a separate host process

Worktree: sources_610/wt/eme-widevine, branch `ffmpeg/eme-widevine` (same as stage 1). Build/gate with
`WK_EME=ON`: `WK_TEST_HOST=macmini tests/offline/run-webcore-gate.sh sources_610/wt/eme-widevine --suite js --only "108-"`
(add `WEBPROBE_STDERR=1` to keep the browser's stderr in /tmp/webprobe-stderr-108-*.log).

## Where stage 1 ended (read .agent/stage1/agent_report.md and .agent/stage1/LEDGER.md first)
- Stage 1 (your commits 7bbbd03c74..cb3508329d) loads the CDM IN the browser process: CDMModuleLoader + shim +
  CDMWidevine.{h,cpp} under Source/WebCore/platform/encryptedmedia/widevine/.
- Supervisor since then: merged current main (3315c9d041: HLS fixes, pages 111-113 now PASS on main); fixed the shim's
  MPO_INSERT_SEND_RIGHT (0x10, was 0x1 -> CDM FATAL "mach_msg invalid destination port", 63549aeb63); turned your
  MANUAL B1 on: WebKitEncryptedMediaAPIEnabledKey defaults YES under ENABLE(ENCRYPTED_MEDIA) (a55ae7d601).
- Result on macmini after those: requestMediaKeySystemAccess exists, "WidevineLoader: Loaded CDM .../gmp-widevinecdm/
  4.10.3112.0/libwidevinecdm.dylib", InitializeCdmModule runs, then the shim's TLS emulation writes into the MAIN
  thread's pthread record (`PFSEQ tlv_bootstrap[3..5] off=0x88/0x90/0x0 th=0x7fff70d03cc0`, main thread) and WebKit no
  longer recognises its main thread: "WebKit Threading Violation - -[WebView stringByEvaluatingJavaScriptFromString:]
  called from secondary thread" logged FROM the main thread, then no result (page 108 "<no result / crash>").
- Conclusion: the CDM + shim cannot share a process with WebKit. PowerFox (~/powerfox, branch 10.6-backporting) runs
  it in a separate GMP plugin process; tools/legacy-macos/widevine-cdm-support/harness.c is a standalone loader that
  already drives the CDM to a license request on 10.6 — the natural starting point for the host.

## Goal
1. A small x86_64 10.6 executable `WebKitWidevineHost` built by the WebCore build (same POST_BUILD mechanism as the
   shim) into WebCore.framework/Versions/A/widevine/. It alone loads the shim + CDM (all TLS/pthread/mach hacks stay in
   it), implements cdm::Host_10/11, and talks to WebKit over a socketpair fd passed at posix_spawn (length-prefixed
   binary messages; or Mach if you have a reason — say why). Keep the message set open for stage 3 (Decrypt /
   DecryptAndDecodeFrame of samples): version the protocol.
2. WebCore side: CDMModuleLoader no longer dlopens the CDM. It finds the CDM path (same order as stage 1) and the host
   binary; CDMInstanceWidevine spawns one host per CDMInstance (or one shared — justify), forwards Initialize /
   SetServerCertificate / CreateSessionAndGenerateRequest / UpdateSession / CloseSession / RemoveSession, and a reader
   thread delivers the host callbacks (OnSessionMessage, OnResolveNewSessionPromise, OnResolvePromise,
   OnRejectPromise, OnSessionKeysChange, OnExpirationChange, OnSessionClosed) to the main thread.
3. Robustness: host crash/exit/unreachable -> pending promises reject (InvalidStateError), sessions close, the page
   keeps working; WebKit never crashes. Host exits when its CDMInstance is destroyed or the browser process dies (EOF on
   the socket). No orphaned host after webprobe exits (check with `ps ax | grep WebKitWidevineHost` on macmini).
4. supportsKeySystem must stay cheap and must not start the CDM in-process (spawn lazily, or validate by path only).

## Acceptance
Page 108 PASS 3 runs in a row on macmini with a real challenge (> 100 bytes; log its length), second session works,
session.close() resolves. Full gate `--suite all` on macmini: no new FAILs vs main (baseline flakes: 85/93/94/99
progressive timeouts, 96 startup-seek). YouTube pages 86-89/102/105/106 and HLS 101/109-113 must PASS.

## Hard constraints
- NEVER run `lsof` on macmini (it kernel-panics 10.6.8). Use ps / log files.
- Do not open tabs or apps on macmini; webprobe (hidden) only. The user tests in Safari there.
- 10.6 toolchain: no std::optional/variant (WTF::Optional), no C++20; host is C/C++ against the 10.6 SDK.
- Do not touch Source/WebCore/crypto/**, platform/graphics/ffmpeg/**, or gate pages other than 108.
- Commit by explicit path. Never `--clean` with uncommitted work.

## Writable area
Source/WebCore/platform/encryptedmedia/** (incl. widevine/host/), Source/WebCore/Modules/encryptedmedia/** only for a
guard, Source/WebCore/PlatformMac.cmake / Sources*.txt / SourcesCocoa.txt, tests/offline/webcore/js/108-*.html (via
run_shell heredoc). Packaging of the host binary in the app/DMG (build_610.sh) -> MANUAL item with the exact change.

## Done
FINAL REPORT (first line `FINAL REPORT`): design + protocol, files, what came from PowerFox (commits), CDM interface
version, challenge length, process lifetime evidence, gate output, MANUAL items, what stage 3 (decrypt + playback)
needs.
