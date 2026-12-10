FINAL REPORT

## Round 3 outcome

Both page-103 bugs are fixed and committed on `ffmpeg/webcrypto` (tip `9f17e12228`, staged by explicit path, nothing pushed/merged). The temporary repro page has been deleted from the root repo's test directory. Page 103 passes **5/5** runs on macmini; the full suite shows no new failures versus the supervisor's 45/48 list.

### Bug 1 — ec-export-pkcs8 omitted the public key (commit `11fa38cd7f`)
`Source/WebCore/crypto/mac/CryptoKeyECMac.cpp`, `platformExportPkcs8`: the DER encoder now emits `ECPrivateKey ::= SEQUENCE { version, privateKey, [1] publicKey BIT STRING }` with the `[1]` tag (context-specific | constructed, 0xA1), and still omits `[0] parameters`, so the bytes match what WebKit/Chrome/Firefox produce (`MIGHAgEAMBMGByqGSM49AwEGCCqGSM49AwEHBG0wawIBAQQgYAFj...`). Import (`platformImportPkcs8`) accepts both the bare and the browser form, since `[0]` and `[1]` are optional fields.

### Bug 2 — rsa-oaep-roundtrip returned garbage intermittently (commit `9f17e12228`)
`Source/WebCore/crypto/mac/CryptoAlgorithmRSA_OAEPMac.cpp`, `encodeOAEP`:
```cpp
-    Vector<uint8_t> db;
-    db.grow(keyByteLength - hashLength - 1);
+    size_t dbLength = keyByteLength - hashLength - 1;
+    Vector<uint8_t> db(dbLength, 0);
```
**Root cause** (verified in `Source/WTF/wtf/Vector.h`): neither `Vector(size_t)` (line 626) nor `grow()` initialises POD elements (`initializeIfNonPOD` is a no-op for `uint8_t`). The OAEP `DB = lHash || PS || 0x01 || M` padding string was therefore stale heap bytes. Those bytes were RSA-encrypted and sent, and the receiver's left-to-right search for the `0x01` separator hit garbage, so the 4096-bit key returned `decryption error` — intermittently (1 in 4), exactly as the supervisor observed. `Vector(size_t, const T&)` (line 636) goes through `VectorFiller<true>::uninitializedFill` → `memset`, so the padding is now really zero. The "garbage" output the supervisor saw was the decrypt side of the same bug (different failure mode depending on the allocator).

**Reproduction before the fix:** a temporary page looping the OAEP round trip reproduced failures at roughly 1 in 4; after the fix it passed **400/400** round trips.

**Audit for the same bug class:** I re-read every sized `Vector<uint8_t>` construction under `Source/WebCore/crypto/`. All the others are output buffers that are fully written before use (CBC: `shrink(bytesWritten)` after `CCCrypt`; CFB and AES-CTR: every byte assigned in the loop; ECDH: result accepted only when `ECDH_compute_key` reports exactly the field size; SHA/HMAC `*Final`; OAEP seed from the RNG; RSA `i2d_*` with returned length; upstream kek). OAEP encode was the only one relying on implicit zeroing.

## Gate output (macmini, `WK_WEB_CRYPTO=ON`, `--no-build`, binary built from the exact committed source)

| Run | Result |
|---|---|
| page 103 × 5 | **PASS 5/5** (83 checks incl. `ec-export-pkcs8`, `rsa-oaep-roundtrip`) |
| temp 107-oaep-stress | PASS 400/400 (page since deleted) |
| full `--suite all` run 1 | 46/49 (**45/48** without the temp page) — FAIL: 101 (allowed), 93 timeout, 94 timeout; 85 PASS |
| full `--suite all` run 2 | 47/49 (**46/48** without the temp page) — FAIL: 101 (allowed), 85 timeout; 93, 94 PASS |

So versus the supervisor's 45/48: one run is **equal**, one is **+1**. The only other failures are timeouts on pages 85/93/94, which move between runs (isolated totals: 85 1P/2F, 93 4P/1F, 94 9P/2F, always a pure "timeout: pending"). Those three pages contain **no crypto calls at all** — they're wall-clock progressive-download pages with 18 s/40 s timers — and the supervisor's own run of this branch had 85 failing while 93/94 passed. I attribute them to timing flakes under gate load, **but I could not A/B against a main binary (not available to me), so that attribution is inference, not measurement.** No `NEW UNRESOLVED C++ SYMBOLS`; build log has 0 errors and 0 warnings in crypto files.

## Files changed on the branch (vs main merge-base `12bc0e2ad7^2`)

All under `Source/WebCore/crypto/` except two build lists:
- **New:** `mac/LibCrypto098.{cpp,h}` (dlsym shim over the system `/usr/lib/libcrypto.0.9.8.dylib`), `mac/PortableCrypto.{cpp,h}` (AES-CTR, AES-KW, GCM with table GHASH, PBKDF2/HKDF over `CCHmac`, PSS/OAEP padding over raw RSA, constant-time compare, RNG).
- **Modified:** `keys/CryptoKeyEC.h`, `keys/CryptoKeyRSA.h`, `mac/CryptoAlgorithm{AES_CBC,AES_CFB,AES_CTR,AES_GCM,AES_KW,ECDH,ECDSA,HKDF,PBKDF2,RSAES_PKCS1_v1_5,RSASSA_PKCS1_v1_5,RSA_OAEP,RSA_PSS}Mac.cpp`, `mac/CryptoKeyECMac.cpp`, `mac/CryptoKeyMac.cpp`, `mac/CryptoKeyRSAMac.cpp`, `mac/SerializedCryptoKeyWrapMac.mm`.
- **Deleted:** `CommonCryptoUtilities.{cpp,h}`, `mac/CryptoDigestAlgorithm.h`.
- **Build lists** (inside the task's writable area, mechanical): `PlatformMac.cmake` drops the `crypto/CommonCryptoUtilities.h` private header entry; `SourcesCocoa.txt` drops `CommonCryptoUtilities.cpp` and adds `LibCrypto098.cpp` + `PortableCrypto.cpp`.
- `bindings/js` untouched; nothing else outside `crypto/`.

## Algorithms implemented
- **Stage 1:** digest SHA-1/256/384/512; HMAC sign/verify/generateKey/importKey raw+jwk; AES-CBC, AES-CTR, AES-KW, AES-GCM (plus AES-CFB); PBKDF2 and HKDF; import/export raw+jwk; wrapKey/unwrapKey (AES-KW); `getRandomValues` unchanged. Unsupported algorithms reject with `NotSupportedError`.
- **Stage 2:** RSASSA-PKCS1-v1_5, RSA-PSS (emBits = modBits−1, RFC 8017), RSA-OAEP, RSAES-PKCS1-v1_5, ECDSA and ECDH on P-256/384/521, with spki/pkcs8/jwk import/export.
- No new third-party dependency: RSA/EC come from the `/usr/lib/libcrypto.0.9.8.dylib` Apple ships in 10.6, loaded via `dlsym` with every symbol `required`.

## 10.6 API universe check
- **Statically imported CommonCrypto/Security symbols in the built WebCore (28):** all present in `10.6-c-symbol-universe.txt.gz` — `CCCrypt`, `CCCryptorCreate/Update/Release`, `CCHmac`, `CC_SHA{1,224,256,384,512}_{Init,Update,Final}`, and `SecKeychain*` (upstream's `SerializedCryptoKeyWrapMac.mm` pattern). Names of 10.7+ APIs appear only in comments.
- **`SecRandomCopyBytes` is *not* in the 10.6 universe** (the task brief was wrong on this) — the backend uses `arc4random` + `/dev/urandom` instead.
- **dlsym'd libcrypto (26 names):** 21 in the universe; 5 (`RSA_generate_key_ex`, `d2i_RSAPrivateKey`, `d2i_RSAPublicKey`, `i2d_RSAPrivateKey`, `i2d_RSAPublicKey`) are absent from the *file* only because it does not cover `libcrypto.0.9.8` itself — not evidence of absence. Runtime evidence: RSA import/export/generate pass on 10.6 in page 103.

## MANUAL items
**None.** Every needed change was inside the writable area.

## Still needs supervisor verification
1. Flip the `WK_WEB_CRYPTO` default to ON and rebuild (my gate runs used `--no-build` against the binary built 2026-12-05 11:32 from the exact committed source — no rebuild happened after the last commit, but the source is byte-identical).
2. Full gate on macmini: expect the 85/93/94 timeouts to vary run to run; if one of them fails **consistently** in 3+ runs on your side, that would contradict my flake attribution and deserves a look.
3. Real-browser check: `crypto.subtle.digest("SHA-256", ...)` on nytimes.com in the Web Inspector console (the original `GraphQLNetworkError` should be gone), and `window.isSecureContext` on an http://127.0.0.1 page.
4. Not covered by the offline gate at all: WebAuthn-adjacent flows, very large RSA keys (>4096), and concurrent use of `crypto.subtle` from multiple workers (the libcrypto 0.9.8 shim is initialised once under a lock, but I could not stress it).
