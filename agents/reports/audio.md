# Final report — `audio` task (branch `ffmpeg/audio`, 4 commits, `d8ba32bc00..7abb7ac13a`)

All work is committed on `ffmpeg/audio` (no push/merge). Files touched are all under `Source/WebCore/platform/graphics/ffmpeg/`. Offline self-check: `../../../tests/offline/run-offline.sh .` → **[2] video golden PASS, [3] audio decode + swresample PCM PASS** (bit-exact vs golden). [1] ffmpegmalloc sigcheck FAILs in my worktree too, but that is the untouched stock `FFmpegMalloc.c` (the `ffmpegmalloc` task owns it) — not caused by this branch.

## What changed and why

**Architecture (mirrors the GStreamer model: audio sink provides the master clock, video follows):**

```
demuxer worker (per SourceBuffer)            player "ffmpeg-decode" thread = AUDIO PUMP (20 ms / 100 ms)
┌──────────────────────────────────┐        ┌──────────────────────────────────────────────────────────┐
│ av_read_frame → audio packet     │        │ pumpAudio(): for each registered FFmpegDemuxer           │
│ → av_packet_clone into FIFO      │ ─────► │   FFmpegDemuxer::pumpAudio(): pop head → gate(pts)        │
│   (4 MB cap, parse/pace loop     │        │     Decode → avcodec_send_packet/receive_frame           │
│    keeps running as before)      │        │   → AudioFrameCallback(frame, pts)  [outside decoder lock]│
└──────────────────────────────────┘        │   → MediaPlayerPrivateFFmpeg::enqueueAudioFrame           │
                                            │     swresample fltp/s16p/s16 → packed FLT stereo @dev rate│
                                            │     → FFmpegAudioRenderer::enqueue(pcm, frames, pts)      │
                                            └──────────────────────────────────────────────────────────┘
                                                            │ ring (1.5 s)  ← render callback (CoreAudio I/O thread)
                                                            ▼                                            │
                                              FFmpegAudioRenderer (AUHAL, default output)  ── playbackPosition()
                                                            ▼                                            │ (display thread, under m_presentLock)
                                   computeAndCacheEffectiveClock(): audioPos = MASTER CLOCK when valid ──┘ → video hold-rule present follows
```

### 1. `FFmpegDemuxer.{h,cpp}` — audio decoder + coded FIFO + pump API
- `openAudioDecoder()` (called from `open()` after the video decoder): `av_find_best_stream(m_fmt, AVMEDIA_TYPE_AUDIO, -1, -1, &codec, 0)` → `avcodec_alloc_context3` → `avcodec_parameters_to_context` → `avcodec_open2` (opus/vorbis/aac native; no `find_stream_info`, same contract as video — matroskadec/mov fill `extradata`).
- `readFrameLoop`: after the video decode block, audio packets (`stream_index == m_audioStreamIndex`, PTS already re-based) are `av_packet_clone`d into `Deque<QueuedAudioPacket> m_audioPackets` (bytes + side data, e.g. AAC skip-samples) — **the worker never decodes audio**, so parse/pacing/D3-frontier cannot be stalled by audio back-pressure. Backward PTS jump > 0.5 s flushes stale future audio; 4 MB cap drops newest.
- `pumpAudio()` (player's pump thread only): per head packet calls `AudioPumpGate(pts)` → `Decode/Wait/Drop`; decodes under `m_audioDecoderLock`, hands each `AVFrame` (via `av_frame_ref` copy) to `AudioFrameCallback(frame, pts)` **outside** the lock. Frame PTS = packet PTS + (input samples already emitted for that packet)/rate — independent of `frame->pts` (decoder-internal tb for audio in 4.x), correct for multi-frame/pre-skip-trimmed packets. Budget 64 packets/pass.
- `flushAudioPackets()` (seek): `avcodec_flush_buffers` + FIFO clear. `reopenAtBoundary()`/dtor free the decoder + FIFO. Lock order documented: `m_audioDecoderLock → m_audioQueueLock`, pump never nests them. Added `streamIsAudio()`, `hasAudioDecoder()`, `queuedAudioBytes()`.

### 2. `FFmpegAudioRenderer.{h,mm}` — NEW (CoreAudio default-output AudioUnit + master clock)
- Modelled on `platform/audio/mac/AudioDestinationMac.cpp` / `AudioDestinationCocoa.cpp`: `AudioComponentFindNext(kAudioUnitType_Output/kAudioUnitSubType_DefaultOutput)` → `AudioComponentInstanceNew` → `kAudioUnitProperty_SetRenderCallback` (Global, elem 0) → `kAudioUnitProperty_StreamFormat` (Input scope): interleaved stereo Float32 at the **default output device's nominal rate** (`AudioObjectGetPropertyData`: `kAudioHardwarePropertyDefaultOutputDevice`, `kAudioDevicePropertyNominalSampleRate`) → `AudioUnitInitialize`; `AudioOutputUnitStart/Stop` on play/pause.
- Render callback: lock-protected power-of-two ring, marker map ring-frame→media PTS, zero-fill underruns, gain ramp (`setGain`, muted ? 0 : volume). No allocation/blocking on the I/O thread.
- Master clock: records "device hears sample X at now+latency" (`kAudioUnitProperty_Latency` + `kAudioDevicePropertyBufferFrameSize`); `playbackPosition()` extrapolates at 1×, **freezes at the end of contiguous audio on underrun** (`isUnderrun()`); `shiftClock()` absorbs ≤50 ms handover lag; `flush()` (seek) invalidates. 10.6 SDK API only (verified against `sdk/MacOSX10.6.real.sdk` AudioHardware.h / AUComponent.h / AudioUnitProperties.h — note 10.6 has `kAudioDevicePropertyScopeOutput`, not `kAudioObjectPropertyScopeOutput`).

### 3. `MediaPlayerPrivateFFmpeg.{h,cpp}` — pump, PCM conversion, clock, volume/mute
- `decodeThreadLoop` = pump: `pumpAudio()` under new `m_audioPumpLock` (also taken by `unregisterPacingDemuxer`, so a SourceBuffer cannot destroy its demuxer mid-pass).
- `audioPumpGate(pts)`: Drop if `pts + 1.0 < clock`; Wait if no renderer yet is false and `queued ≥ 1.35 s` or `pts > clock + 1.0`; else Decode. Clock = `currentMediaTime()`.
- `enqueueAudioFrame()`: `swr_alloc_set_opts(AV_CH_LAYOUT_STEREO, AV_SAMPLE_FMT_FLT, devRate, inLayout, inFmt, inRate)` + `swr_init` (re-created on input change), `swr_get_delay` PTS correction, `swr_convert` → renderer `enqueue()`. `ensureAudioRenderer()` opens lazily on the pump thread (under `m_presentLock`), applies stored gain, starts if playing; CoreAudio failure → `m_audioRendererUnavailable` (no per-frame retry).
- `computeAndCacheEffectiveClock()`: audio device position is the master when valid (replaces the TODO wall-clock base); no present-clamp; `shiftClock` for ≤50 ms handover lag, hold otherwise; keeps wall anchor tracking for fallback; at EOS (`setEndOfStreamMarked` from `MediaSourcePrivateFFmpeg::markEndOfStream`) + drained → wall path so `ended` can fire.
- `setVolume/setMuted` now store and push `gain = muted ? 0 : volume` (fixes the `setVolume → 0` bug); `setHasAudio()`; `play()/pause()` start/stop the unit; `seek()` flushes renderer and every demuxer's audio FIFO/decoder (outside `m_pacingDemuxersLock`, under `m_audioPumpLock`); `m_paused` → `std::atomic<bool>`; dtor destroys renderer + swr after joining the pump.

### 4. `SourceBufferPrivateFFmpeg.cpp` / `MediaSourcePrivateFFmpeg.cpp`
- SB ctor wires `setAudioPumpGate` / `setAudioFrameCallback` → player (before `registerPacingDemuxer`); `setHasAudio(true)` from init segments (`info.hasAudio`, WebM + fMP4) and from `demuxer->hasAudioDecoder()` on WebM appends. `markEndOfStream/unmarkEndOfStream` → `setEndOfStreamMarked`.

## API citations (dist headers, 4.4.x — `ffmpeg-4-x86_64` and `ffmpeg-106` headers are byte-identical for all of these)
`avcodec.h`: `avcodec_alloc_context3(const AVCodec*)`, `avcodec_parameters_to_context`, `avcodec_open2(ctx, const AVCodec*, AVDictionary**)`, `avcodec_send_packet`, `avcodec_receive_frame`, `avcodec_flush_buffers`, `avcodec_free_context`; `codec.h`: `AVCodec *avcodec_find_decoder(enum AVCodecID)`; `packet.h`: `av_packet_clone(const AVPacket*)`, `av_packet_free(AVPacket**)`; `avformat.h`: `int av_find_best_stream(AVFormatContext*, AVMediaType, int wanted, int related, AVCodec **decoder_ret, int flags)`; `swresample.h`: `swr_alloc_set_opts(s, int64_t out_ch_layout, AVSampleFormat out_fmt, int out_rate, int64_t in_ch_layout, AVSampleFormat in_fmt, int in_rate, log_offset, log_ctx)`, `swr_init`, `swr_convert(s, uint8_t **out, int out_count, const uint8_t **in, int in_count)`, `swr_get_delay(s, int64_t base)`, `swr_free`; `frame.h`: `av_frame_alloc/free/ref/unref`, `nb_samples/sample_rate/channels/channel_layout/extended_data/format`; `channel_layout.h`: `AV_CH_LAYOUT_STEREO`, `av_get_default_channel_layout`, `av_get_channel_layout_nb_channels`; `samplefmt.h`: `av_get_sample_fmt_name`; `error.h`: `av_strerror`, `AV_ERROR_MAX_STRING_SIZE`. CoreAudio (10.6 SDK): `AudioComponentFindNext`, `AudioComponentInstanceNew`, `AudioUnitSetProperty`, `AudioUnitInitialize/Uninitialize`, `AudioComponentInstanceDispose`, `AudioOutputUnitStart/Stop`, `AURenderCallbackStruct`, `kAudioUnitProperty_SetRenderCallback/StreamFormat/Latency`, `kAudioOutputUnitProperty_CurrentDevice`, `AudioObjectGetPropertyData`, `kAudioHardwarePropertyDefaultOutputDevice`, `kAudioDevicePropertyNominalSampleRate/BufferFrameSize`.

## MANUAL items (outside my writable area)
1. **`Source/WebCore/platform/FFmpeg.cmake`** — add one line inside `list(APPEND WebCore_SOURCES ...)` (lines 21–30), e.g. after `platform/graphics/ffmpeg/FFmpegPresentBridge.mm`:
   `platform/graphics/ffmpeg/FFmpegAudioRenderer.mm`
   Without it the build fails to link (`FFmpegAudioRenderer::*` undefined from `MediaPlayerPrivateFFmpeg.cpp`).
2. **Frameworks**: no change needed — `Source/WebCore/PlatformMac.cmake` already `find_library`s and appends `AudioToolbox`, `AudioUnit`, `CoreAudio` to `WebCore_UNIVERSAL_AND_IPHONEOS_LIBRARIES`/link list unconditionally (lines 4–5, 9, 62–64). `libswresample.a` is already in `FFmpeg.cmake` (line 38).
3. **No WebCore header edits outside the ffmpeg dir** are required.
4. **Heads-up (optional)**: the `ffmpeg-106` dist referenced by `FFmpeg.cmake` (`${FFMPEG_106_DIST}`) contains `ff_opus_decoder` and `ff_aac_decoder` but **no `ff_vorbis_decoder`** (nm-verified; `ffmpeg-4-x86_64` has it). Vorbis audio would log "no decodable audio stream" and play silent (wall-clock master) — graceful, but if Vorbis matters, rebuild that FFmpeg with the vorbis decoder enabled.

## Milestones
- **1 decoder in demuxer: DONE.** **2 decode→PCM + queue: DONE** (swresample chosen: handles fltp/s16p/s16, mono→stereo, rate mismatch to the device; offline probe PASS). **3 CoreAudio renderer: DONE** (needs MANUAL cmake line). **4 wiring (hasAudio/volume/mute/play/pause/feed): DONE.** **5 A/V sync driven by audio device position: DONE**, wall-clock fallback retained for no-audio/paused/EOS.

## Needs supervisor build/runtime verification (I could not build or hear it)
- Compile of all 8 files (new `.mm` added to the build; `#import <AudioUnit/AudioUnit.h>`/`<CoreAudio/CoreAudio.h>` in the renderer header; `const_cast<const uint8_t**>` for `swr_convert`'s `in`; `Deque<QueuedAudioPacket>::takeFirst()`).
- Runtime on the 10.6 box: sound present and in sync; look for `[FFmpeg MSE AUDIO]` logs: `open: decoder=opus …`, `renderer: opened default output unit rate=… latency=… ms`, `started`, periodic `frames=… rejected=… queued=… ms underruns=… clock=…`. Watch **underruns** (should stay ~0 after start; a rising count = pump/latency tuning: `kAudioLeadSec`, 20 ms cadence), `renderer: … err=` lines (device/format), and A/V lip sync (latency model `unit latency + device buffer`).
- Behaviours to spot-check: pause/resume (unit stop/start, clock handover), seek (renderer + FIFO flush, re-anchor), ABR SourceBuffer cycling (underrun → silence-bridge or freeze), end-of-stream `ended`, mute/volume ramps, YouTube stall recovery (audio freeze → appends).
