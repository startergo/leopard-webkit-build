# Task: audio — add an audio decode + render path to the FFmpeg MSE backend

## Current state (verified)

The FFmpeg MSE backend plays VIDEO only. Audio is demuxed and parsed but there is NO
audio decoder and NO audio renderer:

* `MediaPlayerPrivateFFmpeg.h`: `m_hasAudio { false }` is never set true;
  `hasAudio()` returns it. `setVolume(float) { m_volume = 0; }` and
  `setMuted(bool) { m_muted = false; }` DISCARD their arguments (and setVolume wrongly
  forces 0). `m_volume{1.0f}`, `m_muted{false}` exist.
* `FFmpegDemuxer.cpp` opens only `AVMEDIA_TYPE_VIDEO` (`m_videoDecoder`,
  `m_videoStreamIndex`); audio packets flow through sample emission but nothing decodes
  or renders them. Comments at ~lines 966-1060 note "no audio renderer exists in this
  port" and that audio is pace-gated oddly because of it.

Supported MSE types include Opus and Vorbis in WebM, and AAC (mp4a.40.2) in MP4, so the
audio decoders you need are FFmpeg's native opus/vorbis/aac.

## Goal

Decode the audio track with FFmpeg and render it through CoreAudio (10.6-appropriate:
a default-output AudioUnit, or AudioQueue), in sync with the existing video present path.
Honor volume/mute. Set `m_hasAudio` correctly. This is what turns the current silent
video into real A/V playback.

## Reference designs (read these; cite what you reuse)

* WebCore's own CoreAudio output already in this tree (read-only reference):
  `Source/WebCore/platform/audio/mac/AudioDestinationMac.cpp`,
  `Source/WebCore/platform/audio/cocoa/AudioDestinationCocoa.{h,cpp}` — how WebKit opens a
  default output AudioUnit / render callback on macOS. Model the renderer on these (but you
  only need raw PCM playout, not the full WebAudio bus).
* GStreamer media backend for the overall A/V-sync structure
  (Source/WebCore/platform/graphics/gstreamer/): how audio+video tracks are both decoded
  and how the clock is driven by audio.
* The existing video path in `MediaPlayerPrivateFFmpeg.cpp` (decode loop, pacing,
  `computeAndCacheEffectiveClock`) — mirror its structure for audio. Note the existing TODO:
  "When audio lands, replace computeAndCacheEffectiveClock's wall-clock base with the audio
  device position — video follows identically."

## Milestones (commit each; remember you cannot build — verify by reading)

1. Audio decoder in the demuxer: alongside the video stream, find the best
   `AVMEDIA_TYPE_AUDIO` stream and `avcodec_open2` an audio decoder (opus/vorbis/aac).
   Expose the opened audio stream index + codec params (sample rate, channels, sample fmt)
   the way `m_videoStreamIndex`/`m_videoDecoder` are exposed. Check every avcodec/avutil
   signature against the dist headers.
2. Audio decode → PCM: decode audio packets to AVFrame, convert to the interleaved PCM
   format CoreAudio wants (use libswresample if present in the dist — check
   `find .. -path '*ffmpeg*/include/libswresample*'`; otherwise handle the planar/packed
   fltp/s16 cases the decoders actually output). A small decoded-PCM ring/queue, same spirit
   as the video decoded queue.
3. CoreAudio renderer: a new class in the ffmpeg dir (e.g. `FFmpegAudioRenderer.{h,mm}`)
   that opens a default output AudioUnit (AUHAL / kAudioUnitSubType_DefaultOutput), installs
   a render callback that pulls from the PCM queue, and start/stop/flush. 10.6-only APIs;
   no AVFoundation. Honor volume (scale samples or AudioUnit parameter) and mute.
   IMPORTANT: if this needs a new file to be added to the build
   (Source/WebCore/platform/FFmpeg.cmake lists the ffmpeg sources — that file is OUTSIDE
   your writable area), DO NOT edit the cmake; add the new source file under the ffmpeg dir
   and record the required cmake addition as a MANUAL item in your report.
4. Wiring: set `m_hasAudio = true` when an audio stream opened; implement `setVolume`/
   `setMuted` to actually store and apply the value (fix the setVolume=0 bug); start/stop the
   renderer with play/pause; feed decoded PCM to it from the decode loop.
5. A/V sync: drive the master clock from the audio device position when audio is present
   (the TODO above), so video's hold-rule present follows the audio clock; fall back to the
   current wall-clock when there is no audio track.

## Scope / ownership

* Writable area: Source/WebCore/platform/graphics/ffmpeg/ ONLY. New files go here.
* Anything outside (FFmpeg.cmake to compile a new .mm, CoreAudio framework linking in
  FFmpeg.cmake, any WebCore header) is a MANUAL item — describe it exactly in your report;
  do not edit it.
* Commit by explicit path. No build, no deploy, no tests — the supervisor does those.

## Report

Files added/changed + functions; the FFmpeg + CoreAudio APIs used with header citations;
the PCM conversion approach (swresample vs manual) and why; how A/V sync is driven; the
EXACT MANUAL items the supervisor must apply (FFmpeg.cmake source + framework additions,
anything outside the ffmpeg dir); and everything needing build/runtime verification.
