# Task: adblock - built-in ad/tracker blocker for all sites (WebCore Content Extensions + EasyList/EasyPrivacy)

## Why
The user wants every site to get the kind of ad removal YouTube already has (leopardYouTubeAdPruneScriptContents in
Source/WebKitLegacy/mac/WebView/WebView.mm). Ads and trackers are also the main CPU and network load on this 2009-era
10.6 machine. 610 already compiles WebCore Content Extensions (ENABLE_CONTENT_EXTENSIONS=1, Source/WebCore/contentextensions/,
the same engine Safari content blockers use), and the legacy WebCore::UserContentController has userContentExtensionBackend().
What is missing: the rule lists, a converter, and the WebKitLegacy wiring.

## Design (follow unless you find it impossible; then say why in the ledger)
1. Converter `Tools/LeopardAdBlock/abp2cb.py` (python3, runs on the build host): Adblock Plus syntax -> WebKit content-blocker
   JSON. Inputs are Tools/LeopardAdBlock/lists/easylist.txt and easyprivacy.txt in your worktree (already downloaded; commit them so builds are
   offline and reproducible). Support at least:
   - `||domain^` and `||domain/path` anchors, `|` start/end anchors, `*` wildcards, `^` separators, and plain path rules.
   - Options: `$script,image,stylesheet,xmlhttprequest,subdocument,media,font,popup,third-party,~third-party,
     domain=a|~b,match-case`. Map them to resource-type, load-type, if-domain/unless-domain and url-filter-is-case-sensitive.
     Drop rules whose options cannot be expressed (csp, rewrite, redirect, removeparam, $generichide etc.); count them.
   - `@@` exceptions -> ignore-previous-rules (ordered after the block rules).
   - Element hiding: generic `##sel` -> css-display-none with url-filter ".*". Domain `a.com,b.com##sel` -> if-domain.
     `#@#` exceptions -> unless-domain on the matching generic selector, or drop that selector. Skip `#?#`, `#$#`,
     `##+js` and procedural/extended selectors that WebCore's CSS parser rejects. Validate each selector by parsing.
   - The url-filter regex must use only what WebCore's content-extension URL parser accepts (no `{n}`, no `|`
     alternation, no lookaheads; see ContentExtensionParser/URLFilterParser.cpp). Escape properly. Drop the rest and count it.
   - Emit several lists of at most 50 000 rules each (network-easylist-N, network-easyprivacy-N, cosmetic-N). Batch
     generic selectors into combined rules of about 1000 selectors each (comma-joined), as Safari blockers do.
   - Always-allow (ignore-previous-rules, appended last): youtube.com, *.googlevideo.com, *.ytimg.com, ggpht.com,
     github.com, githubassets.com and githubusercontent.com page loads/scripts/media, so YouTube playback and GitHub never
     regress. The existing YouTube user script keeps handling YouTube's in-player ads.
   - Print stats: converted / dropped per reason / per list.
   Output goes to build-time generated JSON files that are installed as WebKitLegacy.framework resources (wire this in
   Source/WebKitLegacy/PlatformMac.cmake or CMakeLists.txt, or generate them into the source tree under
   Source/WebKitLegacy/mac/Resources/LeopardAdBlock/ and commit them. Pick whichever makes the normal build work
   offline without extra steps).
2. WebKitLegacy wiring: new Source/WebKitLegacy/mac/WebView/LeopardAdBlock.{h,mm}, called from the WebView init path
   next to where the YouTube script is added (WebView.mm, ~line 1437).
   - Load each JSON list once per process. Compile with ContentExtensions::compileRuleList and an in-memory
     ContentExtensionCompilationClient, then create a CompiledContentExtension (see how WebKit's
     API/ContentRuleListStore or Tools/TestWebKitAPI/Tests/WebCore/ContentExtensions.cpp do it in-memory) and call
     userContentController().userContentExtensionBackend().addContentExtension("leopard-adblock-<list>", ...) on each
     WebViewGroup's controller.
   - Cache the compiled bytecode (filters/actions/DFA blobs) in ~/Library/Caches/LeopardAdBlock/, keyed by the hash of
     the JSON plus the build. Warm start: load from the cache (mmap or read) synchronously; this must take well under 1 s.
     Cold start: compile on a background thread (never block the main thread or the first page load), write the cache,
     then install. When all lists are cached, write ~/Library/Caches/LeopardAdBlock/<hash>.ready; the gate waits on that file.
   - Off switch: NSUserDefaults bool `LeopardAdBlockEnabled` (default YES), read from the host app's defaults domain.
   - Per-site allowlist: NSUserDefaults array `LeopardAdBlockAllowlist` of host names. Matching hosts and their
     subdomains, as the top-level page, get nothing blocked or hidden. Implement it as a final ignore-previous-rules rule
     with if-domain ("*host") built from the defaults at install time, or an equivalent backend check.
   - Must work for all frames and for XHR/fetch/script/image/subframe loads. Check the WebKitLegacy loader path really
     consults the backend (UserContentProvider::processContentRuleListsForLoad / CachedResourceLoader). Fix it if it doesn't.
3. Keep leopardYouTubeAdPruneScriptContents and leopardCompatUserScriptContents untouched.

## Performance budget (report numbers measured on the 10.6 machine via the gate log)
Cold compile time per list and total, cache size, warm install time, and the extra time for the 90 page with and
without the blocker (use the off switch). If the generic cosmetic list makes style recalculation visibly slow, trim it
(for example keep only selectors that start with a class, id or attribute) and say what you trimmed.

## 10.6 / 610 constraints
No std::optional / value_or / std::variant / C++17 library features: use WTF::Optional / valueOr / WTF::Variant.
New .mm/.cpp must be registered (Source/WebKitLegacy/PlatformMac.cmake / SourcesCocoa.txt or wherever the neighbours are).
Frameworks link with -undefined dynamic_lookup: anything declared but not defined crashes at first call. The gate
prints "NEW UNRESOLVED C++ SYMBOLS"; that list must be empty.

## Writable area
Tools/LeopardAdBlock/ (converter, lists, its own unit tests), Source/WebKitLegacy/mac/WebView/ (LeopardAdBlock.*, WebView.mm
init hook only), Source/WebKitLegacy/ cmake files and mac/Resources/ (for list resources),
Source/WebCore/contentextensions/ and Source/WebCore/loader/ (only real bug fixes needed to make blocking work; explain each one).
NEVER touch Source/WebCore/platform/graphics/ffmpeg/ (YouTube playback) or Source/JavaScriptCore/. Anything else -> MANUAL.

## Offline gates (from your worktree root; FOREGROUND only; if a build is cut off by the timeout, re-run the same
## command and it continues incrementally)
    ../../../tests/offline/run-webcore-gate.sh . --suite all            # build + deploy + js AND css pages
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only adblock --no-build
New targets: 90-adblock-network-cosmetic (EasyList network rules /jquery.popunder.js and /jquery.overlayad.js are blocked
for script and fetch, a benign script loads, ins.adsbygoogle[data-ad-client] and .ADBox are display:none, .content is
not) and 91-adblock-allowlist (the gate runs `defaults write webprobe LeopardAdBlockAllowlist -array localhost`; the
same page on http://localhost:8642 must have nothing blocked or hidden). Before the js pages the gate runs a warm-up
webprobe and waits up to 15 min for ~/Library/Caches/LeopardAdBlock/*.ready. It only does this when the string
"LeopardAdBlock" is in the WebKitLegacy binary.
Everything else must stay PASS: js 50,55,60,61,62,70,71,72,80, css 10/11/20/30/40, github-css. Target: --suite all 18/18.
Do not edit tests (tests/offline/**). Never run ./build_610.sh yourself; the gate runs it. The first build is a full
WebKit build, so start it early.
Compile errors: `grep -E ' error: ' ../../../build-610-adblock/gate-build.log | head`. A crash ("no result / crash"):
you cannot ssh, so write it in the ledger and the supervisor pulls the crash log.
Converter unit tests: put them in Tools/LeopardAdBlock/test_abp2cb.py (python3 -m unittest) and cover anchors, options,
exceptions, selectors, the regex subset and the always-allow rules.

## Commits
Commit after each logical step: git add <explicit paths> && git commit -m "adblock: <step>". Never `git add -A`, and
always pass explicit paths to git status/diff.

## Report
Converter stats; design deviations; the performance numbers above; gate output; MANUAL items; how the user turns it
off (`defaults write com.apple.Safari LeopardAdBlockEnabled -bool NO` when WebKit.app runs Safari; confirm the domain)
and allowlists a site.
