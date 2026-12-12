# Technical architecture: how the patched CrossOver runs Endfield

How the **patched CrossOver** (the FineWine Patcher path) gets **Arknights: Endfield** running on Apple Silicon: the Rosetta 2 bug fixes, the anti-cheat patch ports, the module swap into CrossOver, and the graphics pipeline. It's for readers who want to know what the patches do; to install, see [installation.md](installation.md).

> [!NOTE]
> The standalone **FineWine** app uses its own Wine runtime (ARM64EC with FEX, not Rosetta) and is described in the [project README](../README.md) and in notes 20 onward under [project-information/](project-information/README.md).

For the step-by-step engineering logs, see the [engineering notes index](project-information/README.md).

## 1. How it works (summary)

Arknights: Endfield was rated *"Installs, Will Not Run"* on macOS because three independent layers blocked it:

1. **The VMProtect / TenProtect ("tpshell") protector layer** (`EndfieldBase.dll`).
2. **ACE (Anti-Cheat Expert)** (`ACE-Base64.dll`, `ACE-Service64.exe`, and the kernel driver: `ACE-BASE.sys`, replaced by `ACE-CORE*.sys` in a late-2026 game update).
3. **The graphics translation pipeline** (Unity IL2CPP rendering through D3DMetal or DXMT, DirectX 11).

The solution combines:

- **two new Rosetta 2 signal-handling fixes**;
- a port of the Linux **dw-proton** anti-cheat patches, plus later patches for the ACE-CORE driver;
- an `LC_RPATH` correction for the dynamic linker;
- a swap of only the changed modules into a copy of CrossOver.

```mermaid
flowchart TD
    Game["Endfield.exe (Unity IL2CPP, 64-bit)"] --> Armor["Protector (VMProtect / TenProtect)"]
    Armor -->|"0F 1F multi-byte NOPs"| RosettaFix1["Rosetta fix 1: decode and skip NOP faults"]
    RosettaFix1 --> ACE["ACE anti-cheat (kernel driver)"]
    ACE -->|"mov cr3 privileged probe"| RosettaFix2["Rosetta fix 2: deliver EXCEPTION_PRIV_INSTRUCTION"]
    Armor -->|"KiUser*Dispatcher hooking (tpshell)"| Spoof["kernel32.dll int3 dispatcher spoof"]
    ACE -->|"Kernel routines"| Ntoskrnl["ntoskrnl.exe: em-backports + ace-core patches"]
    ACE -->|"Timing checks"| QPC["ntdll.so: NtDelayExecution relative wait via QPC"]
    Game --> Unity["Unity engine renderer"]
    Unity -->|"DirectX 11 (-force-d3d11)"| DXMT["DXMT (D3D11 → Metal)"]
    DXMT --> Metal["Apple Silicon GPU (Metal 3 / 4)"]
```

## 2. The novel discoveries: Rosetta 2 bug fixes

Both fixes are in `dlls/ntdll/unix/signal_x86_64.c`, Wine's x86_64 Unix signal handler (`patches/x64/stage1-macos/0001-macos-rosetta-signal-fixes-nop-and-privinstr.patch`). They work around how Apple's **Rosetta 2** raises CPU exceptions for some x86_64 instructions.

### Bug 1: Rosetta faults on a multi-byte NOP (`0F 1F`)

| | |
|---|---|
| **Problem** | VMProtect emits multi-byte `0F 1F` NOPs by the hundreds of thousands (e.g. `0F 1F C1` = `nop ecx`). On x86 hardware they are valid no-ops. Under Rosetta 2, some forms raise an illegal-instruction fault, which Wine's SEH handling turns into an endless recursive fault loop ("collided unwind") and a stack overflow before the game even loads. |
| **Fix** | On an illegal-instruction fault at a `0F 1F /0` NOP, decode the instruction length (prefixes, ModRM, SIB, displacement) and move `RIP` past it. `LOCK`-prefixed, reserved `/reg` and incomplete encodings still fault. |
| **Result** | The VMProtect-protected code runs without crashing. |

### Bug 2: Rosetta mis-classifies privileged instructions (`mov reg, cr3`)

| | |
|---|---|
| **Problem** | The ACE kernel driver reads the `CR3` control register (`mov rbx, cr3`) as an anti-VM probe. On real x86 hardware (and under Wine on Linux) this raises a General Protection Fault (`#GP`) in user space, which Wine turns into `EXCEPTION_PRIV_INSTRUCTION`; ACE's SEH handler catches that and continues. Under Rosetta 2 the instruction raises an *invalid opcode* fault instead, so Wine delivered `EXCEPTION_ILLEGAL_INSTRUCTION`. ACE got the wrong exception code, failed its check, and aborted with **"driver error 13"**. |
| **Fix** | In the illegal-instruction path, before defaulting to `EXCEPTION_ILLEGAL_INSTRUCTION`, check the faulting instruction with Wine's `is_privileged_instr()`. If it's privileged, deliver `EXCEPTION_PRIV_INSTRUCTION`, as on Linux. |
| **Result** | ACE's anti-VM check passes. |

## 3. The anti-cheat port (from Linux dw-proton)

Linux's [dw-proton (Dawn Winery)](https://dawn.wine/) solved running ACE under Proton. These patches are ported to CrossOver 26.3's Wine (`patches/x64/stage2-dwproton/`):

1. **`ntoskrnl.exe` backports (`em-backports`, 17 patches: 15 routines plus 2 fixups).** ACE's kernel driver expects standard NT kernel exports. Implementations and stubs for the missing ones:
   - Guarded mutex primitives: `KeAcquireGuardedMutex`, `KeReleaseGuardedMutex`
   - Process and session metadata: `PsGetProcessSessionId`, `PsGetProcessCreateTimeQuadPart`, `PsGetThreadProcess`, `PsGetProcessImageFileName`, `SeLocateProcessImageName`
   - Token and security: `PsReferencePrimaryToken`
   - Bug-check callbacks: `KeRegisterBugCheckCallback`, `KeRegisterBugCheckReasonCallback`, `KeDeregisterBugCheckReasonCallback`
   - Memory and thread tracking: `MmGetVirtualForPhysical`, `MmGetPhysicalMemoryRanges`, `PsGetContextThread`, `KeCapturePersistentThreadState`
2. **ACE-CORE support (`ace-core`, 20 patches).** The late-2026 `ACE-CORE*.sys` driver needs more `ntoskrnl` functions, an `lsass.exe` stub started by `wineboot`, and a `wineserver` that allows token and directory kernel objects. See [14-ace-core-regression.md](project-information/14-ace-core-regression.md).
3. **`KiUser*Dispatcher` int3 spoof (`kernel32.dll`, `misc/0009` and `0010`).** **tpshell** (VMProtect/TenProtect in `EndfieldBase.dll`) hooks `KiUserApcDispatcher` and `KiUserCallbackDispatcher`. The patch makes `GetProcAddress` return an `int3` stub for these two names (only when needed), which satisfies the hook without exposing the real dispatchers. (Patch comment: `/* workaround for tpshell */`.)
4. **`NtDelayExecution` relative waits via QPC (`ntdll.so`, `misc/0011`).** ACE's timing checks are sensitive to sleep accuracy. A relative wait now computes its deadline from `NtQueryPerformanceCounter`, yields once, and sleeps until the counter reaches that deadline, instead of converting it against the system clock.

## 4. The module swap

Instead of rebuilding the whole CrossOver app (which bundles proprietary components, custom Clang builds and graphics runtimes), the project builds a **minimal 64-bit-only Wine** and swaps **only the modules the patches change**:

| Module | Location in CrossOver | Responsibility |
|---|---|---|
| `ntdll.so` | `lib/wine/x86_64-unix/` | Rosetta 2 signal fixes (NOP skip, privileged instructions), QPC timing |
| `kernel32.dll` | `lib/wine/x86_64-windows/` | `KiUser*Dispatcher` int3 spoof |
| `ntoskrnl.exe` | `lib/wine/x86_64-windows/` | NT kernel backports and ACE-CORE support |
| `lsass.exe` | `lib/wine/x86_64-windows/` | Stub ACE-CORE requires (stock CrossOver has none) |
| `wineboot.exe` | `lib/wine/x86_64-windows/` | Starts the `lsass.exe` stub at boot |
| `wineserver` | `bin/` and `CrossOver-Hosted Application/` | Allows ACE-CORE's kernel objects; protocol must match `ntdll.so` |
| `rundll32.exe` | `lib/wine/x86_64-windows/` | No visible helper window during bottle creation (WineHQ bug 59595) |
| `winemac.so`, `winemac.drv`, `dwmapi.dll` | `lib/wine/x86_64-unix/`, `lib/wine/x86_64-windows/` | Launcher window transparency and Dock icons |

All other libraries (graphics, audio, fonts, TLS) stay stock CodeWeavers binaries. The list matches `swap-into-crossover.sh` and the Patcher; see [installation.md](installation.md#3-deploy-into-crossover-manual) for the manual recipe.

### The `LC_RPATH` / `cxcompatdb.so` dependency

CrossOver's `ntdll.so` loads `cxcompatdb.so` at process start-up to configure the graphics backend (e.g. `CX_GRAPHICS_BACKEND=d3dmetal`). `cxcompatdb.so` depends on `@rpath/libgnutls.30.dylib` in `lib64/`.

dyld resolves that rpath through the calling binary, `ntdll.so`. A minimal build doesn't carry CrossOver's rpath, so `cxcompatdb.so` silently failed to load, the backend choice was lost, and DirectX device creation failed with `80004005`.

`swap-into-crossover.sh` and the Patcher (`PatcherEngine.swift`) add `@loader_path/../../../lib64` to `ntdll.so`'s `LC_RPATH` with `install_name_tool`, so D3DMetal initialises correctly.

## 5. Graphics translation pipeline

### Recommended configuration (October 2026)

| Setting | Value |
|---|---|
| **CrossOver backend** | `dxmt` (`CX_GRAPHICS_BACKEND=dxmt`) |
| **Launch flag** | `-force-d3d11` (the launcher's **Launch with DirectX 11**) |
| **GPTK4** | Optional; it upgrades the D3DMetal backend, not DXMT |
| **Upscaling** | **TAAU** or **AMD FSR3** on stock DXMT; **DLSS via MetalFX** with the NGX fix below |
| **Mods (EFMI)** | ✅ Loads and works |

> [!NOTE]
> The measurements in this section (120 fps, the RAM reduction) were taken on a patched copy that also had GPTK4 installed. GPTK4 replaces only the D3DMetal payload (`lib64/apple_gptk/`), which DXMT doesn't load, so it isn't needed for the DXMT path. To install it for D3DMetal, mount Apple's "Evaluation environment for Windows games" DMG and use the Patcher or `swap-into-crossover.sh` ([graphics-performance.md](graphics-performance.md#installing-gptk4-optional)).

```text
Endfield engine (DirectX 11, via -force-d3d11)
       │
       ▼
DXMT (CrossOver's D3D11-to-Metal translation layer)
       │ (thin, direct DX11 → Metal API mapping)
       ▼
Metal framework / Apple Silicon GPU
```

### Backend comparison

| Backend | Flag | Rendering | Mods (EFMI) | Performance | Notes |
|---|---|---|---|---|---|
| **DXMT** | `-force-d3d11` | ✅ Full 3D | ✅ Working | ⭐ Best | **Recommended.** Smooth and fast |
| **D3DMetal** | `-force-metal` | ✅ Full 3D | ✅ Working | 🔶 Slower | Works, but noticeably lower FPS than DXMT |
| **D3DMetal** | `-force-d3d11` | ✅ Full 3D | ✅ Working | 🔶 OK | Works, but DXMT outperforms it |
| **DXMT** | *(no flag)* | ⚠️ 2D only | ❌ N/A | N/A | Black/grey screen; no 3D rendering without the flag |
| **DXVK** | `-force-d3d11` | ⚠️ Partial | ❌ Fails | 🔴 Slow | Heavy shader-compilation stutter; EFMI won't load |
| **DirectX 12** | N/A | ❌ Broken | ❌ N/A | N/A | `Cannot load DXIL conversion library`: white screen |

### DLSS under DXMT: stock and patched builds

DXMT's `nvngx.dll` already implements DLSS upscaling through **MetalFX Temporal**. In CrossOver 26.3's bundled DXMT 0.80, Endfield hits a parameter-conversion bug: the game stores its input textures through `SetVoidPointer`, while `NVSDK_NGX_D3D11_EvaluateFeature` reads them back as `ID3D11Resource *`. The missing conversion in `castable()` makes that lookup fail, producing `NGX: missing evaluation parameter Color` and a black scene.

[3Shain/dxmt#235](https://github.com/3Shain/dxmt/pull/235) proposes the resource-pointer conversions, keeping the original pointer. It addresses [3Shain/dxmt#233](https://github.com/3Shain/dxmt/issues/233), reported by LANCYPANCY; windlandneko supplied the PR and an Endfield A/B gameplay test on DXMT 0.80. See [FineWine #48](https://github.com/stoicswe/Endfield_FineWine/issues/48) for the discussion and test details.

| DXMT build | What to use |
|---|---|
| **Stock CrossOver 26.3 / DXMT 0.80** | **TAAU** or **AMD FSR3**. The FineWine Patcher updates Wine and MoltenVK but keeps the source CrossOver's DXMT modules, so patching alone leaves this bug in place. |
| **DXMT with the NGX fix** | DLSS upscaling has been tested working in Endfield's D3D11 path. Turn on the bottle's **DLSS (MetalFX)** toggle (`DXMT_ENABLE_NVEXT=1`) and select DLSS in the game's graphics settings. |

For a stock installation, follow the upstream PR and CrossOver's release notes for when the fix is included. GPTK updates affect the separate D3DMetal backend; this DXMT fix belongs in `nvngx.dll`.

### Why DXMT + `-force-d3d11` wins

1. **Thinner translation layer:** DXMT maps D3D11 calls almost 1:1 to Metal, avoiding the heavier abstraction D3DMetal adds.
2. **Mod compatibility:** EFMI's 3DMigoto `d3d11.dll` wrapper chains through DXMT's D3D11 implementation, so the proxy → real-`d3d11` handoff works cleanly.
3. **Stable frame pacing:** no DXVK-style shader-compilation stutter, and frame times are consistent.
4. **Much lower memory use:** DXMT uses ~8–12 GB of RAM against D3DMetal's ~16 GB, up to a **50% reduction**, which makes the game viable on 16 GB machines.

### Measured performance (October 2026)

| Metric | D3DMetal (`-force-metal`) | DXMT (`-force-d3d11`) |
|---|---|---|
| **RAM use** | ~16 GB | ~8–12 GB (fluctuates) |
| **Max-settings FPS** | Playable but lower | **120 fps** |
| **Shader stutters** | Occasional | Occasional (less frequent) |
| **Upscaling** | DLSS via MetalFX | TAAU / FSR3; DLSS via MetalFX with the NGX fix |
| **Mod support** | ✅ | ✅ |
| **CPU cores used** | ~4 cores | ~4 cores |

> [!NOTE]
> Occasional shader-compilation stutters can occur the first time new effects or areas appear. They become rarer as the shader cache warms up.

> [!TIP]
> **Mod pre-loading:** EFMI/3DMigoto character mods (e.g. costume swaps) need their shader overrides "triggered" by viewing the character or scene once. On that first encounter you'll see a brief flash of broken or shiny textures while the replacement compiles; after that the mod renders correctly for the rest of the session.

### Other backend notes

- **Vulkan:** renders through MoltenVK **1.4.2+** (see [KhronosGroup/MoltenVK#2722](https://github.com/KhronosGroup/MoltenVK/pull/2722)). CrossOver's bundled MoltenVK 1.2.10 has a swapchain-recreation bug that leaves the window black after an FPS change. `swap-into-crossover.sh` installs stock 1.4.2 by default, and the Patcher ships this repo's patched 1.4.2. Details: [graphics-performance.md](graphics-performance.md#the-vulkan-renderer).
- **DXVK:** workable in theory, but shader compilation is extremely slow and EFMI injection fails on this path. Not recommended.

## 6. Deep-dive references

The engineering notes behind this page (all in [project-information/](project-information/README.md)):

- [01 — ACE anti-cheat and Endfield analysis](project-information/01-ace-anticheat-and-endfield.md)
- [02 — dw-proton ACE patches inventory](project-information/02-dwproton-ace-patches.md)
- [03 — CrossOver Wine architecture on macOS](project-information/03-crossover-wine-architecture.md)
- [04 — Building CrossOver Wine from source](project-information/04-building-crossover-wine.md)
- [05 — Swapping modules into CrossOver](project-information/05-swapping-into-crossover.md)
- [06 — Graphics and GPTK overview](project-information/06-graphics-and-gptk.md)
- [07 — Rosetta 2 and Windows spoofing](project-information/07-rosetta-and-windows-spoofing.md)
- [10 — Milestone 1 diagnostic results](project-information/10-milestone-1-results.md)
- [11 — Linux vs macOS execution comparison](project-information/11-linux-vs-macos-comparison.md)
- [12 — Stage 1 protector fault investigation](project-information/12-stage1-protector-fault.md)
- [13 — The working solution (milestones 2 & 3)](project-information/13-working-solution.md)
- [14 — ACE-CORE regression](project-information/14-ace-core-regression.md)

## See also

- [installation.md](installation.md): building and installing the patched CrossOver.
- [graphics-performance.md](graphics-performance.md): choosing a renderer and backend, GPTK4.
- [performance.md](performance.md) and [14-performance-on-16gb-macs.md](14-performance-on-16gb-macs.md): measured performance.
- [patches/README.md](../patches/README.md): every patch and what it does.
