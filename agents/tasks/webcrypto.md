# Task: webcrypto - enable Web Crypto (crypto.subtle) on 10.6 with a 10.6-compatible backend

## Evidence (2026-12-04, nytimes.com on the 10.6 Mac Pro, Web Inspector)
  GraphQLNetworkError: TypeError: undefined is not an object (evaluating 'crypto.subtle.digest')
    captureError / createApolloClient ...
NYT's Apollo client hashes queries with crypto.subtle.digest("SHA-256", ...) (automatic persisted queries); with
crypto.subtle undefined every GraphQL request fails (front-page modules, video player data). Many current sites use
crypto.subtle (digest for PKCE/OAuth logins, AES-GCM, HMAC, ECDSA for WebAuthn-adjacent flows, etc.).
The build has -DENABLE_WEB_CRYPTO=OFF -DENABLE_SUBTLE_CRYPTO=OFF. Upstream's Mac backend
(Source/WebCore/crypto/mac/*) uses CommonCrypto APIs that 10.6 lacks: CCCryptorGCM (10.8), CCECCryptor*/CCRSA*
(private, 10.7/10.8+), CCKeyDerivationPBKDF (10.7), CCCryptorCreateWithMode CTR (10.7), SecRandomCopyBytes is ok.

## Goal
Turn Web Crypto on with a backend that only uses what 10.6.8 has, verified against the class/C-symbol universe files
(../../../tools/10.6-class-universe.txt, ../../../tools/10.6-c-symbol-universe.txt.gz). Stage the work:
 Stage 1 (must): crypto.subtle present in secure contexts; digest SHA-1/256/384/512 (CC_SHA*: available on 10.6);
   HMAC sign/verify/generateKey/importKey raw+jwk (CCHmac: 10.4+); AES-CBC, AES-CTR, AES-KW, AES-GCM
   (CCCrypt/CCCryptor ECB/CBC exist on 10.6; implement CTR and KW on top of the ECB block; GCM with a table GHASH like
   Shoup 4-bit — see ../../../../tls12-snow-leopard-merge/src/sslGcm.c for a verified implementation you may adapt,
   it is the user's own code); PBKDF2 and HKDF on top of CCHmac; getRandomValues unchanged; importKey/exportKey
   raw/jwk for these; wrapKey/unwrapKey for AES-KW.
 Stage 2 (should): RSASSA-PKCS1-v1_5, RSA-PSS, RSA-OAEP, ECDSA and ECDH (P-256/P-384/P-521) incl. spki/pkcs8/jwk
   import/export. 10.6 ships /usr/lib/libcrypto.0.9.8.dylib (RSA, EC_KEY, ECDSA, ECDH exist there — check the C-symbol
   universe; note 0.9.8 has no RSA-PSS/OAEP-SHA256 helpers: implement PSS/OAEP padding yourself over RSA_NO_PADDING)
   or write portable code; no new third-party dependency without saying why in the report.
 Unsupported algorithms must reject with NotSupportedError, never crash.

## Build switch
build_610.sh honours WK_WEB_CRYPTO=ON (default OFF). Run every gate with WK_WEB_CRYPTO=ON in the environment:
    WK_WEB_CRYPTO=ON ../../../tests/offline/run-webcore-gate.sh . --suite all
The supervisor flips the default when your work lands. Fix any 10.7+ symbol the switch drags in (the gate prints
NEW UNRESOLVED C++ SYMBOLS; also check the C-symbol universe for every CommonCrypto/Security function you call).

## Tests (EXCEPTION to the read-only rule: write NEW files straight into the gate)
../../../tests/offline/webcore/js/100-webcrypto.html: known-answer tests (NIST/RFC vectors) for every implemented
algorithm, round-trips, error cases, and the NYT shape: crypto.subtle.digest("SHA-256", new TextEncoder().encode(q))
-> hex matches. Served over http://127.0.0.1 (a secure context: localhost/loopback counts) — verify isSecureContext.

## Hard constraints
All existing gate pages stay PASS (85-89 media 3x). 10.6 toolchain: no std::optional/variant (WTF::Optional), no C++20.
Constant-time compares for MAC/tag verification.

## Writable area
Source/WebCore/crypto/**, Source/WebCore/Sources*.txt / PlatformMac.cmake if new files are unavoidable,
Source/WebCore/bindings/js only if a binding needs a guard, plus the gate-page exception above. Else -> MANUAL.

## Offline gates (from your worktree root; FOREGROUND only; if a build is cut off by the timeout re-run the same command)
    WK_WEB_CRYPTO=ON ../../../tests/offline/run-webcore-gate.sh . --suite all
    WK_WEB_CRYPTO=ON ../../../tests/offline/run-webcore-gate.sh . --suite js --only 100 --no-build
Never run ./build_610.sh yourself. No ssh. Commit with explicit paths only. Do not commit in the root repo.

## Report
Algorithms implemented per stage, 10.6 APIs used (with universe check), gate output, limits, MANUAL items.
FINAL reply must start with `FINAL REPORT`.
