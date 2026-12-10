# Task: ffmpegmalloc — fix FFmpegMalloc.c signature divergences from libavutil/mem.h

## Problem (from an independent code review)

`Source/WebCore/platform/graphics/ffmpeg/FFmpegMalloc.c` provides ~24 replacements for
libavutil/mem.c allocation functions, but it includes NO FFmpeg header, so none of its
prototypes are checked against the real ones in `libavutil/mem.h`. Five diverge from the
header; each is a real bug (wrong return type read by callers, or wrong signature), i.e.
latent memory corruption on FFmpeg allocation paths that the working decode path
exercises. This is the review's single hardest finding.

The five divergences the review identified (verify each against the actual header before
changing it — the header is the source of truth, not this list):

1. `av_reallocp` — defined returning `void`; `libavutil/mem.h` declares it `int`
   (0 / AVERROR). The return IS read (e.g. libavformat/aviobuf.c, mov.c). Must return int.
2. `av_dynarray_add_nofree` — defined `void*`; header declares `int`. Return read in
   libavformat/utils.c. Must match header.
3. `av_dynarray_add` — defined `int`; header declares `void`. Must match header.
4. `av_dynarray2_add` — signature mismatch vs header `void *av_dynarray2_add(void **tab_ptr,
   int *nb_ptr, size_t elem_size, const uint8_t *elem_data)`. Make it match exactly.
5. `av_size_mult` — duplicates mem.h's `static inline` definition. Remove the duplicate
   (the header's inline wins); or if it must stay, ensure it cannot conflict with the
   header's inline when the header is included.

## What to do

1. Read `FFmpegMalloc.c` in full. Find the dist FFmpeg headers (read-only):
   `find .. -path '*ffmpeg*/include/libavutil/mem.h'` and read the real declarations of
   every function FFmpegMalloc.c defines — not just the five above. The task is: make
   every replaced function's signature/return EXACTLY match `libavutil/mem.h`.
2. The cleanest fix is to `#include <libavutil/mem.h>` at the top of FFmpegMalloc.c so the
   compiler checks the definitions against the declarations (declare-before-define). If an
   include there is problematic (C vs the build's flags — check how the other ffmpeg .c/.cpp
   files include libav headers; FFmpegMalloc.c is C), at minimum correct the five signatures
   and any other mismatch you find, and add a comment citing mem.h line numbers.
3. For each function you change, confirm the callers in FFmpeg that read the return value
   still behave (grep the dist libav sources if present; otherwise reason from the header
   contract). A function going void→int or int→void must be consistent with the header so
   both the compiler and callers agree.
4. Commit by explicit path:
   `git add Source/WebCore/platform/graphics/ffmpeg/FFmpegMalloc.c && git commit -m "ffmpegmalloc: ..."`

## Verify by reading (you cannot build)

- Each changed prototype matches `libavutil/mem.h` character-for-character (modulo names).
- If you added `#include <libavutil/mem.h>`, confirm the include path is one the build
  already uses for this dir (cite the sibling file that includes libav headers the same way).
- Note in your report: FFmpegMalloc.c is C (not C++); make sure nothing you add needs C++.

## Report

List every function you changed with its old vs new signature and the mem.h line it now
matches; whether you added the header include and the justification; any function you left
alone and why; and anything the supervisor must watch at build time (e.g. a
redefinition-vs-inline risk for av_size_mult).
