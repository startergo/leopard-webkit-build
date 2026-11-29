// Offline decode+convert probe for the leopard-webkit-build FFmpeg media path.
//
// Verifies the PORTABLE decode -> libyuv YUV->BGRA conversion logic (the layer where
// the review's bugs live: FFmpegMalloc signatures, pixel conversion, frame handling)
// WITHOUT needing x86_64 / 10.6 / Safari / CoreAnimation. It links the HOST's native
// FFmpeg (Homebrew) for decode and compiles the IN-TREE libyuv (the exact conversion
// units the real FFmpegDirectPresentPipeline::convertFrameToSurface uses), then
// compares its BGRA output to a golden produced by the ffmpeg CLI.
//
// This does NOT test CALayer compositing, CVDisplayLink pacing, CoreAudio, or the
// 10.6-x86_64 runtime — those remain slmacpro's job. It catches decode/convert
// regressions fast and deterministically on the build Mac.
//
// Build + run: see run-offline.sh.

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/imgutils.h>
}
#include "libyuv/convert_argb.h"   // I420ToARGB (libyuv 'ARGB' == BGRA byte order on LE)

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <string>

static int decode_and_convert(const char* path, std::vector<uint8_t>& out,
                              int& outW, int& outH, int& frames) {
    AVFormatContext* fmt = nullptr;
    if (avformat_open_input(&fmt, path, nullptr, nullptr) < 0) { fprintf(stderr, "open fail %s\n", path); return 1; }
    if (avformat_find_stream_info(fmt, nullptr) < 0) { fprintf(stderr, "stream info fail\n"); return 1; }
    int vs = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
    if (vs < 0) { fprintf(stderr, "no video stream\n"); return 1; }
    AVCodecParameters* par = fmt->streams[vs]->codecpar;
    const AVCodec* dec = avcodec_find_decoder(par->codec_id);
    if (!dec) { fprintf(stderr, "no decoder\n"); return 1; }
    AVCodecContext* ctx = avcodec_alloc_context3(dec);
    avcodec_parameters_to_context(ctx, par);
    if (avcodec_open2(ctx, dec, nullptr) < 0) { fprintf(stderr, "open2 fail\n"); return 1; }

    AVPacket* pkt = av_packet_alloc();
    AVFrame* fr = av_frame_alloc();
    outW = par->width; outH = par->height; frames = 0;
    const size_t frameBytes = (size_t)outW * outH * 4;

    auto convert_one = [&](AVFrame* f) {
        // Mirror convertFrameToSurface: I420 -> BGRA via libyuv. (yuv420p == I420.)
        std::vector<uint8_t> bgra(frameBytes);
        // libyuv I420ToARGB writes B,G,R,A on little-endian -> matches ffmpeg 'bgra'.
        libyuv::I420ToARGB(f->data[0], f->linesize[0],
                           f->data[1], f->linesize[1],
                           f->data[2], f->linesize[2],
                           bgra.data(), outW * 4, outW, outH);
        out.insert(out.end(), bgra.begin(), bgra.end());
        frames++;
    };

    while (av_read_frame(fmt, pkt) >= 0) {
        if (pkt->stream_index == vs) {
            if (avcodec_send_packet(ctx, pkt) == 0) {
                while (avcodec_receive_frame(ctx, fr) == 0) {
                    if (fr->format == AV_PIX_FMT_YUV420P) convert_one(fr);
                    else fprintf(stderr, "WARN: unexpected pix fmt %d (frame %d)\n", fr->format, frames);
                }
            }
        }
        av_packet_unref(pkt);
    }
    // flush
    avcodec_send_packet(ctx, nullptr);
    while (avcodec_receive_frame(ctx, fr) == 0)
        if (fr->format == AV_PIX_FMT_YUV420P) convert_one(fr);

    av_frame_free(&fr); av_packet_free(&pkt);
    avcodec_free_context(&ctx); avformat_close_input(&fmt);
    return 0;
}

int main(int argc, char** argv) {
    if (argc < 3) { fprintf(stderr, "usage: %s <clip> <golden.bgra>\n", argv[0]); return 2; }
    std::vector<uint8_t> got; int w=0,h=0,n=0;
    if (decode_and_convert(argv[1], got, w, h, n)) return 1;

    FILE* g = fopen(argv[2], "rb");
    if (!g) { fprintf(stderr, "cannot open golden %s\n", argv[2]); return 1; }
    fseek(g, 0, SEEK_END); long gsz = ftell(g); fseek(g, 0, SEEK_SET);
    std::vector<uint8_t> golden(gsz); size_t rd = fread(golden.data(), 1, gsz, g); fclose(g);
    (void)rd;

    printf("decoded %d frames %dx%d, %zu bytes; golden %ld bytes\n", n, w, h, got.size(), gsz);
    if ((long)got.size() != gsz) {
        printf("FAIL: size mismatch (decoded %zu vs golden %ld)\n", got.size(), gsz);
        return 1;
    }
    // Per-frame max/mean abs diff. Decoders can differ by tiny rounding; allow a small
    // tolerance (mean <= 2.0, max <= 16) rather than requiring byte-exact.
    double worstMean = 0; int worstMax = 0;
    const size_t fb = (size_t)w*h*4;
    for (int f = 0; f < n; f++) {
        double sum = 0; int mx = 0;
        for (size_t i = f*fb; i < (f+1)*fb; i++) {
            int d = abs((int)got[i] - (int)golden[i]);
            sum += d; if (d > mx) mx = d;
        }
        double mean = sum / fb;
        if (mean > worstMean) worstMean = mean;
        if (mx > worstMax) worstMax = mx;
    }
    printf("worst per-frame mean abs diff = %.3f, worst max abs diff = %d\n", worstMean, worstMax);
    if (worstMean <= 2.0 && worstMax <= 16) { printf("PASS\n"); return 0; }
    printf("FAIL: diff exceeds tolerance (mean<=2.0, max<=16)\n");
    return 1;
}
