# scripts/

The build, install, test and diagnostic scripts for both halves of this repository:

- **FineWine Patcher**, which patches a copy of CrossOver for Arknights: Endfield (capture → build → swap → test).
- **FineWine**, the standalone menu bar app with its own Wine runtime (Wine, FEX, DXMT, MoltenVK, KosmicKrisp, vkd3d-proton and the rest).

Every source the FineWine build downloads is pinned in [`../finewine-sources.lock`](../finewine-sources.lock); the scripts read it through `lib/sources-lock.sh`. How to use the scripts as a player: [../docs/installation.md](../docs/installation.md).

## Contents

- [Build everything](#build-everything)
- [FineWine Patcher (CrossOver)](#finewine-patcher-crossover)
- [FineWine runtime and app](#finewine-runtime-and-app)
- [Tests and benchmarks](#tests-and-benchmarks)
- [Diagnostics and playing](#diagnostics-and-playing)
- [Helpers in `lib/`](#helpers-in-lib)
- [The patcher debugging loop](#the-patcher-debugging-loop)

## Build everything

| Script | Purpose | Status |
|---|---|---|
| `build-all.sh` | Builds everything in order: `build-local.sh [all\|x64\|arm]` (both payloads and `FineWine Patcher.app`), then `finewine-app/scripts/build-app.sh` (`FineWine.app`). `SKIP_PATCHER=1` or `SKIP_FINEWINE=1` builds one half; `ARM_MODE` is passed on to `build-local.sh`. | Working |
| `build-local.sh` | One-stop local build of `FineWine Patcher.app`: `build-local.sh [all\|x64\|arm]` builds the x64 Wine modules and MoltenVK, the arm64 MoltenVK and the ARM payload (or just one side), assembles the app and verifies it. Stages whose output is up to date are skipped; `ARM_MODE=stock` copies CrossOver ARM's own modules instead. | Working |
| `build-finewine.sh` | One-stop build of FineWine only (see [below](#finewine-runtime-and-app)). | Working |

## FineWine Patcher (CrossOver)

| Script | Stage | Purpose | Status |
|---|---|---|---|
| `fetch-dwproton-patches.sh` | patches | Pulls the Endfield-relevant dw-proton patch set into `../patches/x64/stage2-dwproton/`. | Working |
| `build-wine.sh` | build | Builds a **64-bit-only** CrossOver 26.3 Wine from source (standard toolchain, no `win32on64`/`cx-llvm`). `deps\|fetch\|apply\|configure\|build\|all`. Its `build` step ends with `lib/check-macos-compat.sh` against macOS 15.0. | Working |
| `build-wine-arm.sh` | build | Builds the ARM (aarch64, no Rosetta) payload for the patcher into `build/wine-arm-payload/`: `ntoskrnl.exe`, `rundll32.exe`, `wdfldr.sys`, the ARM64X `nsi.dll`, `fwalpha.dylib` and the arm64 MoltenVK. Kept separate from the x64 pipeline. Source: `ARM_SRC_DIR`, `ARM_SRC_TARBALL`, `CX_ARM_VER` or `ARM_WINE_TAG` (default `wine-11.21`). `deps\|fetch\|apply\|configure\|build\|payload\|check\|all`. Experimental. | Working |
| `build-moltenvk.sh` | build | Builds a patched x86_64 **MoltenVK** (`libMoltenVK.dylib`) from source into `build/moltenvk-out`. `fetch\|apply\|deps\|build\|all`. `MVK_ARCH=aarch64` builds the arm64 one for the ARM payload; `MVK_FLAVOR=finewine` builds the FineWine runtime's (arm64, plus `patches/moltenvk` for ray tracing) into `build/moltenvk-out-finewine` from source directories of its own. | Working |
| `package.sh` | package | Bundles `build/wine-out` + `build/moltenvk-out` into `dist/endfield-wine-modules` (+ tarball/checksums) for `apply-modules.sh` and the Patcher app. | Working |
| `apply-modules.sh` | install | Installs the packaged Wine modules **and** MoltenVK into a copy of CrossOver (`CrossOver_Endfield_Patch.app`). `GPTK=` adds D3DMetal from Apple's Game Porting Toolkit; `FORCE=1` applies modules built for another CrossOver version. | Working |
| `swap-into-crossover.sh` | install | Builds `/Applications/CrossOver_Endfield_Patch.app` from `CrossOver.app` and `build/wine-build64`: swaps in the patched modules (+ optional GPTK4 D3DMetal from `GPTK_DIR`; MoltenVK is downloaded unless `SKIP_MVK=1`), re-seals and verifies. `--help` lists every option; `--mod-chain` points an EFMI mod setup at the patched app's D3D11 backend. | Working |
| `create-bottle.sh` | setup | Creates the `Arknights Endfield` bottle (Windows 11 64-bit, D3DMetal + DLSS + MSync), or re-applies those settings with `UPDATE=1`. | Working |
| `notproton-register.sh` | steam | Registers the FineWine-patched CrossOver as a NotProton runner for Steam Play on macOS. See [../docs/notproton.md](../docs/notproton.md). | Working |

## FineWine runtime and app

FineWine's runtime and app need macOS 26 or later (`MACOS_MIN="26.0"` in `build-finewine-runtime.sh` and `build-finewine-deps.sh`; `.macOS(.v26)` in `finewine-app/Package.swift`).

| Script | Purpose | Status |
|---|---|---|
| `build-finewine.sh` | One-stop build of FineWine only, in this order: the FineWine MoltenVK, llvm-mingw, the Wine runtime from a fresh source tree (with the Steam bridge), FEX, DXMT, DXVK's Direct3D 9, mtld3d, GLDirect, KosmicKrisp with vkd3d-proton, the runtime checks, the runtime archive, then `FineWine.app`. `build-finewine.sh [all\|runtime\|app]`; `SKIP_TESTS=1`, `SKIP_ARCHIVE=1`. KosmicKrisp and vkd3d-proton are built when the Mac can build them (macOS 26 or later, Homebrew's LLVM at the locked major version) and left out with a note otherwise; `KOSMICKRISP=1` makes that an error (CI's release, beta and nightly builds use it), `KOSMICKRISP=try` also turns a failed build into a note, `KOSMICKRISP=0` never builds them. Does not touch the patcher. | Working |
| `build-finewine-deps.sh` | Builds the libraries FineWine's runtime bundles for macOS 26, arm64, into `build/finewine-deps`: GnuTLS with Nettle and GMP, FreeType, SDL2 (controllers only), GLib and GStreamer (playback through macOS's own decoders), and FFmpeg 6.1 with GStreamer's libav plugin and ASF demuxer for what macOS cannot decode (Windows Media, VP8/VP9, Opus, MPEG-4 Part 2, Indeo and Cinepak). Sources: CrossOver's source archive, GNU's Nettle 3.10 release (CrossOver's copy lacks Nettle's `Makefile.in`), libsdl.org and ffmpeg.org, all pinned in `finewine-sources.lock`. Homebrew's copies are built for the Mac they're installed on and won't load on older macOS. Each part has a marker, so only what is missing is built. Licences of every library, with `SOURCES.txt` naming each source archive and checksum, go to `share/licenses` (the runtime carries them in `share/finewine/licenses`). Run by `build-finewine.sh` before the runtime. About 25 minutes. | Working |
| `build-finewine-runtime.sh` | Builds FineWine's own Wine runtime from upstream Wine (`WINE_TAG` in `finewine-sources.lock`, now `wine-12.0-rc1`) plus `patches/ARM` and `patches/runtime` into `build/finewine-runtime` (about 40 minutes from scratch). `deps\|fetch\|apply\|configure\|build\|package\|archive\|all`. `package` adds FEX and DXMT when their builds exist, KosmicKrisp and vkd3d-proton when theirs do (`KOSMICKRISP=0` leaves those two out), the Steam bridge (`STEAM_BRIDGE=0` leaves it out), the helpers in `lib/` and the dialog answerer, Paradox dowser stand-in and Wine Mono below. It strips the runtime (856 MB against 1.7 GB), keeping the debug symbols in `build/finewine-runtime-symbols` for local debugging only. `archive` makes the release `.tar.xz` (about 93 MB) from the stripped runtime alone and refuses if any file still carries debug information. `package` ends with `lib/check-runtime-compat.sh` (macOS 26). Both `package` and `archive` fail when a Mac-side file still names a library or search path in Homebrew or the build folder. Add the result in FineWine under Settings > Add Runtime. | Working (see [`docs/project-information/20-finewine-runtime-spike.md`](../docs/project-information/20-finewine-runtime-spike.md) and [`54-wine-12-rebase.md`](../docs/project-information/54-wine-12-rebase.md)) |
| `build-fex.sh` | Builds FEX, the x64 emulator, for Windows ARM64EC (x64 programs) and WOW64 (32-bit programs) and installs them in the runtime as `xtajit64.dll` and `xtajit.dll`. `toolchain\|fetch\|apply\|build\|install\|all`. `toolchain` downloads the llvm-mingw compiler into `build/llvm-mingw` (checksum-pinned); the other Windows-side scripts use it. | Working |
| `build-dxmt.sh` | Builds DXMT (Direct3D 10 and 11 on Metal) as ARM64X, with its DLSS-to-MetalFX (`nvngx.dll`) and NVAPI modules, and installs it in the runtime. `llvm\|fetch\|apply\|build\|install\|all`. Applies `patches/dxmt`. Builds LLVM 15 from source once; needs an Xcode with the Metal toolchain. `install` signs `nvngx.dll` with a throwaway key (Homebrew osslsigncode) for Streamline; runtime patch 0099 lets the signature count only in a prefix that opts in. | Working |
| `build-dxvk.sh` | Builds DXVK's `d3d9.dll` (DXVK 1.10.3 from CrossOver's source archive, plus `patches/dxvk`) for 32-bit and 64-bit programs into `<runtime>/lib/dxvk`, and adds the `dxvk-d3d9` entry to `runtime.json`. Used by the prefix setting "Direct3D 9 and older on Vulkan". `fetch\|apply\|build\|install\|clean\|all`. Needs meson, ninja, glslangValidator and the llvm-mingw from `build-fex.sh toolchain`. | Working |
| `build-mtld3d.sh` | Installs **mtld3d** (Direct3D 9 straight to Metal) in the runtime: the release's DLLs, pinned in `finewine-sources.lock`, and `mtld3d.so` built from the release's commit with `patches/mtld3d` so 32-bit programs work too. `fetch\|build\|install\|clean\|all`. `build` needs Rust (Homebrew's, at least `MTLD3D_RUSTC_MIN`) and network access to github.com and crates.io; without a matching built `mtld3d.so`, `install` ships the release's, for 64-bit programs only. Run it after `build-finewine-runtime.sh`; `build-finewine.sh` calls it. | Working |
| `build-gldirect.sh` | Builds GLDirect 5 (OpenGL 1.x on Direct3D 9, 32-bit only) from the pinned commit plus `patches/gldirect` into `<runtime>/lib/gldirect`, and adds the `gldirect` entry to `runtime.json`. The app copies it beside a 32-bit OpenGL program when that program's GLDirect choice is on. `fetch\|source\|apply\|build\|install\|clean\|all`. | Working |
| `build-kosmickrisp.sh` | Builds **KosmicKrisp**, Mesa's Vulkan driver on Metal, as the runtime's second Vulkan driver (MoltenVK stays the default): Mesa at the commit pinned in `finewine-sources.lock` with `patches/kosmickrisp`, arm64, for macOS 26.0 and later, linked only to system libraries. `deps\|fetch\|apply\|configure\|build\|install\|runtime\|loadtest <dylib>\|host\|clean\|all`. Needs macOS 26 or later and Homebrew's llvm (the locked major version), zstd, meson, ninja, cmake and pkgconf; builds SPIRV-Tools and the SPIRV-LLVM-Translator from pinned sources itself. A full run takes about 3.5 minutes. `install` stages `build/kosmickrisp-script-out/lib/kosmickrisp`, checks it (libraries, minimum macOS, loads from another folder and creates a device; `KK_LOADTEST=light`, which `auto` picks when no GPU has Metal 4, stops after creating an instance) and, with `RUNTIME_DIR` set, copies it to `<runtime>/lib/kosmickrisp` and adds the `vulkan-kosmickrisp` entry to `runtime.json`; `runtime` does only that copy, from what was staged; `host` says whether this Mac can build it. A prefix uses it with `FINEWINE_VULKAN_DRIVER=kosmickrisp` (runtime patch 0095). | Working |
| `build-vkd3d-proton.sh` | Builds **vkd3d-proton** (Direct3D 12 on Vulkan, with Shader Model 6.5 and resource binding tier 3) as the runtime's second Direct3D 12, for prefixes on KosmicKrisp; it does not work on MoltenVK. The commit pinned in `finewine-sources.lock` with `patches/vkd3d-proton`, as ARM64X (one `d3d12.dll` and one `d3d12core.dll` for ARM64 and x64 programs; 32-bit programs keep Wine's vkd3d). `fetch\|apply\|build\|install\|clean\|all`. Needs meson, ninja, glslang, the llvm-mingw from `build-fex.sh toolchain`, and for `install` a Wine build tree and a packaged runtime (`RUNTIME_DIR`, default `build/finewine-runtime`). `install` puts the DLLs, marked as Wine builtins, in `<runtime>/lib/vkd3d-proton/aarch64-windows` and adds the `vkd3d-proton-d3d12` entry to `runtime.json`; a prefix uses them when that folder comes first on `WINEDLLPATH`. | Working |
| `build-steam-bridge.sh` | Builds the bridge between a Windows game and the Mac's Steam client: Valve's `lsteamclient` (from Proton, at the commit in `finewine-sources.lock`) and the `steam.exe` helper, into `<runtime>/lib/steam-bridge`. `fetch\|place\|build\|install\|all`. Built inside the runtime's Wine tree, so `build-finewine-runtime.sh` runs it for you. Sources and licences: [`../runtime-extras/steam-bridge/README.md`](../runtime-extras/steam-bridge/README.md). | Working |
| `build-dialog-answerer.sh` | `build-dialog-answerer.sh <runtime folder>`: builds `runtime-extras/dialog-answerer` for aarch64, x86_64 and i386 into `<runtime>/lib/finewine/dialog-answerer`. The app starts it beside games that GameFixes lists to answer their start-up questions. Needs llvm-mingw; left out without it. Run by `build-finewine-runtime.sh package`. | Working |
| `build-hang-snapshot.sh` | `build-hang-snapshot.sh <runtime folder>`: builds `runtime-extras/hang-snapshot` (x86_64) into `<runtime>/lib/finewine/hang-snapshot`. Needs llvm-mingw; left out without it. Run by `build-finewine-runtime.sh package`. | Working |
| `capture-hang.sh` | While a program is frozen: runs the hang snapshot in the prefix with a running Wine server (its runtime and sync mode) and saves a report on the Desktop naming the x64 code each thread is in. `--prefix`, `--process`, `--samples`, `--interval`, `--out`. See [58](../docs/project-information/58-hang-snapshot.md). | Working |
| `build-paradox-dowser.sh` | `build-paradox-dowser.sh <runtime folder>`: builds FineWine's ARM64 stand-in for a Paradox launcher's `dowser.exe` (`runtime-extras/paradox-dowser`), which cannot load on macOS ARM64. Needs llvm-mingw; left out without it. Run by `build-finewine-runtime.sh package`. | Working |
| `build-wine-mono.sh` | `build-wine-mono.sh <runtime folder>`: puts Wine Mono (Wine's .NET Framework; version and checksum in `finewine-sources.lock`) into `<runtime>/share/wine/mono`, so prefixes need no download. Run by `build-finewine-runtime.sh package`. | Working |

## Tests and benchmarks

| Script | Purpose | Status |
|---|---|---|
| `test-finewine-runtime.sh` | Smoke-tests a built runtime in throwaway prefixes: prefix creation, a console program, generated code, x18 repair, x64 programs under FEX, a Vulkan device and Direct3D 12 through MoltenVK (ARM64 and x64, with and without DXMT selected), Vulkan ray queries and ray tracing pipelines, DLSS for Direct3D 12 and Vulkan as MetalFX (super resolution and frame generation), the GPU ids each layer reports, Direct3D 11 through DXMT, the DLSS entry points, and MSync. It also checks that programs are told about the Apple GPU. With KosmicKrisp in the runtime, on macOS 26 or later, and in a prefix of its own: a Vulkan device and a window through KosmicKrisp (also with a smaller render size), the fallback to MoltenVK when the driver cannot be loaded, and Direct3D 12 through Wine's vkd3d on it; with vkd3d-proton in the runtime as well: Shader Model 6.5 and resource binding tier 3 offered, the Direct3D 12 render and swap chain test behind Wine's DXGI and behind DXMT's, and Shader Model 6 shaders drawn and computed. Each check is skipped with a line that says why when the runtime lacks the part. Test programs are in `tests/runtime/`. Some checks show a small window for a few seconds. | Working |
| `test-moltenvk-raytracing.sh` | Runs three tests natively against a MoltenVK build (default `build/moltenvk-out-finewine`): `tests/moltenvk/raytracing.c` (acceleration structures, ray queries, host builds, serialization), `tests/moltenvk/rtpipeline.c` (a ray tracing pipeline with all six shader stages) and `tests/moltenvk/metalfx.c` (MetalFX upscaling and frame generation, and the reported GPU ids). No Wine involved. Needs `glslangValidator`. `lib/compile-rt-shaders.sh` compiles the pipeline test's shaders into one header. | Working |
| `bench-finewine-runtime.sh` | Measures where the time goes: builds `tests/runtime/bench.c` (CPU, memory, atomics, Windows system calls and synchronisation) natively, for Rosetta, and as ARM64 and x64 Windows programs, plus the Direct3D 11 and 12 draw-call benchmarks, and prints one table. `WINEMSYNC=0` measures without MSync. Results and what was done about them are in [`docs/project-information/22-performance.md`](../docs/project-information/22-performance.md). | Working |

## Diagnostics and playing

| Script | Purpose | Status |
|---|---|---|
| `01-capture-failure.sh` | Launches Endfield via CrossOver with `CX_LOG` + `--wait-children`, collects logs + crash reports, and auto-classifies the failure (recognizes the stage-1 protector loop). `CX_APP=` picks the CrossOver app. | Working |
| `diagnose-vulkan.sh` | Runs Endfield through the patched CrossOver with the game's Vulkan renderer and MoltenVK logging, and captures the stderr CrossOver's GUI discards into `~/endfield-debug/diagnose-<timestamp>/`. `SHADER_DUMP=1` dumps SPIR-V and MSL per pipeline, `LOGLEVEL=4` turns on MoltenVK debug logging, `VALIDATION=1` adds Metal validation (very slow). | Working |
| `launch-endfield.sh` | Launches `Endfield.exe` directly through the patched app (adds `-force-d3d11`); optional Wine logging via `DEBUG=light` or `DEBUG=1`. Kept for reference: direct launches are not a supported way to use FineWine and can stop at a black window on recent game builds. | Unsupported |

## Helpers in `lib/`

| File | Purpose |
|---|---|
| `lib/sources-lock.sh` | Reads `finewine-sources.lock` (repository root), which pins every source the FineWine build downloads (Wine, FEX, DXMT and its LLVM 15, MoltenVK, mtld3d, Mesa for KosmicKrisp, vkd3d-proton, GLDirect, the Steam bridge, Wine Mono and the bundled libraries) to an exact commit or checksum, and the major versions of Homebrew's llvm, lld, bison and osslsigncode. The FineWine build scripts load it and stop when a fetch does not match; an environment variable overrides one entry, `FINEWINE_UNLOCKED=1` turns the checks into warnings. The patcher's builds do not use it. |
| `lib/check-macos-compat.sh` | `check-macos-compat.sh <oldest macOS> [--skip <folder>]... <files or folders>`: fails when a Mac binary is built for a newer macOS than the one given, or imports a system function newer than it that is not in `lib/macos-gated-apis.txt`. Run at the end of `build-wine.sh build` (macOS 15.0) and, through `lib/check-runtime-compat.sh`, of `build-finewine-runtime.sh package` (macOS 26.0). |
| `lib/check-runtime-compat.sh` | `check-runtime-compat.sh <runtime folder> [oldest macOS, default 26.0]`: the macOS check for a packaged runtime. Everything in `bin` and `lib` must run on the oldest macOS; `lib/kosmickrisp` is checked separately against macOS 26.0, and nothing outside that folder may be linked to the driver. Run by `build-finewine-runtime.sh package` and by `build-finewine.sh` once every part is installed. |
| `lib/macos-gated-apis.txt` | The system functions newer than the oldest supported macOS, each with the check it is used behind. Read by `lib/check-macos-compat.sh`. |
| `lib/stamp-sdk-version.sh` | `stamp-sdk-version.sh <binary> <oldest macOS>`: writes the SDK the app was really built with into its binary. SwiftPM records the deployment target there instead, and macOS draws an app whose binary names an SDK older than 26 without Liquid Glass. Run by both apps' `build-app.sh` before signing: FineWine (macOS 26 and later) and FineWine Patcher (macOS 15 and later). |
| `lib/make-game-loader.sh` | Makes `FineWine Game.app` beside Wine's loader: a copy of the loader in an app bundle whose Info.plist says it is a game, which macOS needs before it will turn Game Mode on. Run by `build-finewine-runtime.sh package`. |
| `lib/build-steam-helper.sh` | Builds `runtime-extras/steam-helper`, FineWine's stand-in for the Steam client, into a runtime (`share/finewine/steam/steam.exe`, x64). HoYoverse's games are started through it. Needs llvm-mingw; skipped without it. Run by `build-finewine-runtime.sh package`. |
| `lib/build-presence-helper.sh` | Builds `runtime-extras/presence-helper` into `<runtime>/lib/wine/aarch64-unix/finewine-presence`, which lets Discord find a Windows game by its file name (runtime patch 0039). Run by `build-finewine-runtime.sh package`. |
| `lib/build-notification-helper.sh` | Builds `FineWine Notifications.app` (`runtime-extras/notification-helper`), which posts Windows programs' balloon messages as macOS notifications (runtime patch 0108). Run by `build-finewine-runtime.sh package`. |
| `lib/build-ui.sh` | The terminal dashboard the patcher's build scripts draw (sourced by `build-wine.sh`, `build-moltenvk.sh`, `build-local.sh`, `package.sh` and the patcher's `build-app.sh`). `NO_UI=1` or a pipe prints plain output. |
| `lib/compile-rt-shaders.sh` | `compile-rt-shaders.sh <shader folder> <output header>`: compiles the ray tracing pipeline test's shaders into one C header. Used by `test-moltenvk-raytracing.sh`. |
| `lib/menu-helper.sh` | Stands in for CrossOver's Menu Helper inside the patched CrossOver copy. Installed by `apply-modules.sh` and `swap-into-crossover.sh`. |
| `lib/fex-pkg_resources.py` | A minimal `pkg_resources` stand-in for FEX's build scripts, which newer Pythons no longer ship. Used by `build-fex.sh`. |
| `lib/glib-pyshim/` | A `distutils` stand-in for GLib's build on newer Pythons. Used by `build-finewine-deps.sh`. |

## The patcher debugging loop

This is how the patcher's Wine was first brought up, and how to debug it on another macOS or CrossOver version:

```bash
scripts/01-capture-failure.sh                 # 1. baseline: capture the 0x6CD268 fault
scripts/build-wine.sh all                     # 2. build 64-bit CrossOver Wine into build/wine-build64
scripts/swap-into-crossover.sh                # 3. -> /Applications/CrossOver_Endfield_Patch.app (re-signed)
CX_APP=/Applications/CrossOver_Endfield_Patch.app scripts/01-capture-failure.sh   # 4. confirm parity vs stock
# 5. apply a stage-1 experiment (docs/project-information/12-stage1-protector-fault.md),
#    rebuild, re-swap, re-capture, compare the 0x6CD268 behaviour
```

`build-wine.sh` and `swap-into-crossover.sh` are verified working on the reference setup (Apple M4 Pro, macOS 27.0, CrossOver 26.3.0). The full story is in [../docs/project-information/13-working-solution.md](../docs/project-information/13-working-solution.md). On other macOS or CrossOver versions expect some iteration; the loop above is how to debug it.
