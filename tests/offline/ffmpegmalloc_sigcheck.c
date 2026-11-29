/* Offline signature check for FFmpegMalloc.c.
 *
 * Includes the real libavutil/mem.h (declarations) and then the project's
 * FFmpegMalloc.c (definitions). If any replaced function's signature or return
 * type diverges from the header, the C compiler errors out (conflicting types /
 * redefinition). A clean compile proves the replacements match the FFmpeg ABI.
 *
 * This is the "declare before define" check the review's compat-stubs rule wants.
 * It does NOT run anything (no 10.6 runtime needed) — it is a COMPILE test.
 *
 * run-offline.sh passes -DFFMPEGMALLOC_SRC=<path> and the include dir.
 */
#include <libavutil/mem.h>
#include <libavutil/error.h>
#include <libavutil/avutil.h>

/* Pull in the definitions. The path is injected by the build so this test can
 * point at either the mainline tree or a worker's worktree copy. */
#ifndef FFMPEGMALLOC_SRC
#error "define FFMPEGMALLOC_SRC to the path of FFmpegMalloc.c"
#endif
#include FFMPEGMALLOC_SRC

int main(void) { return 0; }
