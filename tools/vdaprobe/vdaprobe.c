/* vdaprobe — does VideoDecodeAcceleration (10.6) accept H.264 on this GPU?
 * Self-contained: carries a 1280x720 H.264 High-profile avcC (x264) inside.
 * Usage: vdaprobe [avcC-file]   (optional file overrides the built-in header)
 * Build: gcc -std=gnu99 -arch x86_64 -o vdaprobe vdaprobe.c \
 *          -framework VideoDecodeAcceleration -framework CoreFoundation -framework CoreVideo
 */
#include <stdio.h>
#include <string.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreVideo/CoreVideo.h>
#include <VideoDecodeAcceleration/VDADecoder.h>

static const unsigned char kAvcC[] = {0x01,0x64,0x00,0x1f,0xff,0xe1,0x00,0x1a,0x67,0x64,0x00,0x1f,0xac,0xd9,0x40,0x50,0x05,0xbb,0x01,0x10,0x00,0x00,0x03,0x00,0x10,0x00,0x00,0x03,0x03,0xc0,0xf1,0x83,0x19,0x60,0x01,0x00,0x06,0x68,0xeb,0xe3,0xcb,0x22,0xc0,0xfd,0xf8,0xf8,0x00};

static void cb(void *r, CFDictionaryRef fi, OSStatus st, uint32_t fl, CVImageBufferRef img) {}
static CFNumberRef num(SInt32 v) { return CFNumberCreate(NULL, kCFNumberSInt32Type, &v); }
static const char *name(OSStatus s) {
  return s == 0 ? "OK" : s == kVDADecoderHardwareNotSupportedErr ? "HardwareNotSupported"
       : s == kVDADecoderFormatNotSupportedErr ? "FormatNotSupported"
       : s == kVDADecoderConfigurationError ? "ConfigurationError"
       : s == kVDADecoderDecoderFailedErr ? "DecoderFailed" : "other";
}

int main(int argc, char **argv) {
  unsigned char buf[512]; size_t n;
  if (argc > 1) {
    FILE *f = fopen(argv[1], "rb");
    if (!f) { perror(argv[1]); return 2; }
    n = fread(buf, 1, sizeof buf, f); fclose(f);
    if (n < 7) { fprintf(stderr, "%s: too short for an avcC\n", argv[1]); return 2; }
  } else { n = sizeof kAvcC; memcpy(buf, kAvcC, n); }

  const void *k[] = { kVDADecoderConfiguration_Width, kVDADecoderConfiguration_Height,
                      kVDADecoderConfiguration_SourceFormat, kVDADecoderConfiguration_avcCData };
  const void *v[] = { num(1280), num(720), num('avc1'), CFDataCreate(NULL, buf, n) };
  CFDictionaryRef cfg = CFDictionaryCreate(NULL, k, v, 4, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  const OSType pfs[] = { '2vuy', 'BGRA', '420v', 'yuvs' };
  int ok = 0;
  for (int i = 0; i < 4; i++) {
    CFDictionaryRef ios = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *ok_[] = { kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferIOSurfacePropertiesKey };
    const void *ov[] = { num(pfs[i]), ios };
    CFDictionaryRef out = CFDictionaryCreate(NULL, ok_, ov, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    VDADecoder d = NULL;
    OSStatus s = VDADecoderCreate(cfg, out, (VDADecoderOutputCallback *)cb, NULL, &d);
    printf("out=%c%c%c%c  VDADecoderCreate=%d %s\n", (char)(pfs[i] >> 24), (char)(pfs[i] >> 16),
           (char)(pfs[i] >> 8), (char)pfs[i], (int)s, name(s));
    if (d) { VDADecoderDestroy(d); ok = 1; }
    CFRelease(out); CFRelease(ios);
  }
  printf(ok ? "RESULT: hardware H.264 decode AVAILABLE\n" : "RESULT: hardware H.264 decode NOT available\n");
  return ok ? 0 : 1;
}
