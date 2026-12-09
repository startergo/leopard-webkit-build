# Task: widevine-download — WebKit downloads Google's Widevine CDM itself on first use (like Firefox/PowerFox)

Worktree sources_610/wt/widevine-download, branch ffmpeg/widevine-download (from main d65dc0b766).
WRITABLE AREA: Source/WebCore/platform/encryptedmedia/ (and, only if needed for the async wait, Source/WebCore/Modules/encryptedmedia/).
You cannot build the browser; the supervisor builds, deploys and tests your branch. Keep every change 10.6-safe:
no C++20, WTF::Optional, only APIs that exist on Mac OS X 10.6 (NO NSURLSession - it is 10.9+; NSURLConnection, CFNetwork,
NSFileManager, posix_spawn are fine). x86_64 only (Widevine is never offered on i386 anyway).

## Background (read first)
- Widevine runs out of process: CDMModuleLoader.{h,cpp} resolves three paths (CDM, shim, host); CDMWidevine.cpp
  (CDMFactoryWidevine::supportsKeySystem ~L1164) refuses the key system when a piece is missing; the WebKitWidevineHost
  helper loads libWidevineLegacyShim.dylib + Google's libwidevinecdm.dylib and patches a private copy of the CDM at runtime
  (host/HostLoader.c). So an UNMODIFIED libwidevinecdm.dylib from Google is all that is needed.
- The CDM is NOT shipped (licensing). Today discovery is: $WK_WIDEVINE_CDM, then
  ~/Library/Application Support/{Firefox,PowerFox}/Profiles/*/gmp-widevinecdm/<highest version>/libwidevinecdm.dylib.
  Users without Firefox/PowerFox have no Widevine -> Prime Video says DRM is unsupported.

## What to build
1. New search location, checked after $WK_WIDEVINE_CDM and BEFORE the Firefox/PowerFox profiles:
     ~/Library/Application Support/WebKit/WidevineCdm/<version>/libwidevinecdm.dylib   (highest version wins)
   Update the comments in CDMModuleLoader.h and widevine/shim/README.md.
2. Automatic download when Widevine is requested and no CDM is found anywhere (exactly Firefox's behaviour):
   - Source (pinned; this is what Mozilla's update service hands Firefox today for Intel Macs):
       version  4.10.3050.0
       URL      https://edgedl.me.gvt1.com/edgedl/release2/chrome_component/ac46odufbnrvxcdn4wur6s2o4kjq_4.10.3050.0/oimompecagnajdejgnnjijobebaeigek_4.10.3050.0_mac64_acvag6gyzleiuk2y32voj4ebbeja.crx3
       size     22572251 bytes
       sha512   46811cd377e161a6720ac51687a170430651157b5d3b5296f09904f3d3420ac148c4beb59533f5ebde5a50a941f48b477b624fda6c67d0dc2264d7e4d6af3e47
     Keep these in one small table/struct so a later version is a one-line change. Verify size AND sha512 (CommonCrypto
     CC_SHA512 exists on 10.6) before anything is installed; a mismatch deletes the file and fails.
   - Network: NSURLConnection (or CFNetwork) on a background thread/run loop. It goes through the system Security.framework,
     which on these machines is our TLS 1.2 backport; do NOT shell out to curl/python (10.6's use OpenSSL 0.9.8 and cannot
     reach Google). Follow redirects. Timeout ~5 min total, log progress every ~5 MB.
   - The file is a CRX3: "Cr24" magic, uint32 version (3), uint32 header length N (little endian), N header bytes, then a
     plain ZIP. Strip the header (validate magic/version/N), write the zip to a temp dir, extract with /usr/bin/ditto -x -k
     (or /usr/bin/unzip -q) via posix_spawn. Needed: _platform_specific/mac_x64/libwidevinecdm.dylib (+ .sig), manifest.json,
     LICENSE at the top level. Install ATOMICALLY: extract into ~/Library/Application Support/WebKit/WidevineCdm/.tmp-<pid>/,
     move the files into a <version>.partial dir, then rename to <version>/ only when complete. Never leave a half-installed
     <version>/ (a crash or quit mid-download must leave nothing that discovery would pick up). Clean stale .tmp-*/.partial.
   - Only one download at a time per process (a lock/once-flag); every concurrent Widevine request waits on it.
   - The page's request must WAIT, not fail: navigator.requestMediaKeySystemAccess('com.widevine.alpha', ...) should stay
     pending while the download runs and then resolve (or reject with NotSupportedError if the download fails). Find where the
     key-system check happens on the async path (Modules/encryptedmedia/MediaKeySystemRequest / NavigatorEME and
     CDMFactoryWidevine::supportsKeySystem) and make the minimal change: e.g. a "Widevine availability" step that, when no
     CDM is present and auto-download is on, starts the download and completes the request on the main thread when it ends.
     Do not block the main thread. supportsKeySystem() itself must stay synchronous and cheap.
   - After a failed download, do not retry within the same process for 10 minutes (log why); a later request retries.
3. Opt-out: NSUserDefaults key WebKitWidevineAutoDownload (BOOL, default YES) read from the standard user defaults of the
   app (org.webkit.nightly.snowleopard for WebKit.app; "webprobe" for the test tool). NO -> never download; Widevine is only
   offered if a CDM is already found. Also honour env WK_WIDEVINE_AUTO_DOWNLOAD=0.
4. Test hooks (env, for the supervisor's offline test with a local server): WK_WIDEVINE_DOWNLOAD_URL, WK_WIDEVINE_DOWNLOAD_SHA512,
   WK_WIDEVINE_DOWNLOAD_SIZE, WK_WIDEVINE_DOWNLOAD_VERSION override the pinned entry; WK_WIDEVINE_DIR overrides
   ~/Library/Application Support/WebKit/WidevineCdm (so a test never touches the user's real folder).
5. Logging: one "[Widevine]" line per step (start, url host, bytes, verify ok/fail, extract, installed path, elapsed, or the
   exact failure). No log spam per chunk beyond the ~5 MB progress lines.

## Deliverables
Code in the writable area, committed by explicit path. agent_report.md in the worktree root: design, files/functions changed,
what the page sees in each case (CDM present / download ok / download fails / opt-out), and exact supervisor verification
steps, including: (a) hidden webprobe on the Mac mini with WK_WIDEVINE_DIR=/tmp/wvtest and the Firefox profiles NOT
consulted (add an env WK_WIDEVINE_SKIP_PROFILES=1 for that), loading tests/offline/webcore/js/108-eme-widevine-request.html,
which must pass after the download; (b) the same with a bad WK_WIDEVINE_DOWNLOAD_SHA512 -> NotSupportedError, nothing
installed; (c) WebKitWidevineAutoDownload=NO -> no download.

## Hard constraints
The user works on the Mac mini: NEVER use WEBPROBE_SHOW there, never open Safari/WebKit.app or other apps, NEVER run lsof
on the Mac mini (kernel panic), never touch ~/Library/Application Support/Firefox or PowerFox on any machine, never write to
~/Library/Application Support/WebKit on the Mac mini (use WK_WIDEVINE_DIR under /tmp for anything you run). Do not touch
/tmp/wkgate/fw-* except to read/run them. Do not redistribute or commit the CDM binary anywhere. Commit by explicit path.
