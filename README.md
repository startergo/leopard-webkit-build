# WebKit 610 for Mac OS X 10.6 Snow Leopard

Build scripts for WebKit 610.1.15 (Safari 14-era engine) cross-compiled on an Apple Silicon Mac for
Mac OS X 10.6.8 (x86_64). The result is `WebKit.app`, which runs Safari 5.0.5 with the new engine, packaged as
`WebKit-610.1.15-SnowLeopard-x86_64.dmg`.

## Layout

| Path | What it is |
|---|---|
| `build_610.sh` | The build: dependencies (ICU 62.2, libc++), patches, CMake/ninja, packaging, DMG |
| `sources_610/` | Submodule: the WebKit source, [startergo/WebKit](https://github.com/startergo/WebKit) branch `sl-port-610-final` (all 10.6 port changes live there) |
| `patches-610/` | Build-system patches and the 10.6 SDK/compat overlays used by `build_610.sh` |
| `shims/` | 10.6 math shim header |
| `sdk/` | The Mac OS X 10.6 SDK the build compiles against |
| `downloads/llvm-project`, `downloads/icu62-src/icu` | Submodules: libc++ 5.x and ICU 62.2 sources |
| `tools/fix-forwarding-copies.py` | Post-CMake forwarding-header fix-up |
| `tests/offline/check-safari-imports.sh` | Fails the DMG step if any symbol Safari 5.0.5 imports is missing from the frameworks |

## Build

```bash
git clone --recurse-submodules -b development https://github.com/startergo/leopard-webkit-build.git
cd leopard-webkit-build
./build_610.sh                 # full build -> build-610/WebKit-610.1.15-SnowLeopard-x86_64.dmg
./build_610.sh --package-only  # repackage an existing build (phases 8-10)
```

Build output goes to `build-610/` (not tracked).

Not yet produced by the script: the prebuilt 10.6 libraries `dist/ffmpeg-4-x86_64` (FFmpeg 4, x86_64) and
`dist/libwebp-1.6.0` must already exist in `dist/` before running a full build.

The system-wide TLS 1.2 installer in the DMG is fetched at packaging time from the
[tls12-snow-leopard-merge](https://github.com/startergo/tls12-snow-leopard-merge) release (`gh release download`).

## Install (on the 10.6 Mac)

See the Readme inside the DMG: Safari 5.0.5 in /Applications, the TLS 1.2 installer once per machine, then
`install.command`.
