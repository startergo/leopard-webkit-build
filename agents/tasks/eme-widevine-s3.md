# Task: eme-widevine STAGE 3 — decrypt and play EME-protected media (ClearKey offline, Widevine online)

Worktree: sources_610/wt/eme-widevine, branch `ffmpeg/eme-widevine` (fast-forwarded to main 7eb8572e9c, which now
contains your stages 1+2). main's build_610.sh now builds with ENABLE_ENCRYPTED_MEDIA=ON by default; the
widevine/ directory inside WebCore.framework (host + shim) is packaged by the existing framework copy.
Gate: `WK_TEST_HOST=macmini tests/offline/run-webcore-gate.sh sources_610/wt/eme-widevine --suite js --only "<N>-"`.

Read first: .agent/stage2/agent_report.md and .agent/stage2/LEDGER.md (protocol v1, CDMHostProcess, host layout),
agents/tasks/eme-widevine-s2.md (constraints carried over).

## Where things are
- EME → CDM works: page 108 gets a 1723-byte Widevine license request from WebKitWidevineHost, two sessions, close.
- The FFmpeg media player has NO EME hooks at all: grep platform/graphics/ffmpeg for cdmInstanceAttached /
  initializationDataEncountered / waitingForKey finds nothing. Encrypted fMP4 (encv/enca + tenc + pssh, per-sample
  senc/saiz/saio) is currently fed to the decoders as ciphertext.
- FFmpeg 4.4's mov demuxer already parses CENC: per-packet AV_PKT_DATA_ENCRYPTION_INFO side data
  (av_encryption_info_get_side_data: scheme, key_id, iv, subsamples, crypt/skip pattern) and the stream's
  AV_PKT_DATA_ENCRYPTION_INIT_INFO (pssh). Use those; do not re-parse boxes by hand.
- ClearKey: WebKit's CDMClearKey has no decryptor for this port (upstream decrypts in GStreamer).

## Goal
1. Player EME plumbing (MediaPlayerPrivateFFmpeg + SourceBufferPrivateFFmpeg / FFmpegDemuxer, both MSE and
   progressive/HLS-fMP4): fire `encrypted` (initializationDataEncountered with the pssh, initDataType "cenc"),
   accept cdmInstanceAttached/Detached, report waitingForKey / waitingForKeyChanged, attemptToDecryptWithInstance.
2. A decrypt step BEFORE decode for encrypted packets (audio and video): packet + its encryption info -> the attached
   CDMInstance -> clear bytes -> the existing decoders. Hold (do not drop) packets whose key is not usable yet and
   resume on keyschange. Support 'cenc' (AES-CTR, subsamples) and 'cbcs' (AES-CBC pattern 1:9) at least.
3. ClearKey decryptor in-process (CommonCrypto AES on 10.6 is fine) — this makes an OFFLINE gate possible.
4. Widevine: protocol v2 in WebKitWidevineHost: Decrypt(InputBuffer_2: data, key_id, iv, subsamples, scheme,
   pattern) -> cdm::ContentDecryptionModule::Decrypt -> DecryptedBlock back. Batch or pipeline so 30 fps video +
   audio is not limited by one round-trip per sample (measure: decrypt latency per sample in the log).
5. New gate pages (heredoc into tests/offline/webcore/js/):
   - 114: ClearKey MSE fMP4 (H.264 + AAC, cenc), keys from a JSON license generated in the page; asserts `encrypted`
     fired, video plays > 3 s with frames decoded (getVideoPlaybackQuality().totalVideoFrames grows,
     corruptedVideoFrames stays 0) and no media error. Generate the media with the Homebrew ffmpeg/Bento4 or
     shaka-packager on the build host (whatever is installed; say which) into tests/offline/webcore/js/media/eme/,
     keep it small (< 2 MB), commit the generation script under tools/.
   - 115: same with cbcs if the packager can make it.
   - Widevine end to end is ONLINE only (not a gate page): a hidden webprobe page on macmini that plays a public
     Widevine test stream with its public test license server (e.g. Shaka demo assets / cwip-shaka-proxy, Bitmovin
     or Axinom test vectors — use one whose license server accepts unsigned (non-VMP) clients; report which work
     and which refuse and with what error). Report currentTime reached and frames decoded.

## Acceptance
114 (and 115 if made) PASS 3x on macmini; 108 still PASS; online Widevine run plays > 10 s with decoded frames
(or a documented refusal from every tried license server, with the server's error); full `--suite all` on macmini
no new FAILs vs main (baseline flakes 85/93/94/96/99). YouTube pages 86-89/102/105/106 and HLS 101/109-113 PASS —
YouTube must NEVER regress: unencrypted packets must take exactly the old path (no extra copies, no locks).

## Hard constraints
- NEVER run `lsof` on macmini (kernel panic). Use ps / logs.
- Do not open tabs or apps on macmini; hidden webprobe only — the user tests in Safari there.
- 10.6 toolchain: no std::optional/variant (WTF::Optional), no C++20.
- Do not touch Source/WebCore/crypto/** or other gate pages. Commit by explicit path; never `--clean` with
  uncommitted work.

## Writable area
Source/WebCore/platform/encryptedmedia/** (incl. widevine/host, clearkey), Source/WebCore/platform/graphics/ffmpeg/**,
Source/WebCore/Modules/encryptedmedia/** (guards/glue only), Source/WebCore/html/HTMLMediaElement.* only if a hook is
missing (say why), PlatformMac.cmake / Sources*.txt, tests/offline/webcore/js/114-*/115-* and media/eme/ (heredoc),
tools/make_cenc_media.sh. Anything else -> MANUAL.

## Done
FINAL REPORT (first line `FINAL REPORT`): design, decrypt path per media type, protocol v2, perf numbers (decrypt
latency, fps on the 2-core macmini), files, gate output, online Widevine results per service, MANUAL items, what
remains (VMP, persistent licenses, HW decode).

## SUPERVISOR NOTE (2026-12-06 13:45) - READ FIRST, overrides the 108 diagnosis below
The 108 failure is NOT a stale host copied from main. Your protocol v2 host does not COMPILE: build-610-eme-widevine/gate-build.log line ~117860 shows 7 errors in host/HostImpl.cpp (unknown type Reader at 302; cdm::kCbcs missing at 354 - the enum in content_decryption_module.h/CDMStandalone.h is cdm::EncryptionScheme {kUnencrypted,kCenc,kCbcs} - check which header the host includes; DecryptedBlockImpl abstract: SetDecryptedBufferToRelease unimplemented at 364; cdm11/cdm10 undeclared at 365-368). shim/build.sh then left the 12:39 protocol-v1 binary in place and printed built anyway; the supervisor fixed that in a29418d253 (old host deleted first, every compile checked), so a failed host build now shows as WARNING: WebKitWidevineHost build failed. Do NOT add a v1 fallback in the browser: fix the host compile errors, rebuild, then re-gate 108, 114, 115.

