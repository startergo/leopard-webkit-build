// Offline audio decode + PCM-conversion probe for the FFmpeg MSE backend.
//
// Verifies the PORTABLE audio path the audio worker builds: demux -> FFmpeg audio
// decode (Opus/Vorbis/AAC) -> libswresample conversion to interleaved s16 PCM, which
// is what a CoreAudio renderer consumes. Compares to an ffmpeg-CLI PCM golden.
// Does NOT test CoreAudio output / device playout / A-V sync (those stay on slmacpro).
//
// Mirrors the worker's milestone 2 (decode -> PCM via swresample). If the worker uses
// manual planar->packed instead of swresample, the output must still match this golden.

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/opt.h>
#include <libswresample/swresample.h>
#include <libavutil/channel_layout.h>
}
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

int main(int argc, char** argv) {
    if (argc < 3) { fprintf(stderr, "usage: %s <clip> <golden.s16le>\n", argv[0]); return 2; }
    AVFormatContext* fmt = nullptr;
    if (avformat_open_input(&fmt, argv[1], nullptr, nullptr) < 0) { fprintf(stderr, "open fail\n"); return 1; }
    avformat_find_stream_info(fmt, nullptr);
    int as = av_find_best_stream(fmt, AVMEDIA_TYPE_AUDIO, -1, -1, nullptr, 0);
    if (as < 0) { fprintf(stderr, "no audio stream\n"); return 1; }
    AVCodecParameters* par = fmt->streams[as]->codecpar;
    const AVCodec* dec = avcodec_find_decoder(par->codec_id);
    if (!dec) { fprintf(stderr, "no audio decoder\n"); return 1; }
    AVCodecContext* ctx = avcodec_alloc_context3(dec);
    avcodec_parameters_to_context(ctx, par);
    if (avcodec_open2(ctx, dec, nullptr) < 0) { fprintf(stderr, "open2 fail\n"); return 1; }

    int outRate = 48000, outCh = 2;
    // swresample: input layout from decoder -> interleaved s16, stereo, 48k.
    SwrContext* swr = swr_alloc();
    av_opt_set_chlayout(swr, "in_chlayout", &ctx->ch_layout, 0);
    AVChannelLayout outLayout = AV_CHANNEL_LAYOUT_STEREO;
    av_opt_set_chlayout(swr, "out_chlayout", &outLayout, 0);
    av_opt_set_int(swr, "in_sample_rate", ctx->sample_rate, 0);
    av_opt_set_int(swr, "out_sample_rate", outRate, 0);
    av_opt_set_sample_fmt(swr, "in_sample_fmt", ctx->sample_fmt, 0);
    av_opt_set_sample_fmt(swr, "out_sample_fmt", AV_SAMPLE_FMT_S16, 0);
    if (swr_init(swr) < 0) { fprintf(stderr, "swr init fail\n"); return 1; }

    std::vector<uint8_t> pcm;
    AVPacket* pkt = av_packet_alloc();
    AVFrame* fr = av_frame_alloc();
    auto drain = [&](AVFrame* f) {
        int outSamples = (int)av_rescale_rnd(swr_get_delay(swr, ctx->sample_rate) + (f ? f->nb_samples : 0),
                                             outRate, ctx->sample_rate, AV_ROUND_UP);
        std::vector<uint8_t> buf((size_t)outSamples * outCh * 2);
        uint8_t* out[1] = { buf.data() };
        const uint8_t** in = f ? (const uint8_t**)f->data : nullptr;
        int got = swr_convert(swr, out, outSamples, in, f ? f->nb_samples : 0);
        if (got > 0) pcm.insert(pcm.end(), buf.begin(), buf.begin() + (size_t)got * outCh * 2);
    };
    while (av_read_frame(fmt, pkt) >= 0) {
        if (pkt->stream_index == as && avcodec_send_packet(ctx, pkt) == 0)
            while (avcodec_receive_frame(ctx, fr) == 0) drain(fr);
        av_packet_unref(pkt);
    }
    avcodec_send_packet(ctx, nullptr);
    while (avcodec_receive_frame(ctx, fr) == 0) drain(fr);
    drain(nullptr); // flush swr

    FILE* g = fopen(argv[2], "rb");
    if (!g) { fprintf(stderr, "cannot open golden\n"); return 1; }
    fseek(g, 0, SEEK_END); long gsz = ftell(g); fseek(g, 0, SEEK_SET);
    std::vector<uint8_t> golden(gsz); size_t rd = fread(golden.data(), 1, gsz, g); fclose(g); (void)rd;

    printf("decoded PCM %zu bytes (%zu samples/ch); golden %ld bytes (%ld samples/ch)\n",
           pcm.size(), pcm.size()/(outCh*2), gsz, gsz/(outCh*2));
    // Opus has encoder delay/padding so lengths can differ a little; compare the overlap.
    size_t n = pcm.size() < (size_t)gsz ? pcm.size() : (size_t)gsz;
    if (n == 0) { printf("FAIL: no PCM decoded\n"); return 1; }
    double lenRatio = (double)(pcm.size() < (size_t)gsz ? pcm.size() : gsz) /
                      (double)(pcm.size() > (size_t)gsz ? pcm.size() : gsz);
    // compare as s16 samples
    double sum = 0; int mx = 0; size_t ns = n/2;
    const int16_t* a = (const int16_t*)pcm.data();
    const int16_t* b = (const int16_t*)golden.data();
    for (size_t i = 0; i < ns; i++) { int d = abs((int)a[i] - (int)b[i]); sum += d; if (d>mx) mx=d; }
    double mean = sum/ns;
    printf("overlap %zu samples, lenRatio=%.4f, mean abs diff=%.2f, max abs diff=%d\n", ns, lenRatio, mean, mx);
    // s16 tolerance: small rounding from fltp->s16 + resampler; require good length match + low diff.
    if (lenRatio >= 0.98 && mean <= 64.0 && mx <= 1024) { printf("PASS\n"); return 0; }
    printf("FAIL: audio PCM mismatch (want lenRatio>=0.98, mean<=64, max<=1024)\n");
    return 1;
}
