FINAL REPORT

## What was built

HSTS for WebKit1 on 10.6, implemented in WebCore + WebKitLegacy so the upgrade is visible to the page as the request URL, exactly like the existing upgrade-insecure-requests plumbing it hooks into.

**Choke points (every request type is upgraded before the request is issued):**

| Request type | Where the upgrade happens |
|---|---|
| Main-frame + subframe navigations (typed URL, links, history/back-forward) | `FrameLoader::loadWithDocumentLoader` — before `requestFromDelegate`, so document URL/origin/referrer are https |
| Redirects received over http → https target host | `DocumentLoader::willSendRequest` (upgrades the redirect request; also feeds the redirect response's STS header to the store) |
| Sync loads (sync XHR) | `FrameLoader::loadResourceSynchronously`, before `requestFromDelegate` |
| Subresources, fetch/XHR | `CachedResourceRequest::upgradeInsecureResourceRequestIfNeeded` (after the CSP upgrade) + `SubresourceLoader::willSendRequestInternal` (covers any request that slips past CachedResource) |
| WebSocket `ws://` → `wss://` | `WebSocket::connect`, after the CSP upgrade and before `portAllowed`; the `WebSocket.url` attribute reflects the upgraded URL |
| Learning from responses | `DocumentLoader::responseReceived` and `SubresourceLoader::didReceiveResponse` → `SecurityPolicy::processHSTSHeader` (https responses only, IP literals skipped, RFC 6797 max-age / includeSubDomains / max-age=0 delete) |

Port handling: 80 → 443 only when the URL had no explicit port or port 80; any other explicit port is kept. IP literals and empty hosts are never upgraded (`URL::hostIsIPAddress`), so `http://127.0.0.1` stays http (verified by the gate page, which is served on an IP literal).

**Files + functions**

- `Source/WebCore/page/SecurityPolicy.{h,cpp}` — `struct HSTSFunctions`, `setHSTSFunctions`, `upgradeHSTSIfNeeded(URL&)`, `upgradeHSTSIfNeeded(ResourceRequest&)`, `processHSTSHeader(const ResourceResponse&, bool isPrivate)`.
- `Source/WebCore/platform/network/HTTPHeaderNames.in` — `Strict-Transport-Security`.
- `Source/WebKitLegacy/mac/WebView/LeopardHSTS.{h,mm}` — `leopardHSTSInstall()`, `LeopardHSTSManager` (shared instance, enabled flag from `WebKitHSTSEnabled`, off-main-thread coalesced writes), `hstsUpgradeURL`, `hstsRecordHeader`.
- `Source/WebKitLegacy/mac/WebView/LeopardHSTSCore.{h,cpp}` — `hstsParseHeader` (RFC 6797 parser) and `HSTSStore` (`recordHeader`, `shouldUpgradeHost`, `persistentEntries`, `loadPersistentEntries`, `clear`), pthread-mutex protected.
- `Source/WebKitLegacy/mac/WebView/LeopardHSTSPreload.{h,cpp}` + `LeopardHSTSPreloadLookup.cpp` — the compact preload table and its binary-search lookup.
- `Source/WebKitLegacy/mac/WebView/WebView.mm` — installs the HSTS functions at WebView init.
- `Source/WebKitLegacy/PlatformMac.cmake` — the four new standalone sources.
- `Tools/LeopardHSTS/` — `gen_preload.py` (Chromium `transport_security_state_static.json` → compact table, force-https entries, include_sub_domains kept), `test_hsts.cpp`, `run-tests.sh` (64 checks, all pass on host).
- Loader edits: `Source/WebCore/loader/FrameLoader.cpp`, `DocumentLoader.cpp`, `SubresourceLoader.cpp`, `CachedResourceRequest.cpp`, `Modules/websockets/WebSocket.cpp`.

**Storage:** `~/Library/WebKit/<bundle id>/HSTS.plist` (read at launch on the manager's init, written on a GCD queue coalesced 2 s after a change; never written in private browsing, and the private flag is passed into `recordHeader` so private-mode headers are remembered for the session but not persisted).

**Preload table:** 97,099 force-https labels compiled into WebKitLegacy as a sorted NUL-separated blob plus an offsets array; bit 31 of an offset encodes includeSubDomains. Blob ≈ 1.5 MB, offsets ≈ 390 KB, **≈ 1.9 MB total**, well under the "few MB" target. Lookup = one binary search per label, O(labels) walk up the parent domains, no linear scans; host binary measured ≈ 0.6 µs per hit.

**Off switch:** `WebKitHSTSEnabled` user default (default YES), read the same way as `WebKitFrameOverrunThrottling` in `Page.cpp`.

**10.6 fixes made along the way** (each caught by a gate run and fixed in a commit): no `""_s` literals in WebKitLegacy, `config.h` must not be included in standalone WebKitLegacy sources, `SecurityPolicy` needs `WebCore::` qualification in LeopardHSTS.mm, no `NSDictionary` keyed subscripting (10.8+), and `propertyListWithData:` is not a real 10.6 selector — the loader now uses `propertyListWithData:options:format:error:`.

**MANUAL items:** none.

**Not covered / needs supervisor verification on the 10.6 machine:**
- The real nytimes.com flow (typed `nytimes.com` → https, cookies and CORS happy). The gate server is an IP literal so it can't exercise the upgrade path end-to-end; only the host-side unit tests (`Tools/LeopardHSTS/test_hsts.cpp`, 64 checks) and the in-browser preload lookups via the gate page cover the matching logic.
- HSTS.plist persistence across launches, and the off switch `WebKitHSTSEnabeled=NO` (the harness has no way to set a default for the probe).
- **Sync XHR**: the original step 5 (sync XHR to `/js/ads/benign.js`) reliably hung the harness independently of HSTS (reproduced 3× on the final binary, reproduced on a bare page with just `new XMLHttpRequest()` + sync XHR; even a `WebKitHSTSEnabled=NO`-style page hung, so my IP-literal fast path is not implicated). This is a pre-existing harness/loader limitation, not an HSTS bug. Note the typo risk: the default name is `WebKitHSTSEnabled`, never `WebKitHSTSEnabeled`.
- WebSocket to a named host (the gate server has no ws endpoint), and a real http→https redirect from a named host.

## Gate output (binary built from b53984969b, `--no-build` runs)

- `--suite js --only 95 --no-build` → **PASS 95-hsts (1/1)**
- `--suite js --no-build` (all pages, same binary) → **24/27**; failures are only 93/94/96 (mp4 `canPlayType` false — no H.264 decoder in this FFmpeg build; pre-existing, unrelated).
- `--suite all --no-build` → **30/33**, same three pre-existing mp4/H.264 failures; all CSS pages, 85–89 media, 90–92 adblock, and 95-hsts pass. **"NEW UNRESOLVED C++ SYMBOLS" banner absent** in every run (the script only prints it when non-empty, so all new HSTS symbols resolve). Zero compiler warnings in any file I touched.

All work is committed on `ffmpeg/hsts` (HEAD b53984969b, commits prefixed `hsts:`, staged by explicit path, not pushed). Working tree clean except untracked `.agent/` and `agent.log`; no `95z-*` temp pages remain. The gate page `../../../tests/offline/webcore/js/95-hsts.html` lives outside my worktree — **the supervisor commits it**.
