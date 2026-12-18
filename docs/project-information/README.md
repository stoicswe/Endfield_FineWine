# Engineering write-ups

The numbered notes record the work in the order it was done. They are a history: each note keeps what was found and decided at the time, and starts with a dated status note that says what has changed since.

- **00–09** — research and planning before any code: why ACE ran on Linux but not on macOS, and the plan to fix it.
- **10–19** — the patched CrossOver: the fixes that got Arknights: Endfield running, first on x64, then on the CrossOver ARM preview.
- **20–57** — FineWine, the standalone app and its own Wine runtime.

User guides are not here: see the [documentation index](../README.md).

## Contents

- [Status icons](#status-icons)
- [Research phase (00–09)](#research-phase-0009)
- [The patched CrossOver (10–19)](#the-patched-crossover-1019)
- [FineWine runtime (20–39)](#finewine-runtime-2039)
- [FineWine app and Mac integration (40–57)](#finewine-app-and-mac-integration-4057)
- [Reference](#reference)
- [Conventions](#conventions)

## Status icons

| Icon | Meaning |
|---|---|
| ✅ | Done: fixed, built or verified as the note says |
| 🔄 | Partly done, or still in progress |
| ⚠️ | Unresolved, or superseded by a later note |
| 🧪 | Built but experimental, off by default |
| 📜 | Historical: research or planning, kept as the record |

## Research phase (00–09)

Written before the fix existed. Several claims were later corrected; [13](13-working-solution.md) is the summary of what actually worked.

| Note | What it covers | Status |
|---|---|---|
| [00](00-EXECUTIVE-SUMMARY.md) | The pre-work summary: the blocker, the Linux fix, the macOS obstacles, the go/no-go plan. | ⚠️ Superseded. It says Unreal Engine 5; the engine is Unity IL2CPP. |
| [01](01-ace-anticheat-and-endfield.md) | What ACE is (driver plus user-mode parts) and the dw-proton patches that made Endfield launch on Linux. | 📜 `ACE-BASE.sys` was replaced by ACE-CORE in October 2026 (see 14). |
| [02](02-dwproton-ace-patches.md) | Patch-by-patch inventory of dw-proton's ACE patches. | ✅ Ported: `patches/x64/stage2-dwproton/`, `patches/ARM/stage2-dwproton/`. |
| [03](03-crossover-wine-architecture.md) | How CrossOver's Wine differs from upstream and Proton; the app bundle layout. | 📜 Still useful background for x64. |
| [04](04-building-crossover-wine.md) | Building CrossOver's Wine on Apple Silicon: a 64-bit-only build with the standard toolchain is enough. | ✅ What `scripts/build-wine.sh` does. |
| [05](05-swapping-into-crossover.md) | Getting a custom Wine into a copy of `CrossOver.app`: SIP, code signing, quarantine, bundle identifier, CXPatcher. | ✅ Current for the x64 patcher. |
| [06](06-graphics-and-gptk.md) | The macOS graphics backends mapped onto Endfield's renderers and CrossOver's bottle keys. | 📜 Current advice is in [graphics-performance.md](../graphics-performance.md). |
| [07](07-rosetta-and-windows-spoofing.md) | Rosetta 2 fingerprints and the Wine and OS spoofs that need no rebuild. | 📜 The real Rosetta problem was fault delivery (12). |
| [08](08-risks-unknowns-open-questions.md) | The risk register and open questions. | 📜 The top risks were resolved by 10 and 13. |
| [09](09-implementation-roadmap.md) | The milestone plan used to de-risk the port. | ✅ Completed (see 13). |

## The patched CrossOver (10–19)

| Note | What it covers | Status |
|---|---|---|
| [10](10-milestone-1-results.md) | First capture of the failure: an exception loop in the `EndfieldBase.dll` protector before ACE loads. | ✅ Fixed in 12 and 13. |
| [11](11-linux-vs-macos-comparison.md) | Linux ACE failures compared with the macOS-only fault; the two-stage model. | ✅ Both stages solved. |
| [12](12-stage1-protector-fault.md) | Tracing the protector fault to Rosetta faulting on a `0F 1F` NOP. | ✅ Solved. |
| [13](13-working-solution.md) | **Start here.** The two Rosetta signal fixes plus the dw-proton patches, swapped into CrossOver 26.3. | ✅ Working, and extended since. |
| [14](14-ace-core-regression.md) | The October 2026 ACE-CORE driver: the entry bug check, fixed by the `ace-core` series. | 🔄 Game playable; the "Tace" watchdog is still open. |
| [15](15-launcher-qtwebengine-crash.md) | The Gryphline launcher's Chromium renderer dies on CrossOver's GUI start path. | ⚠️ Unresolved; workaround is starting it through `wine --cx-app`. |
| [16](16-launcher-black-margin.md) | The black box around the launcher: `winemac`/`dwmapi` patches on x64, the `fwalpha.dylib` shim on ARM. | ✅ Fixed. |
| [17](17-arm-logo-freeze.md) | The ARM logo freeze, caused by a bad ARM64EC stack walk. | ✅ Fixed; ACE's drivers on ARM still open (19). |
| [18](18-d3dmetal-glue-mismatch.md) | The CN launcher crash: D3DMetal 4.0b3 over CrossOver's 3.0 DLLs; the patcher now installs matching DLLs. | ✅ Fixed; the OpenGL-context dialog is still unreproduced. |
| [19](19-arm-wine-11.21.md) | Porting `patches/ARM` to the CrossOver ARM preview on Wine 11.21: the world-load and adapter crashes, and ACE on ARM. | 🔄 Playable but experimental; ACE's drivers still don't start. |

## FineWine runtime (20–39)

| Note | What it covers | Status |
|---|---|---|
| [20](20-finewine-runtime-spike.md) | Wine on stock macOS ARM64: the x18 and low-memory workarounds, FEX, DXMT. | ✅ The runtime is now on Wine 12.0-rc1 and FEX-2612 (53, 54). |
| [21](21-metal4-and-ray-tracing.md) | Metal 4 assessment; MoltenVK ray queries and pipelines; DLSS as MetalFX. | 🔄 Done at test level; DXR not started; DLSS unproven in games. |
| [22](22-performance.md) | Microbenchmarks of FEX, Wine and D3D; MSync default, ARMv8.4 build, Game Mode loader, thread-stack fix. | ✅ Current. |
| [23](23-behaving-like-a-mac-game.md) | Full-screen Spaces, Game Mode, Metal HUD, force shut down, overlay Spaces. | 🔄 Built; most hand checks open. |
| [24](24-steam-stand-in-for-hoyoverse.md) | A `steam.exe` stand-in for HoYoverse games, plus Star Rail workarounds. | 🔄 Built, on by default; untested with games. |
| [25](25-32-bit-programs-and-installers.md) | 32-bit programs: the 4 GB window at 1 TB, FEX changes, the NSIS interpreter. | ✅ Works; 32-bit games barely tried. |
| [26](26-chinese-japanese-and-korean-text.md) | CJK fonts, DirectWrite fallback, the non-Unicode language setting. | 🔄 Built; real CJK programs untested. |
| [27](27-prefixes-on-external-drives.md) | Prefixes on external APFS/HFS drives, UUID tracking, the 1.5 GB check. | 🔄 Built and tested on disk images; real drives unchecked. |
| [28](28-moving-prefixes-and-snapshots.md) | Move To, clone and copy snapshots, recovery from interruptions. | 🔄 Built and tested on disk images; screens unchecked. |
| [29](29-performance-analysis.md) | Genshin (GPU-bound) and Endfield (memory runaway) measured. | ✅ Memory growth fixed (30). |
| [30](30-emulator-memory-on-macos.md) | Emulator memory on macOS: commit-on-use in FEX, zero pages, compact records. | ✅ Commit-on-use on; the other options off. |
| [31](31-direct3d-9-on-vulkan.md) | Direct3D 9 on Vulkan through DXVK. | 🧪 Built, off by default; Portal 2 loses the device loading a level. |
| [32](32-mac-file-panels.md) | The Mac's open and save panels for Windows file dialogs. | ✅ On by default; picking by hand untested. |
| [33](33-rewritten-code-and-16k-pages.md) | Stale JIT code on 16K pages (the HoYo launcher crash of issue 128), fixed in FEX. | ✅ Fixed and tested. |
| [34](34-proton-features.md) | What was taken from Proton: switches, GameFixes, single-game cases, SDL2, GStreamer media. | 🔄 Partly done. |
| [35](35-keys-with-a-chinese-input-method.md) | Game keys with a Chinese input method selected. | 🔄 Committed; not confirmed with a game. |
| [36](36-fixes-from-siliconium-and-macgamefix.md) | Fixes taken from Siliconium and MacGameFix: runtime, DXMT, DualSense, mtld3d, GLDirect, FFmpeg. | 🔄 Built and tested with test programs; not with games. |
| [37](37-kosmickrisp-and-vkd3d-proton.md) | KosmicKrisp beside MoltenVK, and vkd3d-proton beside vkd3d: the work log. | ✅ KosmicKrisp is the default for new prefixes on macOS 26; ray tracing not built. |
| [38](38-shader-compilation-overlay.md) | The "Compiling shaders…" capsule and progress bar while Metal compiles. | 🔄 Committed; not yet seen over a real game. |
| [39](39-steam-game-settings-exploration.md) | Exploring per-game `FINEWINE_*` settings controlled from Steam. | 🔄 Options A and B built; C and D not. |

## FineWine app and Mac integration (40–57)

| Note | What it covers | Status |
|---|---|---|
| [40](40-sidebar-groups-and-tags.md) | Tags and a grouped sidebar (Steam, Other, one group per tag). | ⚠️ Partly superseded by 57: groups became Filters. |
| [41](41-mac-look-for-wine-windows.md) | Message boxes as Mac alerts; Wine's controls drawn by AppKit. | ✅ On by default since 55. |
| [42](42-mac-menus.md) | Pop-up menus as NSMenus, menu bars in the Mac menu bar. | ✅ On by default since 55. |
| [43](43-dock-notifications-and-mac-dialogs.md) | Dock progress and badges, notifications, task dialogs, colour and font panels. | ✅ On by default since 55. |
| [44](44-live-mac-controls.md) | Live AppKit controls over Win32 controls. | 🧪 Off for programs; on in Wine's own programs since 55. |
| [45](45-scrolling.md) | Windows-sized wheel steps and no momentum (the Arknights over-scroll). | 🔄 Committed; not tried in the game. |
| [46](46-hdr.md) | HDR on EDR screens for every swapchain path. | 🔄 Committed; not tried in a game. |
| [47](47-mac-folder-privacy.md) | macOS privacy (TCC) for the Documents and Downloads folders prefixes link to. | ⚠️ Documents part superseded by 49. |
| [48](48-proton-update-2026-12.md) | Valve's fixes up to 2026-12-03: runtime patches and GameFixes entries. | 🔄 Committed; not tried with games. |
| [49](49-game-files.md) | Documents kept in the prefix; the Game Files tab and config editor. | ✅ Committed; layout updated by 57. |
| [50](50-re-engine.md) | RE Engine games on KosmicKrisp + vkd3d-proton. | ✅ Verified with PRAGMATA. |
| [51](51-kosmickrisp-mesa-update-2026-12.md) | KosmicKrisp moved to Mesa 71b1ea6; all patches unchanged. | ✅ Mesa has moved again since. |
| [52](52-proton-11.0-3-update.md) | Proton 11.0-3: Steam bridge on Valve's newer lsteamclient, Lucida Console. | 🔄 Committed; not tried with a signed-in Steam. |
| [53](53-fex-2612-update.md) | FEX moved to FEX-2612, including the CTR_EL0 trap fix. | 🔄 Committed; untried with games. |
| [54](54-wine-12-rebase.md) | The runtime moved from Wine 11.21 to 12.0-rc1. | ✅ Committed. |
| [55](55-native-mac-ui-by-default.md) | Wine's own UI uses native Mac components by default; toggles become escape hatches. | ✅ Committed. |
| [56](56-runtime-releases-and-upgrades.md) | Runtimes as release assets, downloads in Settings, per-prefix upgrades. | ✅ Committed. |
| [57](57-main-window-redesign.md) | The main window redesign: Home, plain sidebar, floating toolbar, Spotlight-style panels. | 🔄 Committed; hand checks open. |
| [58](58-hang-snapshot.md) | Hang snapshot: names the x64 code a frozen program's threads are in (Genshin world-entry freeze). | 🔄 Uncommitted; not yet run on the game. |
| [59](59-signing-and-notarization.md) | Developer ID signing of the whole bundle with the hardened runtime, notarization, CI secrets. | 🔄 Uncommitted; signing checked with an Apple Development certificate, notarization untested. |
| [60](60-about-and-licences.md) | Settings › About: build details, runtime components, and the licences of FineWine and every upstream, bundled offline. | 🔄 Uncommitted; unit-tested, not yet looked at on screen. |
| [61](61-steam-bridge-exit-thunks.md) | Issue 167: the Steam bridge's `steam.exe`, and nine of Wine's own modules, crashed on Microsoft's Visual C++ libraries (clang's missing ARM64EC exit thunks); runtime patch 0155. | 🔄 Bridge committed, 0155 uncommitted; tried in a scratch prefix, not through Steam. |

## Reference

- [references.md](references.md) — the consolidated sources for the research phase (00–14). Later notes cite their sources inline.
- [mod-injection/](../mod-injection/README.md) — research on loading XXMI / EFMI mods under Wine, and the patcher's Mod Framework (EFMI) support built from it.
- Components with their own READMEs: [patches/](../../patches/README.md), [scripts/](../../scripts/README.md), [patcher-app/](../../patcher-app/README.md), [finewine-app/](../../finewine-app/README.md).

## Conventions

- **Status notes.** Each note starts with a `Status (2026-12-10)` box saying what changed after it was written. The text below it is kept as it was.
- **Confidence** is tagged inline as `[confidence: high/medium/low]` where it matters (mostly 00–09).
- **⚠️ VERIFIER CAUTION** marks a place where a fact-check downgraded, corrected or refuted the original finding. Several are load-bearing.
- **macOS-specific unknowns** are called out explicitly in the research notes, because most of the early evidence came from Linux and Proton.
