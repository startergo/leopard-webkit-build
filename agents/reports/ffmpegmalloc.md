The remaining textual differences are cosmetic only: `av_alloc_size(…)` is a macro placed *before* the return type in the header for three functions (my sed didn't strip the prefix) and `av_freep`'s parameter is named `ptr` in the header vs `arg` locally — types are identical, and clang already proved type compatibility for every header-declared function. Work is complete and committed.

# Report — ffmpegmalloc: FFmpegMalloc.c parity with libavutil/mem.h

## Branch / commits
`ffmpeg/ffmpegmalloc`, two commits on top of `b5a062293d`, one file only (`Source/WebCore/platform/graphics/ffmpeg/FFmpegMalloc.c`, inside my writable area), staged by explicit path, nothing pushed:

1. **`c3cb10bd8e` — make every mem.c override match libavutil/mem.h exactly** (header-mandated)
2. **`881a8be969` — align av_realloc/av_fast_realloc/av_memcpy_backptr behaviour with mem.c** (behavioural, not forced by the header)

## Reference used
`../../../dist/ffmpeg-4-x86_64/include/libavutil/mem.h` (libavutil 56.70.100 = FFmpeg 4.4.1). It is byte-identical (md5 `0127692…`) to `dist/ffmpeg-106`, `dist/macports-mirror`, and `downloads/ffmpeg-4.4.1/libavutil/mem.h`, so line numbers are unambiguous. I also used the 4.4.1 **source tree** (`downloads/ffmpeg-4.4.1/libavutil/mem.c`, `mem_internal.h`, `dynarray.h`) and the real callers under `libavformat/` to confirm return-value contracts. `AVERROR(e)` is `-(e)` (`error.h:39`), so `AVERROR(ENOMEM)` = −12; all FFmpeg callers test `< 0`.

## Why this matters (how the build links)
From the existing `build-610` rules: WebCore links FFmpeg as **static archives** and this TU is compiled as C (`C_COMPILER__WebCore_unscanned_Release`). The file defines every symbol `mem.c` exports, so `mem.o` is never pulled from `libavutil.a` and all `av_*` references inside `libavcodec.a`/`libavformat.a` bind here. Those objects were compiled against the header and read `int` returns from `%eax`, so a `void` definition is silent corruption, not a link error — exactly the review's finding.

## Functions changed (old → new; mem.h line)
| Function | Before | After | mem.h | Body semantics now |
|---|---|---|---|---|
| `av_reallocp` | `void (void*, size_t)` | `int (void *ptr, size_t size)` | L291–292 | 0 / `AVERROR(ENOMEM)`; frees `*ptr` on failure (mem.c:161). Read by `aviobuf.c:1312` (avio buffer — in the MSE path), `mov.c:1683` |
| `av_reallocp_array` | `int`, returned `1` on failure | `int`, returns `AVERROR(ENOMEM)` | L348 | mirrors mem.c:206–217 via `av_realloc_f` |
| `av_dynarray_add_nofree` | `void *` | `int` | L627–628 | 0 / `AVERROR(ENOMEM)`, buffer untouched. Read by `utils.c:4622`, `id3v2.c:1200` |
| `av_dynarray_add` | `int` | `void` | L615 | frees array, `*tab_ptr=NULL`, `*nb_ptr=0` on failure (mem.c:310) — callers check `*tab_ptr` |
| `av_dynarray2_add` | `void (void*, int*, size_t, uint8_t*)` | `void *(void **tab_ptr, int *nb_ptr, size_t elem_size, const uint8_t *elem_data)` | L653–654 | returns new slot; NULL + freed array on failure (mem.c:324). Callers pass `(void **)&x` (`ip.c:114`) |
| `av_fast_malloc` / `av_fast_mallocz` | `void *` with `return *ptrptr;` | `void` | L413 / L433 | shared `fast_malloc()` per `ff_fast_malloc` (mem_internal.h:139); `*size=0` on failure |
| `av_fast_realloc` | `*size` untouched on failure | signature unchanged (L382) | L372–374 | `*size=0` on failure, clamp to `UINT_MAX` (5.x code) |
| `av_size_mult` | external definition | **removed** | L675 `static inline` | header's inline used (`< 0` on overflow) |
| `av_realloc` | — (commit 2) | signature unchanged (L270) | L270 | `size + !size` (mem.c:142); `realloc()` fallback instead of leak |
| `max_alloc_size` | `SIZE_MAX` (commit 2) | `INT_MAX` | L186 | mem.c:71 |
| `av_memcpy_backptr` | — (commit 2) | signature unchanged (L513) | L513 | `if (!back) return;` (mem.c:431) — loop never advanced otherwise |

`FF_DYNARRAY_ADD` is in `libavutil/dynarray.h`, which is **not installed**, so its policy (grow only at power-of-two counts, INT_MAX cap) is reimplemented as `static int dynarray_grow(void *tab_ptr, int nb, size_t elem_size)`.

## Header include
Added `#include <libavutil/mem.h>` (angle brackets). Justification: the build's rule for this exact TU has `-Isources_610/../dist/ffmpeg-4-x86_64/include`, and siblings include the same way (`FFmpegDemuxer.cpp:27`, `SourceBufferPrivateFFmpeg.cpp:35`). The chain (`attributes.h`, `error.h`, `avutil.h`→`common.h`, `version.h`, `log.h`, `pixfmt.h`) is C, has no `__cplusplus` guards, doesn't react to the build's `-DHAVE_CONFIG_H` (only `HAVE_AV_CONFIG_H`), and is already compiled by sibling TUs. `FFMAX`/`FFMIN` guards kept (header's `common.h` defines them).

## Verification I could do (no build)
- **Host `clang -fsyntax-only`** against the real header with the TU's warning set, the compat force-includes and default dialect: clean. On the **old** file with the include added it produces exactly 7 hard errors (the five reviewed items + the two `av_fast_*`), proving the include enforces parity.
- Symbol-set check: the file still defines all 23 `mem.c` symbols (+ orphan `av_calloc_array`), so `mem.o` still never gets pulled.
- `nm` over the four `.a` files: zero references to `av_size_mult` → removal is safe.

## Left alone / notes
- `av_calloc_array`: absent from 4.4.1 mem.h/mem.c, unreferenced in WebKit; kept (harmless superset). Delete if you prefer an exact mirror.
- `av_free`/`av_freep`/`av_strdup`/`av_strndup`/`av_memdup`/`av_malloc`/`av_mallocz`/`av_calloc`/`av_max_alloc`: already matched; bodies unchanged.

## Supervisor watch-list at build/runtime
- **Build**: no `-Werror` on this TU, so any `-Wundef` noise from the FFmpeg header chain cannot fail the build; attributes (`__malloc__`, `alloc_size`) now attach to the definitions, same as upstream `mem.c`.
- **Runtime behaviour changes**: `aviobuf.c` avio-buffer growth (`av_reallocp`) now gets a real error code instead of a garbage `%eax`; `av_dynarray_add` failure now frees; `av_fast_*` set `*size=0` on failure; allocations > 2 GB now fail as in upstream (none expected); `av_realloc(p, 0)` yields a 1-byte block (deterministic, sidesteps 10.6 `realloc(p,0)` semantics).
- **Not verified**: actual 10.6 build/link (syntax check used host clang 21 + host SDK for system headers, but the exact dist `mem.h`), and runtime zone behaviour. No MANUAL items outside my writable area are needed.
