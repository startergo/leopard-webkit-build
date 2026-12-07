# Task: eme-widevine STAGE 4 — Widevine video through the CDM's DecryptAndDecodeFrame

Worktree sources_610/wt/eme-widevine, branch ffmpeg/eme-widevine (fast-forwarded to main 1efc69d3ea, which contains
stages 1-3 plus the supervisor's online fixes). Read first: .agent/stage3/agent_report.md, .agent/stage3/LEDGER.md,
agents/tasks/eme-widevine-s3.md (constraints carried over).

## What the supervisor found online (2026-12-06 night, macmini, js/eme-online/eme-widevine-online.html)
Shaka angel-one + https://cwip-shaka-proxy.appspot.com/no_auth: license accepted (1715-byte challenge, 5 keys usable).
Supervisor commits on top of your stage 3: ea5605c493 (host replied with its own empty buffer instead of the one the
CDM passed to SetDecryptedBuffer), ab60fe4095 (Decrypted blob had no u32 length), 8ce73e65e5 (8-byte IV zero-padded to
16), f214fd9a38 (QueryOutputProtectionStatus answered: succeeded, links 0, protection 0; plus kid/iv logging).
Result: AUDIO decrypt-only (cdm->Decrypt) works for every sample (~0.5-1 ms). VIDEO decrypt-only returns kSuccess for the
first 2-3 samples (same KID 800aacaa..., consecutive IVs) and kNoKey for every later one: the Widevine CDM's policy does
not release clear video to the host. PowerFox on 10.6 saw the same (decrypt-only video = no playback); its working
path is the CDM's own decoder. Playback therefore stops right after the clear lead (~8 s).

## Goal
Encrypted VIDEO goes through cdm::ContentDecryptionModule_11/10::InitializeVideoDecoder + DecryptAndDecodeFrame in
WebKitWidevineHost; decoded frames (cdm::VideoFrame_2: I420/YV12 planes, strides, size, timestamp) come back to the
browser and enter the existing present pipeline (MediaPlayerPrivateFFmpeg / direct pipeline pushFrame) in place of
the FFmpeg-decoded frame. Audio keeps decrypt-only + FFmpeg decode. Unencrypted video (YouTube) keeps exactly the
current path.
1. Protocol v3: InitializeVideoDecoder(codec, profile, coded size, extradata/avcC), DecryptAndDecodeFrame(sample +
   CENC info + timestamp) -> DecodedFrame(status, timestamp, format, w, h, plane offsets/strides, pixels),
   ResetDecoder, DeinitializeDecoder; kNeedMoreData = no frame yet (decoder pipeline delay) — handle it; flush at EOS
   / seek (empty buffer drains). Keep v2 Decrypt for audio.
2. Host: implement Host::Allocate for frame buffers; a VideoFrame_2 implementation; answer kNoKey by holding like
   today. Frame transfer: a 640x360 I420 frame is 345 KB — measure; if the socket copy is too slow at 30 fps use a
   shared-memory ring (mmap of a file or shm_open, both on 10.6) for pixels, socket only for metadata.
3. Browser: for an encrypted video stream with a Widevine decryptor, the video pump sends packets to the host instead
   of avcodec; frames are converted (I420 -> the pipeline's format, reuse existing swscale/upload code) and presented
   with their pts. Seek/flush resets the CDM decoder. If InitializeVideoDecoder fails (codec unsupported by the CDM)
   report a decode error, don't hang.
4. Clear lead + encrypted video in one stream: clear packets keep going to avcodec until the first encrypted one?
   Simpler and what Chromium does: once the stream is encrypted (tenc present), ALL its video packets go to the CDM
   decoder (it accepts clear samples, subsample-less InputBuffer_2 with no key id). Do that.

## Acceptance
Online: js/eme-online/eme-widevine-online.html (supervisor runs it; you may add query options) plays angel-one past
30 s with frames decoded > 0 after the clear lead, corrupted 0, no waitingforkey stall; report fps and CPU on the
2-core macmini. Offline: 108, 114, 115 PASS; full --suite all on macmini no new FAILs vs main (flakes 85/93/94/96/99);
YouTube 86-89/102/105/106 and HLS 101/109-113 PASS — YouTube must NEVER regress.

## Hard constraints
NEVER lsof on macmini (kernel panic). No apps/tabs on macmini; hidden webprobe only. 10.6 toolchain (no C++20,
WTF::Optional). Commit by explicit path; never --clean with uncommitted work. Do not touch Source/WebCore/crypto/**.

## Writable area
Source/WebCore/platform/encryptedmedia/** (incl. widevine/host), Source/WebCore/platform/graphics/ffmpeg/**,
PlatformMac.cmake / Sources*.txt, tests/offline/webcore/js/eme-online/* and 108/114/115 pages (heredoc). Else MANUAL.

## Done
FINAL REPORT (first line FINAL REPORT): design, protocol v3, frame transfer + measured cost, files, gate output,
what the online run needs the supervisor to check, remaining (VMP, persistent licenses, HW decode).

## SUPERVISOR NOTE (2026-12-07 01:35) - also fix page 114 flake
Main 1efc69d3ea (= your stage 3 + supervisor online fixes) fails 114 in 3 of 4 runs on macmini: "appended v=8.01 a=2.02",
playback stops at currentTime 2.02 (audio SourceBuffer stops after the first segment; video fine). 115 and 87 pass.
Find why the audio append stalls (encrypted audio, ClearKey decryptor) and fix it alongside stage 4; 114 must pass 3/3.

