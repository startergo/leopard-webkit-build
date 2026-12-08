# LEDGER — eme-widevine STAGE 4 (CDM DecryptAndDecodeFrame for video)

## Goal
Encrypted VIDEO decoded by the CDM (host -> cdm InitializeVideoDecoder + DecryptAndDecodeFrame, protocol v3); I420 VideoFrame_2 -> AVFrame ->
present pipeline (pumpVideo). Audio stays decrypt-only (v2 Decrypt). Clear video unchanged. From the FIRST ENCRYPTED packet on ALL video packets go
to the CDM decoder. NoKey = hold (waitingforkey); NeedMoreData = consumed, no frame; Reset at flush/seek; EOS drain = empty block; Deinit at
teardown/decryptor change. DONE = commits on ffmpeg/eme-widevine + reply "FINAL REPORT".

## Done (ALL COMMITTED on ffmpeg/eme-widevine, tree clean except untracked .agent/ Tools/verify_*.py agent.log)
6068569dae protocol v3 + host video decoder (WebKitWidevineHost, content_decryption_module.h bundled Chromium header)
2fad11fac4 CDMDecryptor video-decoder interface (createVideoDecoder/decodeVideo/reset/destroyVideoDecoder, planar DecodedVideoFrame)
68cec250f0 CDMHostProcess v3 replies + roundTrip()      68e97a1b60 CDMDecryptorWidevine (supportsVideoDecoding() true only here)
7caf3eb2d4 FFmpegCDMDecrypt::fillEncryptedBlock (parses AV_PKT_DATA_ENCRYPTION_INFO, packet untouched)
a19f65ec04 FFmpegDemuxer.{cpp,h}: pumpVideo -> createVideoDecoderIfNeeded / decodeVideoPacketViaCdm (NoKey = prepend + heldForKey, NeedMoreData =
consumed, other = drop + m_videoDecodeErrors), drainVideoDecoderIfActive at EOS (m_workerDone && fifo empty), resetVideoDecoderIfActive at
flush/seek/reopen, destroyVideoDecoderIfActive at dtor/setDecryptor/seek-from-start; avFrameFromCdmFrame (I420/YV12 planes -> AVFrame, BT.709
limited); dtor one-shot WTFLogAlways stats line. `<wtf/Assertions.h>` included for WTFLogAlways.
Read-through DONE: braces 452/452, parens 2458/2458, formats OK (%u with unsigned, %d with int), no TODO/stubs.

## Gate status
Cannot run here (needs macmini). Supervisor: WK_TEST_HOST=macmini tests/offline/run-webcore-gate.sh <wt> --suite js --only "108-"; 108/114/115 PASS;
--suite all no new FAILs vs main (flakes 85/93/94/96/99); YouTube 86-89/102/105/106 + HLS 101/109-113 must stay PASS.
Supervisor online: js/eme-online/eme-widevine-online.html angel-one past 30 s; look for "[FFmpeg MSE EME] CDM video decoder: N frames decoded..."
log line at teardown for avg/max decode us (frame transfer = plain socket copy of I420, 640x360 = 345 KB; no shm ring).

## Current focus
FINAL REPORT delivered. Nothing in progress.

## Next steps
Only if the supervisor reports build breaks or runtime problems: fix inside the writable area, re-read, commit by explicit path.

## Dead ends
- Decrypt-only video: kNoKey after 2-3 samples (Widevine policy). Mid-stream flush impossible -> drain only at workerDone. Shm ring NOT implemented
(socket copy measured by the dtor log first). Annex B conversion NOT needed (samples as muxed / AVCC). ClearKey stays legacy
(base CDMDecryptor::supportsVideoDecoding() false). Lock not recursive: helpers called with m_decoderLock held. NEVER `find /`.
Long outputs truncate ~1.5 KB -> read <= 14 lines/call with `| cut -c1-126`. One edit per tool block; ALWAYS pass path= to str_replace.
FFmpeg headers: ../../../dist/ffmpeg-106/include/libav*/ (read-only). outer repo = ../../...

## Operational
cwd = worktree sources_610/wt/eme-widevine. 10.6 toolchain: no C++20, WTF::Optional. Do NOT commit .agent/, Tools/verify_*.py, agent.log.
