# Task: eme-widevine — Encrypted Media Extensions with the Widevine CDM on 10.6 (STAGE 1 of 3)

## Why
Amazon, bitmovin, Spotify, YouTube Movies etc. need EME (`navigator.requestMediaKeySystemAccess`). Safari's DRM
(FairPlay via AVFoundation AVContentKeySession) does not exist on 10.6. Desktop Widevine is **L3 = software only**
(no GPU / protected path needed), so a self-built browser can host Google's Widevine CDM exactly as Firefox does.
The user already made the Widevine CDM run on stock 10.6 in PowerFox (his Firefox 153 backport) — reuse that.

## Stage plan (you do STAGE 1 only)
- **Stage 1 (this task):** EME on, a Widevine `CDMFactory`/`CDMPrivate`/`CDMInstance`/`CDMInstanceSession` backend
  that loads `libwidevinecdm.dylib` through the Chromium CDM interface (cdm::ContentDecryptionModule_10/11 +
  Host_10/11), and the license-request round: requestMediaKeySystemAccess("com.widevine.alpha") resolves,
  createMediaKeys, createSession("temporary"), generateRequest("cenc", <pssh>) fires a `message` event carrying a
  real Widevine license challenge. No decryption/playback yet.
- Stage 2 (later): CENC samples through the FFmpeg MSE pipeline using the CDM's decrypt-only call
  (AV_PKT_DATA_ENCRYPTION_INFO from FFmpeg's mov demuxer -> cdm Decrypt -> existing decoders), waitingforkey.
- Stage 3 (later): ClearKey-encrypted offline gate media + real-site checks (bitmovin).

## Starting material (READ FIRST)
1. **PowerFox 10.6 Widevine support** — git branch `10.6-backporting` in `~/powerfox` (the user's repo; read via
   `git -C ~/powerfox show 10.6-backporting:<path>`, do NOT check it out or commit there):
   `tools/legacy-macos/widevine-cdm-support/{README?,build.sh,harness.c,host11.cpp,host11_standalone.h,shim.c,hooks.s,subscripting.m,la.m}`
   and the Gecko side `dom/media/gmp/*` commits on that branch (`git -C ~/powerfox log 10.6-backporting --oneline -- dom/media/gmp tools/legacy-macos`).
   Key hard-won facts from that work: the CDM wedged at init in a livelock inside libSystem's __pthread_testcancel /
   per-thread lock machinery — fixed by neutering __pthread_testcancel for the CDM (commit af99a88d4b56); libSystem
   10.7+ symbols the CDM imports are provided by the shim; CoreGraphics/CoreText symlink stubs ship with it; it must
   accept large dyld slides (bbf550a9c2d1); the service certificate must be retained across the dummy-init
   deinitialize (ef37a782bcec). Port what you need into WebKit (keep attribution comments: "from PowerFox
   10.6-backporting <commit>").
2. **WebKit's own ClearKey CDM** is the in-tree reference for the backend shape:
   `Source/WebCore/platform/encryptedmedia/clearkey/CDMClearKey.{h,cpp}`, `CDMFactory.cpp` (registration),
   `CDMPrivate.h`, `CDMInstance.h`, `CDMInstanceSession.h`; JS side `Source/WebCore/Modules/encryptedmedia/*`.
3. Chromium CDM interface header (`content_decryption_module.h`) — PowerFox's tree has it
   (`git -C ~/powerfox show 10.6-backporting:dom/media/gmp/widevine-adapter/content_decryption_module.h` or find it with
   `git -C ~/powerfox ls-tree -r --name-only 10.6-backporting | grep content_decryption_module`). Copy into the
   backend directory with its license header.

## CDM binary — never ship or commit it
Google's binary is NOT part of our tree or DMG. Resolve at runtime, first hit wins:
  env `WK_WIDEVINE_CDM` (path to the dylib) ->
  `~/Library/Application Support/Firefox/Profiles/*/gmp-widevinecdm/<highest version>/libwidevinecdm.dylib` ->
  PowerFox's profile equivalent. The CDM is **x86_64 only**: on i386, or if no CDM is found, Widevine is simply not
  offered (requestMediaKeySystemAccess rejects NotSupportedError) — never crash.
Test machine has it: macmini user `server`, `~/Library/Application Support/Firefox/Profiles/*/gmp-widevinecdm/4.10.3050.0/`.

## Build switch
`build_610.sh` honours **WK_EME=ON** (default OFF; -DENABLE_ENCRYPTED_MEDIA). Every build/gate of yours runs with it:
    WK_EME=ON WK_TEST_HOST=macmini ../../../tests/offline/run-webcore-gate.sh . --suite all
Fix any 10.7+ symbol the switch drags in (gate prints NEW UNRESOLVED C++ SYMBOLS; check
../../../tools/10.6-c-symbol-universe.txt.gz and ../../../tools/10.6-class-universe.txt). If ENABLE_ENCRYPTED_MEDIA
pulls in the FairPlay/AVContentKeySession backend (CDMFairPlayStreaming, *AVFObjC*), keep that compiled out.

## Test machine
slmacpro is OFFLINE. Gate on the Mac mini (10.6.8 Server, Core 2 Duo, GeForce 9400M): set `WK_TEST_HOST=macmini`.
Two other workers (webcrypto, native-hls) also gate there; the gate serializes itself — just wait.
Do NOT run `lsof` (or anything that walks every process's sockets) on macmini: it kernel-panics 10.6.8.

## Tests (EXCEPTION to the read-only rule: write NEW files straight into the gate)
`../../../tests/offline/webcore/js/108-eme-widevine-request.html` (ES5), checks:
- `typeof navigator.requestMediaKeySystemAccess === "function"`, `window.MediaKeys` exists.
- ClearKey sanity (WebKit's in-tree CDM): access for "org.w3.clearkey" + keyids initData -> `message` event.
- Widevine: requestMediaKeySystemAccess("com.widevine.alpha", [{initDataTypes:["cenc"],
  videoCapabilities:[{contentType:'video/mp4; codecs="avc1.42E01E"'}]}]) resolves; keySystemAccess.keySystem
  is "com.widevine.alpha"; createMediaKeys(); createSession("temporary"); generateRequest("cenc", <a fixed valid
  Widevine pssh box you embed in the page>) -> `message` event, messageType "license-request", message length
  > 100 bytes (a real challenge; log its length). Unsupported config (e.g. a bogus codec) rejects
  NotSupportedError. A second session works; session.close() resolves.
- If no CDM is installed the Widevine checks must report "SKIP: no CDM" — but on macmini the CDM IS present, so
  the acceptance run must show the real challenge.

## Hard constraints
All existing gate pages stay PASS (compare with the supervisor's macmini baseline: full 44-45/48; known
macmini-only flakes: 85/93/94 progressive timeouts, 96 startup-seek 2/4 on main too). YouTube must never regress
(VP9/MSE pages 86-89, 102, 105 must pass). 10.6 toolchain: no std::optional/variant (WTF::Optional), no C++20.
Load the CDM in-process (WebKit legacy WebView in webprobe; WebContent process in the Nightly app) — note in the
report whether the WebKit2 sandbox profile blocks the dlopen and what you changed for it, if anything.

## Writable area
Source/WebCore/platform/encryptedmedia/** (new `widevine/` subdir), Source/WebCore/Modules/encryptedmedia/** only if
a guard is needed, Source/WebCore/Sources*.txt / PlatformMac.cmake / SourcesCocoa.txt for new files,
Source/WebKit sandbox profile only if the dlopen needs it, plus the gate-page exception above. Else -> MANUAL.
Commit by explicit path. Never `--clean` with uncommitted work.

## Done
Page 108 PASS 3 runs in a row on macmini with a real Widevine challenge logged; no new FAILs vs baseline.
Then FINAL REPORT (first line `FINAL REPORT`): design, files, what was ported from PowerFox (commits), CDM
interface version negotiated, challenge length, sandbox findings, gate output, what Stage 2 needs.

## Supervisor note (2026-12-05 18:10) — your CommonCryptoSPI.h / CCStatus failure was NOT yours
build_610.sh now defaults WK_WEB_CRYPTO=ON (Web Crypto merged to main with a 10.6 portable backend). Your branch was
based on main from before that merge, so your build compiled upstream's 10.7+ crypto/mac code. The supervisor has
merged current main (incl. Source/WebCore/crypto/mac/PortableCrypto.*) into your branch; the CCStatus errors should
be gone. Rebuild and continue from your ledger's next step. Do not touch Source/WebCore/crypto/**.
Main also gained gate pages 109/110 (HLS) — they must stay PASS.
