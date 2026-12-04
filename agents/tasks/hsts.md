# Task: hsts - HTTP Strict Transport Security for WebKit1 on 10.6 (preload list + Strict-Transport-Security header)

## Why
10.6's CFNetwork predates HSTS: it ignores Strict-Transport-Security and has no preload list. Modern sites often serve
http:// without a redirect and rely on HSTS to keep browsers on https. Real case on the 10.6 Mac Pro: typing
nytimes.com loads http://www.nytimes.com/ (served, no redirect), so the document origin is http:// and every NYT API
call fails CORS ("Origin http://www.nytimes.com is not allowed by Access-Control-Allow-Origin", eg.nytimes.com/api/v1/
events), video says "unavailable". Modern browsers never request http://www.nytimes.com because nytimes.com is HSTS.
Besides breakage this is a security gap (first-visit downgrade, cookies sent over http).

## Design (implement in WebCore/WebKitLegacy, not in CFNetwork, so the PAGE sees https)
- Upgrade must happen before the request is issued and must be visible to WebCore as the request URL (like
  Upgrade-Insecure-Requests / ContentSecurityPolicy::upgradeInsecureRequestIfNeeded does), so the document URL,
  origin, referrer and cookies are https. Cover: main-frame and subframe navigations (typed URL, links, redirects
  received over http -> https target hosts, history/back-forward loads), subresources (CachedResourceLoader), fetch/XHR,
  WebSocket ws:// -> wss://. Find the one or two choke points; reuse the existing upgrade-insecure-requests plumbing
  where possible. Port 80 -> 443 only when the URL has no explicit port or port 80.
- Dynamic entries: parse Strict-Transport-Security on responses received over https only (max-age, includeSubDomains,
  max-age=0 deletes), RFC 6797 rules (ignore on http, ignore IP literals, ignore localhost). Persist across launches in
  a small file under ~/Library/WebKit/<bundle id>/HSTS.plist (or similar), written off the main thread or coalesced.
  Respect private browsing (WebPreferences privateBrowsingEnabled): no writes in private mode.
- Preload list: generate from Chromium's transport_security_state_static.json (a copy is in .agent/upstream/, 97k force-https entries, fetched 2026-12-03;
  entries with "mode": "force-https", keep include_subdomains). Write the converter as a script under
  Tools/LeopardHSTS/ (python3), commit the generated compact table (sorted reversed-label list or a simple hash set;
  measure size, target a few MB at most) as a source file compiled into WebKitLegacy or WebCore, like the ad-block lists
  (see Source/WebKitLegacy/mac/WebView/LeopardAdBlockLists.mm for the embedding pattern). Lookups must be fast
  (called for every http request): O(labels) hash lookups, no linear scans.
- Off switch: user default WebKitHSTSEnabled (default YES), read like the other leopard defaults (see
  WebKitFrameOverrunThrottling in Source/WebCore/page/Page.cpp).

## Tests (write them straight into the gate - EXCEPTION to the read-only rule: new files only)
../../../tests/offline/webcore/js/95-hsts.html: the gate page runs on http://127.0.0.1 (IP literal: must NOT be
upgraded; check location.protocol stays http and resources load). Unit-test the matching logic with an internal test
hook you expose only for the test (e.g. a window.internals-like JS function behind a user default that only the gate
sets, or a tiny C++ test binary under Tools/LeopardHSTS/ built and run on the host). Cover: exact host, includeSubDomains,
subdomain without includeSubDomains, max-age=0 removal, IP literal ignored, explicit non-80 port kept, preload hits for
nytimes.com, www.nytimes.com, google.com, github.com.
The supervisor will verify the real site (typing nytimes.com) on the 10.6 machine.

## Hard constraints
- No change to https loads beyond reading the header; no extra network requests; no regression in any gate page,
  especially 85-89 (media/YouTube) and 90-92 (ad blocker).
- 10.6 toolchain: no std::optional/variant, no C++20. New .cpp/.mm files go into the right Sources/CMake list.
- Frameworks link with -undefined dynamic_lookup: "NEW UNRESOLVED C++ SYMBOLS" must stay empty.

## Writable area
Source/WebCore/loader/**, Source/WebCore/page/SecurityPolicy*, Source/WebCore/platform/network/**,
Source/WebCore/Modules/websockets/** (only the URL upgrade), Source/WebKitLegacy/mac/** (preference, storage, table),
Tools/LeopardHSTS/ (new), the Sources/CMake lists for new files, plus the gate-page exception above. Never touch
Source/WebCore/platform/graphics/** or JavaScriptCore. Anything else -> MANUAL.

## Offline gates (from your worktree root; FOREGROUND only; if a build is cut off by the timeout re-run the same command)
    ../../../tests/offline/run-webcore-gate.sh . --suite all
    ../../../tests/offline/run-webcore-gate.sh . --suite js --only 95 --no-build
Never run ./build_610.sh yourself. No ssh. Commit with explicit paths only (never git add -A). Do not commit in the root
repo; the supervisor commits your gate page.

## Report
Choke points chosen and why each request type is covered; storage format/location; preload table size and lookup cost;
gate output; what is not covered; MANUAL items.
