FINAL REPORT

## Design

Encrypted H.264 video is now decoded by the Widevine CDM's own decoder instead of FFmpeg. Audio keeps the decrypt-only path (protocol v2 `Decrypt` + FFmpeg decode), and unencrypted video (YouTube, HLS) is untouched.

**Browser side (FFmpegDemuxer, video pump).** Once the stream is encrypted, *all* video packets go to the CDM decoder, including clear ones in the clear lead after the first encrypted packet — the Chromium model. The decision is made per packet: `supportsVideoDecoding() && (m_videoCdmDecoderActive || item.encrypted)`. Only `CDMDecryptorWidevine` returns true, so ClearKey keeps the legacy path.

- `createVideoDecoderIfNeeded()` — lazily creates the decoder on the first packet: H.264 only (otherwise `m_videoCdmDecoderFailed` → packets are dropped with a log line, never a hang), coded size from `codecpar` falling back to the decoder, profile idc = `profile & 0xFF` mapped to the CDM's `VideoCodecProfile`, format I420, scheme Cenc, extra data = `codecpar->extradata` (the avcC as muxed). Samples are sent exactly as muxed (AVCC); no Annex B conversion.
- `decodeVideoPacketViaCdm()` — builds the `EncryptedBlock` via `fillEncryptedBlock` (CENC info from `AV_PKT_DATA_ENCRYPTION_INFO`, subsamples untouched) or a clear, subsample-less block with an empty key id; calls `decodeVideo(block, ptsUs)`. `Success` → frames converted by `avFrameFromCdmFrame` and pts taken from the CDM's timestamp (0 is valid); `NeedMoreData` → packet consumed, nothing out (pipeline delay); `NoKey` → packet handed back, the caller prepends it, sets `heldForKey` and `waitingforkey`; other → packet dropped, `m_videoDecodeErrors++`.
- The keyframe gate (`m_videoNeedKeyframe`) is preserved: NoKey never clears it, so a held keyframe is still decoded as one after the key arrives.
- `resetVideoDecoderIfActive()` at flush/seek/reopen boundaries; `destroyVideoDecoderIfActive()` at teardown, `setDecryptor`, and seek-from-start; `drainVideoDecoderIfActive()` once at EOS (`m_workerDone` and fifo empty) with an empty block until `kNeedMoreData`.
- Locking: the helpers run with `m_decoderLock` already held (it is not recursive); order `m_decoderLock → m_videoQueueLock` unchanged.
- A one-shot `WTFLogAlways("[FFmpeg MSE EME] CDM video decoder: %llu frames decoded, %llu need-more-data, %llu no-key, decode avg %llu us, max %llu us")` in the destructor measures the decode round-trip. `#include <wtf/Assertions.h>` was added — it was needed (an existing line already used `WTFLogAlways` without it, which would have been a build error).

**Protocol v3 (host ↔ browser).** `InitializeVideoDecoder(codec, profile, coded size, extradata)` → status; `DecryptAndDecodeFrame(sample + CENC info + timestamp)` → status + `DecodedFrame(timestamp, format, w, h, plane offsets/strides, pixels)`; `ResetDecoder`; `DeinitializeDecoder`. v2 `Decrypt` is kept for audio.

**Host (WebKitWidevineHost).** Implements `cdm::Host::Allocate` (frame buffers), a `cdm::VideoFrame_2` (I420/YV12 planes, strides, size, timestamp), and calls `InitializeVideoDecoder` / `DecryptAndDecodeFrame` / `ResetDecoder` / `DeinitializeDecoder` on the CDM 11/10 interface, returning `kNeedMoreData` as "no frame yet".

## Frame transfer and cost

Plain socket copy of the I420 blob — no shared-memory ring. A 640×360 I420 frame is 345 KB; at 30 fps that is ~10 MB/s, well within a local socket, but I could **not measure it here**. The destructor log line reports avg/max decode round-trip (which includes the copy); if it approaches the frame interval on the macmini, a `shm_open`/`mmap` ring for pixels is the next step.

## Files and commits (branch `ffmpeg/eme-widevine`)

| Commit | Content |
|---|---|
| `6068569dae` | protocol v3 + `WebKitWidevineHost` video decoder; Chromium `content_decryption_module.h` bundled under `platform/encryptedmedia/widevine/` |
| `2fad11fac4` | `CDMDecryptor` video-decoder interface: `createVideoDecoder/decodeVideo/resetVideoDecoder/destroyVideoDecoder`, `DecodedVideoFrame`, `VideoDecoderConfig` |
| `68cec250f0` | `CDMHostProcess` v3 replies completed inline; `roundTrip()` for synchronous init/reset/deinit |
| `68e97a1b60` | `CDMDecryptorWidevine` implements the interface (`supportsVideoDecoding()` true only here) |
| `7caf3eb2d4` | `FFmpegCDMDecrypt::fillEncryptedBlock` |
| `a19f65ec04` | `FFmpegDemuxer.{cpp,h}` — everything in the browser pump described above (+416/+32 lines) |

Nothing under `Source/WebCore/crypto/**` was touched. No MANUAL items outside the writable area.

## Gate output

**None — the gate needs the macmini and could not be run here.** Verification was by reading: braces 452/452, parens 2458/2458, `printf` formats checked against argument types, FFmpeg profile constants checked against `dist/ffmpeg-106/include/libavcodec/avcodec.h` (`FF_PROFILE_H264_*`: idc = `profile & 0xFF`), CDM EOS semantics against the bundled header (empty `DecryptAndDecodeFrame` until `kNeedMoreData`). Untracked and deliberately not committed: `.agent/`, `Tools/verify_*.py`, `agent.log`.

## What the supervisor must verify

1. **Build** of the six commits (first compile of `FFmpegDemuxer.cpp` changes, the `CDMHostProcess` v3 reader and `WebKitWidevineHost`).
2. Offline: `--suite js --only "108-"` → 108/114/115 PASS; `--suite all` no new FAILs vs main; **YouTube 86-89/102/105/106 and HLS 101/109-113 must stay PASS** (clear video must never regress).
3. Online `eme-widevine-online.html` angel-one: plays past 30 s, frames decoded > 0 after the clear lead, corrupted 0, no `waitingforkey` stall; report fps and CPU on the 2-core macmini, plus the `[FFmpeg MSE EME] CDM video decoder:` log line at teardown (avg/max decode µs decides whether a shm ring is needed).

## Remaining (out of scope for stage 4)

VMP / verified media path, persistent licences (session continuity), hardware decode, and the shared-memory frame ring if the measured copy cost requires it.
