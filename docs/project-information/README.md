# Endfield_FineWine documentation

**Arknights: Endfield** runs on Apple Silicon macOS under a custom-patched CrossOver Wine — past the VMProtect/TenProtect protector, past the **ACE (Anti-Cheat Expert)** anti-cheat, rendering through Apple's **D3DMetal**, into the login screen and gameplay. This folder holds the **user guides** and the **full engineering write-up** of how the fix was found. The [README](../README.md) is only the quick start — the details live here (and in the project wiki generated from these pages).

**Status (2026-09-23): ✅ working.** Verified on an Apple M4 Pro (24 GB, macOS 27.0, CrossOver 26.3.0), on M3 / macOS 26.5, and on a base M4 with 16 GB (playable, memory-limited — see [14](14-performance-on-16gb-macs.md)).

## User guides — start here to get the game running

| Doc | What it covers |
|---|---|
| [installation.md](installation.md) | Full requirements, building the patched Wine, deploying it into CrossOver (scripted + manual), creating the bottle, installing the game, running it, debug logging. |
| [graphics-performance.md](graphics-performance.md) | The DirectX-11 rule, backend selection (D3DMetal/DXMT/DXVK), and the optional GPTK4 upgrade. |
| [troubleshooting.md](troubleshooting.md) | Common failures and fixes (damaged bundle, white screen, error 1114, …). |
| [14-performance-on-16gb-macs.md](14-performance-on-16gb-macs.md) | Measured memory/CPU/GPU behaviour on a 16 GB M4, the memory-pressure freeze, settings that play well. |

## How it works — the solution

| Doc | What it covers |
|---|---|
| [13-working-solution.md](13-working-solution.md) | ✅ **Start here.** The two Rosetta fixes, the full patch set, the deploy, and the graphics/rpath lessons learned after it worked. |
| [14-ace-core-regression.md](14-ace-core-regression.md) | **Root cause found (Oct 2026).** The new `ACE-CORE*.sys` driver bugchecked (`0x65636157`) on the `DriverInit` return address not being a kernel address, and required a running `lsass.exe`. Analysis, prior art, and the **downstream fix to port** (mary-ext's `dwproton/0004` + `macos/0007`). |
| [15-launcher-qtwebengine-crash.md](15-launcher-qtwebengine-crash.md) | ⚠️ **UNRESOLVED.** The Gryphline launcher's Chromium renderer (`QtWebEngineProcess.exe`) crashes under Wine (`0xe0000008`). Instrumented Wine syscalls show **no failing call** → not a targeted patch. Workaround: start `Launcher.exe` through the `wine` command. |
| [16-launcher-black-margin.md](16-launcher-black-margin.md) | ✅ **Fixed.** The black margin around the Gryphline launcher, why dwproton's `winex11` patch doesn't port, the `winemac` alpha patch (`stage1-macos/0009`) on x64, and the runtime library injected into CrossOver ARM's `winemac.so`, with measurements and testing notes. |
| [17-arm-logo-freeze.md](17-arm-logo-freeze.md) | ✅ **Fixed for the logo freeze**: ARM64EC stack walks hit a junk pc until Wine killed the main thread. ACE on ARM is still open. |
| [18-d3dmetal-glue-mismatch.md](18-d3dmetal-glue-mismatch.md) | ✅ **Fixed.** The CN launcher crash: D3DMetal 4.0b3's framework over CrossOver's 3.0 DLLs, how it was traced to `D3D10CreateBlob`, the patcher's install, refusal and repair, the unreproduced OpenGL dialog, and the log-collection command. |
| [19-arm-wine-11.21.md](19-arm-wine-11.21.md) | 🔄 **Ported; game loads into the world on Vulkan, ACE still open.** CrossOver ARM preview 20261111 is on Wine 11.21: how to read a build's base, why the modules must match it (renumbered wineserver requests), the patch port, the per-build ntdll fix, the world-load crash (ARM64EC `RtlWalkFrameChain` missing its `!func` check, fixed with a 16-byte cave), and a relay trace of where `ACE-Service64` decides to stop. |
| [37-kosmickrisp-and-vkd3d-proton.md](37-kosmickrisp-and-vkd3d-proton.md) | 🔄 **In progress.** FineWine's runtime gets a second Vulkan driver, KosmicKrisp (macOS 26 and later), and a second Direct3D 12, vkd3d-proton, for games that need Shader Model 6.5 and resource binding tier 3 (Control Resonant): why, the decisions, what was measured, the patches, the phased plan. MoltenVK and Wine's vkd3d stay the defaults. |
| [38-shader-compilation-overlay.md](38-shader-compilation-overlay.md) | ✅ **Built (2026-11-30).** A Liquid Glass capsule, "Compiling shaders… N", over a program's window while DXMT, mtld3d, MoltenVK or KosmicKrisp compile Metal shaders; always on, no setting. How the counter, the wake and the panel work, what counts, what to expect, the tests, what is not verified. |
| [47-mac-folder-privacy.md](47-mac-folder-privacy.md) | ✅ **Built, untested in the app by hand (2026-12-04).** macOS privacy for the Mac folders prefixes link to: explanation texts in Info.plist, FineWine asks before a game starts, choices after a refusal (Privacy Settings or keep the folder in the prefix), runtime patch 0118 reports refusals (also for Steam starts), per-prefix "Windows folders" setting. |
| [48-proton-update-2026-12.md](48-proton-update-2026-12.md) | ✅ **Built and checked with runtime tests, untried with games (2026-12-04).** Proton's fixes brought up to Valve's December 2026 branches: DEATH STRANDING 2 GetConnectivity throttle (runtime 0119), Chromium command-line table, H.264 decoder cases, WINE_IGNORE_STARTUP_SHOW_WINDOW, Steam library root, spatial audio, 8-bit palette (0120-0125), three GameFixes entries; what was left out and why. |
| [49-game-files.md](49-game-files.md) | ✅ **Built, untested in the app by hand (2026-12-05).** New prefixes keep Documents inside the prefix; older ones opt in and copy chosen folders from the Mac's Documents (copy only); Game Files tab lists games' files and edits INI/CFG/JSON/XML settings in place with backups. |
| [51-kosmickrisp-mesa-update-2026-12.md](51-kosmickrisp-mesa-update-2026-12.md) | ✅ **Built and installed in build/finewine-runtime, untried with games (2026-12-07).** KosmicKrisp moved from Mesa 681b4df to main 71b1ea6; all 48 patches apply unchanged; upstream's VK_KHR_portability_subset removal changes nothing (KK never advertised it, no loader on FineWine's path). |
| [50-re-engine.md](50-re-engine.md) | ✅ **Built and installed; verified with PRAGMATA (2026-12-07).** RE Engine games on KosmicKrisp: without tiled resources tier 2, vkd3d-proton (patch 0013) keeps the engine's transient buffer aliasing off, found by code shape, so the per-frame alias table is never read empty; and without tiled resources every reserved resource is a committed one (patch 0014). Research notes on RE Engine outside Windows. |
| [52-proton-11.0-3-update.md](52-proton-11.0-3-update.md) | ✅ **Built and installed, untried with games or a signed-in Steam (2026-12-07).** Proton 11.0-3 and Valve's branches of 2026-12-07: Steam bridge moved to Valve's lsteamclient of experimental_11.0 (path, URL, matchmaking and P2P signaling fixes), Lucida Console as a Mac monospaced font (runtime 0129); what is already in FineWine or comes with Wine 12. |
| [53-fex-2612-update.md](53-fex-2612-update.md) | ✅ **Built and installed, runtime tests pass, untried with games (2026-12-07).** FEX moved to release FEX-2612: patches 0003/0011 reworked (32-bit AVX2 gathers through the 4 GB window), new 0017 (FEX-2612 read CTR_EL0, which macOS traps: every x64 program died at start), build check for it; Proton 11.0-3's FEX disk cache and Steam build mode not taken, with reasons. |
| [54-wine-12-rebase.md](54-wine-12-rebase.md) | 🔄 **Built, uncommitted (2026-12-07).** FineWine's runtime moved from Wine 11.21 to 12.0-rc1: how the 140 patches came across, the three dropped (upstream) and three reworked, Wine 12 compile fixes, driver version 112 → 113, why upstream's own macOS ARM64 support stays compiled out. |
| [55-native-mac-ui-by-default.md](55-native-mac-ui-by-default.md) | 🔄 **Built, uncommitted (2026-12-07).** Wine's own UI as Mac UI by default (runtime 0130–0139): progress panels, confirmations, Mono/Gecko, crash, About and end-task alerts, the Mac system font for Wine's own dialogs and programs only, live controls and tooltips in Wine's programs, FineWine's icon instead of the wine glass; what stays classic and why; escape-hatch switches. |
| [56-runtime-releases-and-upgrades.md](56-runtime-releases-and-upgrades.md) | 🔄 **Built, uncommitted (2026-12-07).** FineWine runtimes published on their own (release/* beside the app, support/* alone via support.yml), unique runtime ids per release, downloads in Settings → Wine Runtimes, the old built-in runtime kept on an in-app update, and the per-prefix "use the newest runtime?" question with "Don't ask again". |
| [57-main-window-redesign.md](57-main-window-redesign.md) | 🔄 **Built, uncommitted (2026-12-07).** The main window from the user's mockup: Home with every program, a plain prefix sidebar (List/Grid pill, Filters and Settings only), a floating toolbar (Tools and Add New as Spotlight-style panels, Tags, section pill, expanding search), a Programs icon grid, Configuration as in System Settings, Finder-like Game Files. |
| [46-hdr.md](46-hdr.md) | ✅ **Built, untested in games (2026-12-04).** Washed-out HDR fixed on every swapchain path: DXMT no longer dims HDR frames (dxmt 0018), HDR10 metadata scale and default metadata in MoltenVK/KosmicKrisp (0009/0039), swapchain colour space in vkd3d-proton (0012), HDR swapchains in Wine's D3D12 DXGI and an HDR output (runtime 0116); CrossOver comparison, tests, what is not verified. |
| [45-scrolling.md](45-scrolling.md) | ✅ **Built, untested in games (2026-12-04).** Scrolling too far in Arknights: momentum dropped, one wheel click = one WHEEL_DELTA, trackpad travel added up into whole steps (runtime patch 0115); cause, CrossOver comparison, settings, what is not verified. |
| [44-live-mac-controls.md](44-live-mac-controls.md) | 🧪 **Built, experimental, off by default (2026-12-01).** Real AppKit buttons, check boxes, radio buttons, progress bars and sliders over the Win32 controls, display-only (runtime patch 0110): when a control stays drawn, how placement follows windows, the marquee fix, tests, what is not verified. |
| [43-dock-notifications-and-mac-dialogs.md](43-dock-notifications-and-mac-dialogs.md) | ✅ **Built (2026-12-01).** Taskbar progress and overlay badges on the Dock icon, balloons as notifications (runtime patch 0108); task dialogs, SHMessageBoxCheck, Help-button message boxes, colour and font panels as the Mac's (0109); switches, tests, what is not verified. |
| [42-mac-menus.md](42-mac-menus.md) | ✅ **Built (2026-12-01).** Pop-up menus as real NSMenus and window menu bars in the Mac menu bar (runtime patch 0107): what the program sees, what stays Wine's, how win32u and winemac work, switches, tests, what is not verified. |
| [41-mac-look-for-wine-windows.md](41-mac-look-for-wine-windows.md) | ✅ **Built (2026-12-01).** Message boxes as Mac alerts; buttons, check boxes, progress bars, scroll bars, sliders, text and combo boxes drawn by AppKit in light and dark (runtime patch 0103); how the driver, uxtheme, user32 and comctl32 parts work, the switches, the tests, what is not verified. |
| [40-sidebar-groups-and-tags.md](40-sidebar-groups-and-tags.md) | ✅ **Built (2026-11-30).** The manager window's sidebar grouped into Steam, Other and one group per user tag; collapsible and hideable groups, custom tags (tag manager, badges, Tags menus), where everything is stored, deleting tags, compatibility, what is not checked by hand. |
| [10-milestone-1-results.md](10-milestone-1-results.md) | The real failure signature captured on stock CrossOver (the stage-1 protector loop) — the observation everything else was gated on. |
| [11-linux-vs-macos-comparison.md](11-linux-vs-macos-comparison.md) | The Linux-vs-macOS log comparison: why the dw-proton patches were necessary-but-not-sufficient, and the macOS-specific stage-1 fault. |
| [12-stage1-protector-fault.md](12-stage1-protector-fault.md) | The stage-1 `EndfieldBase.dll` fault: hypotheses, experiments, root cause (Rosetta rejects a plain NOP). ✅ solved. |

## Subsystem research — engineering reference

| Doc | What it covers |
|---|---|
| [01-ace-anticheat-and-endfield.md](01-ace-anticheat-and-endfield.md) | What ACE is, how Endfield ships it, and what makes it launch under Wine. |
| [02-dwproton-ace-patches.md](02-dwproton-ace-patches.md) | Patch-level inventory of the dw-proton fix: exact files, functions, code shape. |
| [03-crossover-wine-architecture.md](03-crossover-wine-architecture.md) | CrossOver's Wine on macOS: `win32on64`, Rosetta 2, the arm64 transition, bundle layout. |
| [04-building-crossover-wine.md](04-building-crossover-wine.md) | Toolchain, dependencies, `./configure` flags, building CrossOver's Wine from source. |
| [05-swapping-into-crossover.md](05-swapping-into-crossover.md) | Getting a custom Wine into `CrossOver.app`: CXPatcher's mechanism, swapping, code-signing, SIP, quarantine. |
| [06-graphics-and-gptk.md](06-graphics-and-gptk.md) | GPTK4 / D3DMetal / DXMT / DXVK, Endfield's engine and renderers, backend keys. |
| [07-rosetta-and-windows-spoofing.md](07-rosetta-and-windows-spoofing.md) | Rosetta 2's detection surface and every Wine-hiding / OS-spoofing lever. |

## Project history — research-phase archive

Written during the research/planning phase; kept as the record of how the project was de-risked. Several claims are superseded by [13](13-working-solution.md).

| Doc | What it covers |
|---|---|
| [00-EXECUTIVE-SUMMARY.md](00-EXECUTIVE-SUMMARY.md) | The pre-work summary: the blocker, the Linux fix, the macOS obstacles, the go/no-go framework. ⚠️ Superseded — e.g. it says Unreal Engine 5; the engine is **Unity IL2CPP**. |
| [08-risks-unknowns-open-questions.md](08-risks-unknowns-open-questions.md) | The ranked risk register and the contradictions between sources (top risks since resolved). |
| [09-implementation-roadmap.md](09-implementation-roadmap.md) | The ordered, de-risking milestone plan with concrete commands (milestones 0–1 done; see 10/13 for the rest). |

## Reference

- [references.md](references.md) — consolidated, deduplicated source list.
- The other components (not in `docs/`, each with its own README): **[patches/](../patches/README.md)** — the Wine patch inventory + licensing (LGPL, dw-proton provenance) · **[scripts/](../scripts/README.md)** — the build/swap/bottle/launch/capture scripts · **[patcher-app/](../patcher-app/README.md)** — the FineWine Patcher.app GUI (SwiftPM) · **[.github/workflows/](../.github)** — Wine CI builds, nightly, and the wiki generator.

### Research sub-packages

| Sub-package | What it covers |
|---|---|
| [../mod-injection/](../mod-injection/README.md) | ⭐ **Modding research (2026-09-20):** how XXMI Launcher / EFMI loads mods, whether dwproton has patches for it (no), Wine's builtin-vs-native DLL loading and the upstream Wine 11.6 fix, CrossOver's four D3D11 backends, and a documentation-only experiment plan for getting EFMI working in the `Arknights Endfield` bottle. |

## Conventions used in these docs

- **Confidence** is tagged inline as `[confidence: high/medium/low]` on the claims where it matters.
- **⚠️ VERIFIER CAUTION** marks a place where the adversarial fact-check downgraded, corrected, or refuted the original research finding. Do not skip these — several are load-bearing.
- **macOS-specific unknowns** are called out explicitly, because nearly all primary evidence is from **Linux/Proton**, and Linux→macOS portability was the central risk of the project.
- Docs numbered `00`–`09` were written during the research/planning phase; `10`–`14` track implementation results. The unnumbered pages (`installation.md`, `graphics-performance.md`, `troubleshooting.md`) are the user-facing guides.