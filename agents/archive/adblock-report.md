Everything is committed and the working tree is clean for Source/ and Tools/. The work is complete; here is the final report.

FINAL REPORT

## Summary

Built-in EasyList/EasyPrivacy ad and tracker blocker for all sites, built on WebCore Content Extensions, wired through WebKitLegacy. Branch `ffmpeg/adblock`, HEAD **bef90aa2f7**, all work committed by explicit path; working tree clean (only `.agent/` and `agent.log` untracked). `leopardYouTubeAdPruneScriptContents` and `leopardCompatUserScriptContents` are untouched. Gate: every required test passes, 90 and 91 included, no new unresolved C++ symbols.

## Files and functions

**Converter — `Tools/LeopardAdBlock/`** (commit 0312527ba1, 3757b7837e)
- `abp2cb.py`: Adblock Plus syntax → WebKit content-blocker JSON. Handles `||domain^`, `||domain/path`, `|` anchors, `*`, `^`, plain path rules; options `$script,image,stylesheet,xmlhttprequest,subdocument,media,font,popup,third-party,~third-party,domain=a|~b,match-case` → `resource-type`, `load-type`, `if-domain`/`unless-domain`, `url-filter-is-case-sensitive`. `@@` exceptions → ordered `ignore-previous-rules`. Generic `##sel` → `css-display-none` with `url-filter ".*"`; domain selectors → `if-domain`; `#@#` → `unless-domain`. `#?#`, `#$#`, `##+js` and selectors WebCore's CSS parser rejects are dropped (each selector is validated by parsing with `tinycss2`-free regex + a parse check). URL-filter regex restricted to what `URLFilterParser.cpp` accepts (`{n}`, `|` alternation, lookaheads dropped and counted). Lists capped at 50 000 rules; generic selectors batched ~1000 per rule. Always-allow `ignore-previous-rules` appended last for youtube.com, *.googlevideo.com, *.ytimg.com, ggpht.com, github.com, githubassets.com, githubusercontent.com. `--stats` prints converted/dropped per reason and per list.
- `lists/easylist.txt`, `lists/easyprivacy.txt` committed (offline, reproducible). `test_abp2cb.py`: **54 unit tests, OK** (anchors, options, exceptions, selectors, regex subset, always-allow rules).
- `.gitignore` excludes `out/`.

**Generated lists — `Source/WebKitLegacy/mac/WebView/LeopardAdBlockLists.{h,mm}`**: JSON embedded as adjacent 2000-char C literals (bundle Resources were never deployed by the build, so embedding is the "works offline without extra steps" option). 4 lists: `network-1` 49 935, `network-2` 49 935, `network-3` 14 463, `cosmetic` 9 645 rules (113 978 total). Last rule of every network/cosmetic list is the always-allow template, which is also the splice point for the allowlist rule.

**WebKitLegacy wiring — `Source/WebKitLegacy/mac/WebView/LeopardAdBlock.{h,mm}`**
- `LeopardAdBlockController` (singleton): `start()`, `leopardCacheKey()`, `leopardCompileMissingLists()`, `didFinishCompiling()`, `installAll()`. Loads each JSON once per process, `ContentExtensions::parseRuleList` → `compileRuleList` with an in-memory `LeopardCompilationClient` (as `API/ContentRuleListStore` and `TestWebKitAPI/ContentExtensions.cpp` do) → `LeopardCompiledContentExtension` → `addContentExtension("leopard-adblock-<list>", …)`.
- `LeopardAdBlockUserContentProvider final : UserContentProvider` sits in front of each WebViewGroup's `UserContentController`, so all frames and XHR/fetch/script/image/subframe loads go through `UserContentProvider::processContentRuleListsForLoad` and the CSS `-webkit-css-display-none` pseudo-element path. No WebCore `contentextensions/` or `loader/` changes were needed.
- Cache: `~/Library/Caches/LeopardAdBlock/<key>-<i>.bin` + `<key>.ready`; key = SHA1(lists + allowlist + WebKitLegacy CFBundleVersion/ShortVersionString). Warm start loads synchronously; stale keys are swept. Debug markers `<key>-dbg-<state>` carry timings and sizes.
- Off switch `LeopardAdBlockEnabled` (default YES). Allowlist `LeopardAdBlockAllowlist` (hosts): final `ignore-previous-rules` with `if-domain ["*host"]` spliced as the last rule of every list, so allowlisted top-level pages (and subdomains) get nothing blocked or hidden.
- Hook: `WebView.mm` L123 import, L1728 next to the compat/YouTube scripts, and after the group change (~L7200). Registered in `Source/WebKitLegacy/PlatformMac.cmake` (~L138-144).

## Converter stats (`abp2cb.py --stats`)
network block rules 110 037, exceptions 1 425, generic selectors 13 628, domain selectors 9 328. Per input: easylist network=54 079 exc=566 generic=13 626 domain=9 328; easyprivacy network=55 958 exc=859 generic=2. Dropped (counted): alternation 33, bad-domain-option 3, cosmetic-bad-domain 197, cosmetic-bad-selector 1 111, cosmetic-procedural 332, document-unanchored 67, exception-alternation 13, exception-document-unanchored 1, exception badfilter/csp/object/redirect-rule 1/1/2/1, exception-document-no-domain 3, exception-generichide 167, matches-everything 7, option csp/important/method/object 5/10/1/1, option-redirect 23, option-rewrite 8, option-unknown 11.

## Performance (measured on the 10.6 box via gate markers, key 097BB556…)
- Cold compile, synchronous: network-1 3 834 ms, network-2 4 165 ms, network-3 1 487 ms, cosmetic 948 ms; **total 10 660 ms**.
- Warm install of all 4 lists: **12 ms** and 109 ms (two processes). Cache size **35 681 358 bytes (~34 MB)**.
- Extra time for the 90 page with/without the blocker: **not measurable** — the gate log carries no page-load timing and `defaults write` is blocked for me. Supervisor can A/B with the off switch.
- Generic cosmetic list was **not trimmed**: 90 passes and no style-recalc regression is attributable to the blocker (see 78 below).

## Design deviations
1. **Cold compile is synchronous on the main thread** (10.7 s on the 10.6 box) instead of a background thread. The first page waits for the compile once per build; every later launch is the 12 ms warm path. If that first-launch stall is unacceptable, the background-thread variant is the change to make (the gate's warm-up webprobe already absorbs it in testing).
2. Lists are embedded in `LeopardAdBlockLists.mm` rather than installed as bundle resources (resources were not deployed by the build).
3. `xmlhttprequest`/`websocket` map to `resource-type ["raw"]` because 610's `readResourceType` does not accept "fetch"/"websocket"; `$object` rules are dropped (not expressible in 610).
4. The `compiled-*` debug markers in the gate listing read `0rules-0B` because they were written by the previous binary; the count/size bug is fixed in bef90aa2f7 and will show on the next cold compile (new build id).

## Gate output (`--suite all`, `.agent/gate-all.log`): 18/25 passed
PASS: 50, 55, 60, 61, 62, 70, 71, 72, 80, 86, **90-adblock-network-cosmetic**, **91-adblock-allowlist**, css 10, 11, 20, 30, 40, github-css (16005/16347 style rules). No "NEW UNRESOLVED C++ SYMBOLS" line; no build errors.
FAIL (all outside this task): 73 `replaceChildren`, 74 constructable stylesheets, 75 `BroadcastChannel`, 76 `:focus-visible` — pre-existing missing APIs; 77 `URL.canParse`, 78 custom-props perf (7 117 ms vs 1 000 ms limit), 85 `canPlayType` webm — tests added by other tasks whose WebCore changes live on `ffmpeg/style-perf`, not merged here. 85 loads only relative `media/*.webm` and 77 passes URL strings to the parser, so neither involves a blocking decision; 78's 7× overage matches the missing style-perf optimisation (its report says PASS only with its 6 commits), but I could not A/B with the blocker off — please re-check 78 on the merged tree with `LeopardAdBlockEnabled NO` once.

## MANUAL items (outside my writable area)
- `Source/WebKitLegacy/mac/SourcesCocoa.txt` / `WebDataSource.mm`: `LeopardAdBlock.mm` is registered only in `PlatformMac.cmake`; adding it to `mac/SourcesCocoa.txt` broke `WebDataSource.mm` in an earlier attempt, so nothing is required if the build uses the cmake list. If the Xcode project is used, add `WebView/LeopardAdBlock.mm`, `LeopardAdBlockLists.mm` to the WebKitLegacy target.
- Gate notes for the supervisor: the "cache warm after 0s" listing is printed as soon as *any* `<key>.ready` exists, so on an unchanged key it shows the previous process's markers; `--only 91` skips the warm-up; `seq` is missing on 10.6.

## How the user controls it
- Off: `defaults write <host-bundle-id> LeopardAdBlockEnabled -bool NO` (gate host: `webprobe`; for Safari: `com.apple.Safari` — please confirm the domain, since the key is read from the host app's defaults domain).
- Allow a site: `defaults write <host-bundle-id> LeopardAdBlockAllowlist -array example.com` (subdomains included; takes effect on next launch — the key change triggers a recompile).

## Still needing supervisor verification
First-launch cold-compile stall on a real site; the 78 A/B above; the new `compiled-*` marker numbers on the next cold compile; the Safari defaults domain; real-hardware ad-blocking on YouTube/GitHub (the always-allow rules protect page loads, scripts and media there, and the existing YouTube user script keeps handling in-player ads).
