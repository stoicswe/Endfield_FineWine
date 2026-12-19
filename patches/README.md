# patches/

Every patch this repository applies to someone else's source code. There are two consumers:

- **FineWine Patcher** (`patcher-app/`) patches a copy of CrossOver 26.3 for Arknights: Endfield.
  Its series are `x64/` (CrossOver 26.3's Wine 11.0 under Rosetta 2) and `ARM/` (public Wine
  11.21, for the CrossOver ARM preview). Full story:
  [docs/project-information/13-working-solution.md](../docs/project-information/13-working-solution.md).
- **FineWine** (`finewine-app/`) builds its own runtime from upstream sources pinned in
  [`finewine-sources.lock`](../finewine-sources.lock): Wine 12.0-rc1 (`runtime/` on top of
  `ARM/`), FEX-2612 (`fex/`), DXMT (`dxmt/`), DXVK's Direct3D 9 (`dxvk/`), GLDirect
  (`gldirect/`), mtld3d (`mtld3d/`), MoltenVK v1.4.2 (`moltenvk/` on top of `x64/moltenvk/`),
  KosmicKrisp from Mesa 27.0.0-devel (`kosmickrisp/`) and vkd3d-proton (`vkd3d-proton/`).

**Licensing.** Each patch is a change to another project and stays under that project's licence:
LGPL-2.1-or-later for the Wine, vkd3d-proton and DXMT series, Apache-2.0 for MoltenVK and
SPIRV-Cross, MIT for FEX and Mesa (KosmicKrisp), and the upstream project's own licence for the
rest. The repository's top-level [GPL-3.0 licence](../LICENSE) does not apply to this
directory. Details and authorship: [Licence and provenance](#licence-and-provenance).

## Contents

- [Series at a glance](#series-at-a-glance)
- [Licence and provenance](#licence-and-provenance)
- Patcher (CrossOver) series
  - [What the x64 series fixes](#what-the-x64-series-fixes)
  - [Applying the x64 series](#applying-the-x64-series)
  - [`x64/stage1-macos/`](#x64stage1-macos--macos-and-rosetta-2-fixes)
  - [`x64/stage2-dwproton/`](#x64stage2-dwproton--the-ported-dw-proton-anti-cheat-patches)
  - [`x64/moltenvk/`](#x64moltenvk--moltenvk-for-both-patcher-variants)
  - [`ARM/`](#arm--the-crossover-arm-series-on-wine-1121)
- FineWine runtime series
  - [`runtime/`](#runtime--finewines-own-wine-runtime) (Wine)
  - [`fex/`](#fex--the-x64-emulator) (FEX)
  - [`dxmt/`](#dxmt--direct3d-10-and-11-on-metal) (DXMT)
  - [`dxvk/`](#dxvk--dxvks-direct3d-9-for-the-finewine-runtime) (DXVK)
  - [`gldirect/`](#gldirect--gldirect-5-opengl-1x-on-direct3d-9) (GLDirect)
  - [`mtld3d/`](#mtld3d--mtld3ds-mac-side) (mtld3d)
  - [`moltenvk/`](#moltenvk--finewines-additions-to-moltenvk) (MoltenVK, FineWine flavour)
  - [`kosmickrisp/`](#kosmickrisp--kosmickrisp-the-runtimes-second-vulkan-driver) (Mesa)
  - [`vkd3d-proton/`](#vkd3d-proton--direct3d-12-on-kosmickrisp) (vkd3d-proton)
- [`spike-32bit/`](#spike-32bit--not-applied) (not applied)

## Series at a glance

| Folder | Patches | Applied to | Applied by | Used by |
|---|---|---|---|---|
| `x64/stage1-macos` | 13 | CrossOver 26.3 Wine source (Wine 11.0) | `scripts/build-wine.sh apply` | Patcher, x64 |
| `x64/stage2-dwproton` | 41 (`misc` 4, `em-backports` 17, `ace-core` 20) | same | same | Patcher, x64 |
| `x64/moltenvk` | 7 + 1 SPIRV-Cross | MoltenVK v1.4.2 | `scripts/build-moltenvk.sh` | Patcher (x64 and ARM payloads) and FineWine |
| `ARM` | 17 (`stage1-macos` 7, `stage2-dwproton/ace-core` 6, `misc` 4) + `winemac-shim/fwalpha.m` | Wine 11.21 | `scripts/build-wine-arm.sh apply` | Patcher, ARM; also the base of FineWine's runtime |
| `runtime` | 154 | Wine 12.0-rc1, after `ARM` | `scripts/build-finewine-runtime.sh apply` | FineWine |
| `fex` | 17 | FEX-2612 | `scripts/build-fex.sh` | FineWine |
| `dxmt` | 20 + meson cross file | DXMT (`DXMT_COMMIT`) | `scripts/build-dxmt.sh` | FineWine |
| `dxvk` | 3 | DXVK 1.10.3 from CrossOver's source archive | `scripts/build-dxvk.sh` | FineWine |
| `gldirect` | 1 | GLDirect (`GLDIRECT_COMMIT`) | `scripts/build-gldirect.sh` | FineWine |
| `mtld3d` | 3 | mtld3d v0.18.0 | `scripts/build-mtld3d.sh build` | FineWine |
| `moltenvk` | 10 + 1 SPIRV-Cross | MoltenVK v1.4.2, after `x64/moltenvk` | `MVK_FLAVOR=finewine scripts/build-moltenvk.sh` | FineWine |
| `kosmickrisp` | 48 | Mesa 27.0.0-devel (`MESA_COMMIT`) | `scripts/build-kosmickrisp.sh` | FineWine |
| `vkd3d-proton` | 14 | vkd3d-proton (`VKD3D_PROTON_COMMIT`) | `scripts/build-vkd3d-proton.sh` | FineWine |
| `spike-32bit` | 2 diffs | Wine 11.21 and FEX of 2026-11-20 | nothing | record only |

Names in capitals are the keys in `finewine-sources.lock`, which holds the exact commits.

## Licence and provenance

These patches modify **Wine** (https://www.winehq.org/), which is **LGPL-2.1-or-later**, and the
other projects named above. As derivative works, the Wine patches (`x64/stage1-macos`,
`x64/stage2-dwproton`, `ARM`, `runtime`, `spike-32bit/wine-32bit-window.diff`) are
**LGPL-2.1-or-later**. The project's top-level licence (GPL-3.0, which covers the apps,
`scripts/` and `docs/`) does **not** apply to this directory.

| Series | Licence | Upstream authorship carried |
|---|---|---|
| Wine series (`x64/stage1-macos`, `x64/stage2-dwproton`, `ARM`, `runtime`) | LGPL-2.1-or-later | `stage2-dwproton/*` retain upstream authorship (Etaash Mathamsetty, Ziia Shi / mkrsym1, NelloKudo and other dw-proton contributors); `ace-core` also carries patches by Mary (mary-ext), shxrrydw, Nello De Gregoris and Alexandre Julliard; `runtime` ports name Proton, MacGameFix and Siliconium where they come from |
| `x64/moltenvk`, `moltenvk` (and their `spirv-cross/`) | Apache-2.0, like MoltenVK and SPIRV-Cross | `x64/moltenvk` 0001-0006 and its SPIRV-Cross patch from mary-ext/crossover-wine-endfield |
| `fex` | MIT, like FEX | FineWine's own; local only (FEX does not accept AI-written code) |
| `dxmt` | LGPL-2.1-or-later, like DXMT | FineWine's own, `0020` contributed in pull request 144 |
| `dxvk` | as DXVK | FineWine's own |
| `gldirect` | MIT (Siliconium's patch) | Siliconium |
| `mtld3d` | Zlib, like mtld3d | FineWine's own |
| `kosmickrisp` | MIT, like Mesa | 0001-0003, 0006-0016, 0022-0023 from Mach9 (github.com/athei/mesa); the rest FineWine's own |
| `vkd3d-proton` | LGPL-2.1-or-later, like vkd3d-proton | 0001-0008 from Mach9 (github.com/athei/vkd3d-proton, Alexander Theißen); 0009-0014 FineWine's own |

This directory does not contain Wine or any other upstream project itself — only diffs to be
applied to source trees you fetch separately (the build scripts do that).

---

# Patcher (CrossOver) series

## What the x64 series fixes

```
STAGE 1  EndfieldBase.dll (VMProtect/TenProtect "tpshell") faults on a plain 0F 1F NOP that Rosetta 2
         wrongly rejects → execute-fault loop at 0x6CD268 → stack overflow.   FIXED (stage1-macos)
STAGE 2  ACE init: missing ntoskrnl exports + KiUser*Dispatcher detection + timing + a privileged
         CR3 read Rosetta mis-reports.                                        FIXED (dwproton + stage1-macos)
```

```
patches/x64/   the full series for CrossOver 26.3 (x86_64 Wine under Rosetta 2)
patches/ARM/   the series for the ARM variant, on public Wine 11.21
```

`patches/x64/moltenvk` serves both variants. Known residual: ACE also called
`ntoskrnl.exe.PsGetProcessExitStatus`, which dw-proton's maintainer found "not really related";
one background ACE thread used to abort on it. It is now implemented by `ace-core/0006`, so that
abort is gone.

## Applying the x64 series

All 53 Wine patches are unified diffs, applied with `git apply` in this order:
`em-backports/*` (numeric) → `misc/*` (numeric) → `ace-core/*` (numeric) → `stage1-macos/*`
(numeric). This is automated by [`../scripts/build-wine.sh apply`](../scripts/build-wine.sh).
Expect to rebase if CrossOver's Wine base changes (the dw-proton set targets the `b816be489`
snapshot; the latest lives baked into `dawn.wine/dawn-winery/wine-dwproton` branch `base`).
The MoltenVK series is applied separately by `scripts/build-moltenvk.sh`.

## `x64/stage1-macos/` — macOS and Rosetta 2 fixes

Original to this project (plus build and MSync fixes). Applied last.

| Patch | What it does | Origin / upstream |
|---|---|---|
| `0000` | lets the minimal (no-Vulkan) build compile | FineWine |
| `0001` | Rosetta 2: skip the `0F 1F` NOP; deliver `mov reg,cr3` as a privileged instruction | FineWine; cleared stage 1 and ACE "driver error 13" |
| `0004` | MSync: don't close the alert index on thread exit | FineWine fix to CrossOver's MSync |
| `0005` | MSync: correct WaitAll rollback | FineWine fix to CrossOver's MSync |
| `0006` | MSync server: one waiter node per thread | FineWine fix to CrossOver's MSync |
| `0007` | replace the stale `ntdll.so` symlink in the winetemp folder | FineWine fix to CW HACK 22144 |
| `0008` | rundll32's helper window is not visible | FineWine; WineHQ bug 59595, no fix upstream |
| `0009`, `0010` | no black margin around the Gryphline launcher (blur-behind windows) | FineWine; dw-proton fixes the same in `winex11` |
| `0011` | reuse client surfaces when a swapchain is recreated | backport of Wine 11.16 (Rémi Bernon) |
| `0012` | `pipe2()` only where macOS has it | FineWine |
| `0013` | the Dock gets a program's largest icon, drawn as a Mac app icon | FineWine (`runtime/0030` for CrossOver) |
| `0014` | Rosetta 2: retry a signal whose delivery faults at `_sigtramp` instead of killing the thread (`WINE_SIGTRAMP_RETRY=0` turns it off) | FineWine |

The two Rosetta fixes live in `dlls/ntdll/unix/signal_x86_64.c` (`segv_handler`, `TRAP_x86_PRIVINFLT`):

- `0001-macos-rosetta-signal-fixes-nop-and-privinstr.patch`
  - **`0F 1F` NOP skip** — Rosetta raises an illegal-instruction fault on the multi-byte NOP VMProtect emits pervasively; CrossOver's `handle_cet_nop` handled `0F 1E` but not `0F 1F`. We decode the NOP length and advance past it. *Cleared stage 1.* ([12-stage1-protector-fault.md](../docs/project-information/12-stage1-protector-fault.md))
  - **Privileged-instruction fix** — Rosetta reports `mov reg,cr3` (ACE-BASE.sys's anti-VM CR3 read) as invalid-opcode instead of `#GP`, so Wine handed ACE `EXCEPTION_ILLEGAL_INSTRUCTION` where Linux gives `EXCEPTION_PRIV_INSTRUCTION`; we call Wine's existing `is_privileged_instr()` on the Rosetta path and deliver the right code. *Cleared ACE "driver error 13."* ([13-working-solution.md](../docs/project-information/13-working-solution.md))
  - Contains an optional `CWC-ILLEGAL-INSTR` debug `ERR` line (harmless; remove for production).
- `0000-build-fix-win32u-vulkan-soname-fallback.patch` — lets the minimal (no-vulkan) build compile.
- `0004-ntdll-don-t-close-the-msync-alert-index-on-thread-exit.patch`, in `dlls/ntdll/unix/thread.c`:
  skips closing `alert_fd` on thread exit under MSync: it holds a shared-memory index owned by the server. Closing it can close another thread's wineserver pipe and cause Unity's "SuspendThread loop failed" error.
- `0005-msync-fix-waitall-rollback.patch`, in `dlls/ntdll/unix/msync.c`:
  when another thread wins an object partway through a WaitAll, the rollback now leaves recursively owned mutexes alone, restores abandoned mutexes as abandoned, and wakes waiters on every object it puts back. Test: `python3 tests/test-msync-waitall.py <wine-src>`.
- `0006-msync-server-one-waiter-node-per-thread.patch`, in `server/msync.c`:
  a multi-object wait that returns early (an object became available while the client spun) leaves its registration in the wineserver until the object is signaled. On a rarely signaled object, such as a quit event, every lost race added another node for the same thread: the node pool ran out, the server printed a warning on every allocation and grew by about 1 MB/s. `add_tid()` now skips a thread that is already on the list, so each object holds at most one node per thread, and the warning prints once. The client is unchanged. Test: `tests/fixtures/msync-wait-stress.c` (build and run instructions in the file).
- `0007-ntdll-replace-stale-ntdll-symlink-in-winetemp-dir.patch`, in `dlls/ntdll/unix/loader.c`:
  CW HACK 22144 re-execs each process through a link to the loader in `$TMPDIR/winetemp-<loader inode>-…/`, next to an `ntdll.so` symlink. The folder is keyed on the loader's inode, which survives renaming or moving the app, but the symlink was only created once, so after a rename every process fails with `could not load ntdll.so`. The symlink is now replaced atomically each time.
- `0008-rundll32-don-t-create-a-visible-window.patch`, in `programs/rundll32/rundll32.c`:
  rundll32's helper window was created with `WS_VISIBLE`. On macOS 26 (Tahoe) that makes
  winemac.drv foreground the process (`transformProcessToForeground`), whose activation
  callbacks re-post display-change events and the clipboard manager's 2 s timer
  (`CLIPBOARD_UPDATE_DELAY`), re-entering the `CreateWindowW` message pump — rundll32 never
  reaches `InstallHinfSection`, and bottle creation dies at
  `setup:error: 'rundll32 win11Install crossover.inf' failed` / hangs (WineHQ **bug 59595**,
  reported against prefix creation on macOS 26 in March 2026; no fix merged upstream as of
  Wine master, and CrossOver 26.3 still carries the `WS_VISIBLE` window). The window is only
  a message sink for the called entry point, so the patch keeps it hidden on every platform —
  which also stops rundll32 stealing focus during bottle creation. macOS 27 is unaffected
  either way (verified on a macOS 27.2 machine: bottle creation succeeds before and after the
  patch, ~14-17 s). This is why `rundll32.exe` is now part of the shipped module set
  (`build-wine.sh` MODULES, `package.sh`, `apply-modules.sh`, `swap-into-crossover.sh`, and
  the patcher's payload) and why it is ad-hoc signed like `wineserver` (an exec'd Mach-O).
- **`0009-winemac-composite-the-alpha-of-blur-behind-windows.patch`** and
  **`0010-dwmapi-mark-blur-behind-windows-for-the-mac-driver.patch`** — remove the black
  margin around the Gryphline launcher. The launcher is a rounded Qt window inside a transparent
  margin; it calls `DwmEnableBlurBehindWindow`, and on Windows DWM composites that alpha. dwproton
  fixes the same symptom in `winex11` (commit `50182fc3f58c`), which macOS doesn't use, so this is a
  separate `winemac` implementation. `0010` marks windows that request blur-behind with a window
  property and pokes the driver with a no-op `SetWindowPos`. For those windows only, `0009` keeps
  per-pixel alpha across `SetLayeredWindowAttributes`, makes the Metal view and layer non-opaque,
  and stops the window surface drawing behind the Metal view. No paths or executable names are
  checked, so the game stays opaque wherever it is installed (issue #87). See
  [16-launcher-black-margin.md](../docs/project-information/16-launcher-black-margin.md).
- **`0011-win32u-reuse-client-surfaces-on-swapchain-recreation.patch`** — backports Wine 11.16's
  client-surface lifetime fix to CrossOver 26.3's Wine 11.0 API. Reuses the macOS surface after
  Endfield recreates its swapchain, preventing DXMT's white/blank output after resolution,
  display-mode, V-Sync, or focus changes (issue #82).
  This is why `winemac.so` and `dwmapi.dll` are part of the shipped module set; `winemac.so`
  needs the same `lib64` rpath as `ntdll.so`.
- **`0012-ntdll-use-pipe2-only-where-macos-has-it.patch`** — `pipe2()` exists from macOS 27
  only, and the SDK declares it with no availability annotation, so modules built with the
  macOS 27 SDK called it unconditionally and crashed on macOS 26 and older at the first pipe
  (bottle creation failed at "'rundll32 win11Install crossover.inf' failed"). It is now a weak
  reference used only when present, with Wine's `pipe()` fallback otherwise. See
  `scripts/lib/macos-gated-apis.txt`.
- **`0013-winemac-the-dock-shows-a-program-s-largest-icon-drawn-as-a-mac-app-icon.patch`** —
  `runtime/0030` done for CrossOver's older Mac driver. Every size of a program's icon reaches the
  Dock (the bitmap sizes were read off a reused stack and lost). The program's own icon is read
  once per process, not on every new window; that replaces CrossOver's Helldivers 2 hack. A
  window's larger icon replaces it, but Wine's stand-in logo never does. Icons are drawn the way
  FineWine draws them (every size up to 1024 pixels, a shape sized by its visible part, small
  icons crisp) in place of CrossOver's mask, which stays as the fallback. `FINEWINE_MAC_ICONS=0`
  turns the drawing off. Ships `winemac.so` and its Windows half `winemac.drv`. x64 only: the
  ARM payload is built from upstream Wine, whose `winemac.drv` would not match CrossOver ARM's
  own `winemac.so`. The runtime's Chinese, Japanese and Korean font work (`runtime/0029`) is
  FineWine's only, by the user's decision.

## `x64/stage2-dwproton/` — the ported dw-proton anti-cheat patches

The Endfield-relevant subset of dw-proton's fix commit `b816be489`, from the
`dawn-winery/dwproton-mirror` (fetched by
[`../scripts/fetch-dwproton-patches.sh`](../scripts/fetch-dwproton-patches.sh)), plus `ace-core/`
for the newer ACE-CORE driver. Analysis:
[02-dwproton-ace-patches.md](../docs/project-information/02-dwproton-ace-patches.md).

### `misc/`

| Patch | What it does | Origin |
|---|---|---|
| `0008` | wintrust winex11/winewayland bypass. **macOS-irrelevant** (targets `winex11.drv`); applies cleanly, does nothing on `winemac.drv`; kept for completeness | dw-proton |
| `0009` | int3-stub `GetProcAddress` spoof of `KiUserApcDispatcher`/`KiUserCallbackDispatcher` (`/* workaround for tpshell */`; fired 2× in the working run) | dw-proton |
| `0010` | gates the int3 hack to `Endfield.exe` / `EM-Win64-Shipping.exe` | dw-proton |
| `0011` | `NtDelayExecution` relative wait via QueryPerformanceCounter (ACE is timing-sensitive) | dw-proton; in Wine since 12.0-rc1 |

### `em-backports/`

The `ntoskrnl.exe` functions ACE calls. `0010` (`PsGetProcessImageFileName`) is the exact
WineHQ-bug-59411 Linux blocker. All from dw-proton (some are backports of Etaash Mathamsetty's
older work); the ARM series drops them because Wine 11.21 has them.

| Patch | Function |
|---|---|
| `0001`, `0002` | `KeAcquireGuardedMutex`, `KeReleaseGuardedMutex` |
| `0003`, `0004`, `0005` | `PsGetProcessSessionId`, `PsGetProcessCreateTimeQuadPart`, `PsGetThreadProcess` |
| `0006`, `0007`, `0008` | stubs for `KeRegisterBugCheckCallback`, `KeRegisterBugCheckReasonCallback`, `KeDeregisterBugCheckReasonCallback` |
| `0009` | semi-stub for `MmGetVirtualForPhysical` |
| `0010`, `0011`, `0012`, `0013` | `PsGetProcessImageFileName`, `SeLocateProcessImageName`, `PsReferencePrimaryToken`, `PsGetContextThread` |
| `0014`, `0015` | fixups: `create_process_object` bugs, `SeLocateProcessImageName` |
| `0016` | stub for `KeCapturePersistentThreadState` |
| `0017` | `MmGetPhysicalMemoryRanges` |

### `ace-core/`

Support for the `ACE-CORE<version>.sys` anti-cheat driver that replaced `ACE-BASE.sys` in
October 2026 and made the game stop launching (`KeBugCheckEx 0x65636157`). Ported from the
downstream fork [`mary-ext/crossover-wine-endfield`](https://github.com/mary-ext/crossover-wine-endfield),
which solved it, then extended here. Full analysis:
[14-ace-core-regression.md](../docs/project-information/14-ace-core-regression.md).

| Patch | What it does | Origin |
|---|---|---|
| `0001` | the `ntoskrnl.exe` imports ACE-CORE needs and Wine lacks | mary-ext |
| `0002` | update the driver security cookie once relocation has happened | upstream Wine (Alexandre Julliard) |
| `0003` | **the bugcheck fix**: `DriverInit` called with bits 48–63 of the return address set | dw-proton `09a9cb034e` (mkrsym1) |
| `0004` | `MmCopyMemory` stub | dw-proton `593daa15ba` |
| `0005` | only the service name in `DriverExtension->ServiceKeyName` | dw-proton `4acd1acf8a` |
| `0006` | `PsGetProcessExitStatus` | mary-ext macos/0005 |
| `0007` | an `lsass.exe` stub started by `wineboot` | mary-ext macos/0007 |
| `0008`–`0014` | token and directory kernel objects, MDL/section views, remaining imports and stubs, upstream alignment, `PsGetContextThread` thunk | Nello De Gregoris, FineWine, shxrrydw |
| `0015` | real `ObRegisterCallbacks` | FineWine |
| `0016` | `IoThreadToProcess` | FineWine |
| `0017` | process/thread notify routines (experimental, tested negative) | FineWine |
| `0018` | cross-process Ob handle notifications | FineWine |
| `0019` | cross-process load-image notifications | FineWine |
| `0020` | a driver host's own handle opens are not reported to it | FineWine (untested with the game) |

- `0001` — the new `ntoskrnl.exe` imports CORE requests but Wine lacks: `PsGetCurrentThreadTeb`, `KeIpiGenericCall`, `KeTryToAcquireGuardedMutex`, `KeSetSystemGroupAffinityThread`, `KeRevertToUserGroupAffinityThread`, `KeGetProcessorNumberFromIndex`, `ObDereferenceObjectDeferDelete`, plus a `KeGetCurrentIrql` stub. (Necessary plumbing, **not** the bugcheck fix on its own.)
- `0002` — update the driver security cookie once relocation has happened.
- `0003` — **the bugcheck fix:** call `DriverInit` with bits 48–63 of the return address set (`0xFFFF800000000000`), so ACE-CORE's "called by the kernel?" check passes. Ported from dwproton `09a9cb034e`.
- `0004` — `MmCopyMemory` stub (+ `MM_COPY_ADDRESS` in `wdm.h`). dwproton `593daa15ba`.
- `0005` — pass only the bare service name in `DriverExtension->ServiceKeyName` / to `DriverInit`. dwproton `4acd1acf8a`.
- `0006` — implement `PsGetProcessExitStatus` (was a `@ stub`). macos/0005 downstream.
- `0007` — add an `lsass.exe` stub and start it from `wineboot` (ACE-CORE scans the process list for `lsass.exe` and fails `DriverInit` without one). macos/0007 downstream. **Shipping this also swaps `lsass.exe` + `wineboot.exe`** — see `scripts/{build-wine,package,apply-modules,swap-into-crossover}.sh` and the patcher payload.
- `0008`–`0014` — kernel objects for tokens/directories (server), the MDL/section-view implementations, remaining imports/stubs, upstream alignment, and the `PsGetContextThread` thunk. See [14-ace-core-regression.md](../docs/project-information/14-ace-core-regression.md) §12–§13.
- `0015` — real `ObRegisterCallbacks`/`ObUnRegisterCallbacks` + the `OB_OPERATION_HANDLE_*` constants, dispatching pre/post callbacks from `ObReferenceObjectByHandle`. ACE-CORE's process/thread handle-operation callbacks now actually run (previously a fake-success stub) — a correctness improvement, but it does **not** satisfy the `"Tace"` watchdog (which needs cross-process routing). See [14 §13.9](../docs/project-information/14-ace-core-regression.md).
- `0016` — implement `IoThreadToProcess` (`PETHREAD → PEPROCESS`; was `@ stub`). Needed because ACE-CORE's Ob pre-op callback (reachable via `0015`) calls it; without it the driver host aborted into WineDbg.
- `0017` — **experimental, tested negative:** make the process/thread `PsSet*NotifyRoutine` exports register/dispatch real callbacks (from `create_process_object`/`create_thread_object`). The dispatch fires on hardware, but `KeBugCheckEx 0x65636154` ("Tace") still occurs — so ACE-CORE's runtime ~1 s watchdog waits on something else. Kept for reference. See [14 §13.9](../docs/project-information/14-ace-core-regression.md). (`0015`–`0017` are numbered in *apply* order: Ob → `IoThreadToProcess` → notify.)
- `0018` — **cross-process Ob handle notifications** (`server/` + `ntoskrnl` + regenerated protocol headers). Adds `IRP_CALL_OB` and `ob_register_callbacks`/`ob_unregister_callbacks` (**appended at the end of `protocol.def`** — inserting mid-file shifts every later `REQ_*` and crashes not-rebuilt client modules), an `ob_managers` list with `notify_ob_operation()` that queues a notification to each interested device manager from `open_process`/`open_thread`, and ntoskrnl `dispatch_ob` that resolves the pid/tid and invokes the registered callbacks. Verified on hardware: the cross-process path fires ~18,000× — but `"Tace"` still fires (it is **not** an Ob/handle watchdog). Correctness feature, not a fix. See [14 §13.9](../docs/project-information/14-ace-core-regression.md).
- `0019` — **cross-process load-image notifications** (the last untried callback family). Adds `IRP_CALL_IMG` (image name carried in the IRP input buffer), fires it from `server/mapping.c:add_process_view` on every `SEC_IMAGE` view, and on a manager's registration **replays** all currently-mapped PE images (`replay_image_loads()`); ntoskrnl `dispatch_img` invokes `PsSetLoadImageNotifyRoutineEx` callbacks. Verified on hardware: ~2,960 image-load callbacks delivered across all processes (incl. the launcher/game modules), yet `"Tace"` still fires. **Closes the callback hypothesis** — `Tace` is not callback-driven. See [14 §13.9](../docs/project-information/14-ace-core-regression.md).
- `0020` — **a driver host's own handle opens are not reported to it** (`server/device.c`). `0018`'s `dispatch_ob` opens the process or thread a notification is about (`OpenProcess`/`OpenThread`, full access), and the server reported that open back to the same manager, so each notification queued the next: an endless stream of full-access handle notifications to ACE and a driver host that was never idle (the ~18k "delivered" above). The manager now records the process that registered it (`ob_host`) and `notify_ob_operation()` skips opens made by that process. Found by reading the code for issue #132; not tested with the game.

## `x64/moltenvk/` — MoltenVK for both patcher variants

Applied by `scripts/build-moltenvk.sh` to MoltenVK v1.4.2 and its pinned SPIRV-Cross revision
(`spirv-cross/*`). Builds an x86_64 `libMoltenVK.dylib` into `build/moltenvk-out`; with
`MVK_ARCH=aarch64` the arm64 build the ARM payload carries. FineWine's MoltenVK starts from the
same series (see [`moltenvk/`](#moltenvk--finewines-additions-to-moltenvk)). Ported from
[mary-ext/crossover-wine-endfield](https://github.com/mary-ext/crossover-wine-endfield/tree/main/patches/moltenvk);
the set is applied as a series — `0004` depends on `0002`/`0003` and `0006` depends on `0002`, so
none may be omitted. `0007` is original to this project, hence the interleaving.

| Patch | What it does | Origin |
|---|---|---|
| `spirv-cross/0001` | device-scope fences around control barriers | mary-ext |
| `0001` | reject pipeline caches without the barrier fix | mary-ext |
| `0002` | Metal hazard tracking instead of barrier fences | mary-ext |
| `0003` | compile shader libraries outside the pipeline-cache lock | mary-ext |
| `0004` | defer cached shader libraries, replay recorded pipelines | mary-ext |
| `0005` | invariant vertex positions (TAA smearing) | mary-ext |
| `0006` | reuse resource-tracking nodes | mary-ext |
| `0007` | `vkWaitForPresentKHR` does not hang on a stalled present | FineWine |

- `spirv-cross/0001-msl-fence-device-scope-control-barriers.patch`: adds device-scope atomic fences around control barriers (MSL 3.2+). `threadgroup_barrier` alone leaves cross-threadgroup reads stale on Apple GPUs. Fixes the stuck work-queue shader in Snowy Forest.
- `0001-reject-pipeline-caches-without-the-barrier-fix.patch`: sets bit 31 of the Metal-features word in `pipelineCacheUUID` to reject cached MSL without the fences.
- `0002-use-metal-hazard-tracking-instead-of-barrier-fences.patch`: replaces per-stage `MTLFence`s with Metal's per-resource hazard tracking (`useResource`) so unrelated GPU passes can overlap. Retains the residency set.
- `0003-compile-shader-libraries-outside-the-pipeline-cache-lock.patch`: converts SPIR-V and compiles `MTLLibrary` objects outside the pipeline-cache lock (a per-module lock prevents duplicate compilation), and compiles libraries from a loaded cache in parallel.
- `0004-defer-cached-shader-libraries-and-replay-recorded-pipelines.patch`:
  - Compiles cached `MTLLibrary` objects on first use or in the background. Shares libraries with identical MSL and compile options.
  - Saves pipeline descriptors for background replay to warm Metal's shader cache. Verifies that each new recipe reconstructs the original descriptor; stores recipes after shader libraries so older readers ignore them.
  - `MVK_CONFIG_PIPELINE_CACHE_BACKGROUND_WORKERS` sets the worker count (default 4; 0 disables background work).
  - Retrieves and specializes Metal functions without the device-wide lock.
- `0005-make-vertex-positions-invariant.patch`: makes vertex and tessellation evaluation shader positions invariant so depth prepasses and subsequent EQUAL depth tests agree. Fixes TAA smearing.
- `0006-reuse-resource-tracking-nodes.patch`: reuses resource-table nodes across Metal encoder passes within one command encoder, invalidating usage with a generation counter (cleared on generation wrap or when more than 4096 nodes are retained). Uses a pointer-specific hash and power-of-two buckets to reduce lookup overhead. Metal resource-use calls are unchanged.
- `0007-don-t-hang-vkWaitForPresentKHR-on-a-stalled-present-completion.patch`: *(original to this project, not from mary-ext)* keeps `vkWaitForPresentKHR` (`VK_KHR_present_wait`) from freezing the picture.
  - Advances the completed-present ID from three independent events, so a single stalled Metal callback cannot strand a waiter: a newer present being queued (all older IDs are then displayed or superseded), the drawable actually being presented (`endPresentation` — the event the extension is defined against), and the command buffer completing (the pre-existing path, via `markPresentIdCompleted`).
  - Bounded waiting: `waitForPresent` polls in 100 ms slices and, after a 1 s grace, treats a never-signalled present as complete. The previous code passed the app's timeout straight to `condition_variable::wait_for`; a `UINT64_MAX` timeout overflowed the absolute deadline and degenerated into a busy spin — on Endfield (which uses `VK_KHR_present_wait2`) that hung the game on the last presented frame indefinitely.
  - Propagates a lost device/surface (`VK_ERROR_DEVICE_LOST` / `VK_ERROR_SURFACE_LOST_KHR`) instead of waiting on a present that can never complete. After a Metal GPU hang or page fault, `MVKQueue::handleMTLCommandBufferError()` marks the device lost, but the old predicate only checked `VK_ERROR_OUT_OF_DATE_KHR`, so the app kept looping in the wait with no way to learn the device was gone.

## `ARM/` — the CrossOver ARM series, on Wine 11.21

`patches/ARM/` targets Wine 11.21, the base of CrossOver ARM preview 20261111 (build 27.0.0.41303).
Applied by `scripts/build-wine-arm.sh apply` in the order `misc` → `ace-core` → `stage1-macos`.
The PE modules must come from the same Wine release as the CrossOver ARM build, because
`ntoskrnl.exe` talks to CrossOver's own wineserver and 11.18 renumbered the requests it uses. The
series keeps the x64 folders and, for the patches it shares, their numbers. The `em-backports`
and the `KeCapturePersistentThreadState` stub are gone, because Wine 11.21 includes them;
`stage1-macos/0010`, `0012` and `ace-core/0017` were rebased (doc 19). Only `ntoskrnl.exe`, `rundll32.exe`, `wdfldr.sys` and `nsi.dll` are
shipped from it, so the `kernel32`, `ntdll`, `wintrust` and `win32u` patches there have no effect
in the patcher (FineWine's runtime uses them: it applies this series first, without the two
`kernel32` hacks and `misc/0011`, which Wine 12 has). See "CrossOver variants" in
[`patcher-app/README.md`](../patcher-app/README.md#crossover-variants-x64-and-arm-experimental)
and [19-arm-wine-11.21.md](../docs/project-information/19-arm-wine-11.21.md).

Note that `stage1-macos/0010` to `0014` here are ARM-only patches; the same numbers mean different
patches in `x64/stage1-macos`.

| Patch | What it does | Origin |
|---|---|---|
| `stage1-macos/0000` | build fix (as x64) | FineWine |
| `stage1-macos/0008` | rundll32's helper window is not visible (as x64) | FineWine |
| `stage1-macos/0010` | `wdfldr.sys`: a loader stub for KMDF clients (ACE-CORE's ARM64 drivers import it) | FineWine |
| `stage1-macos/0011` | `ntoskrnl`: ignore trailing nulls in value key names | FineWine |
| `stage1-macos/0012` | `ntoskrnl`: fail imports ACE-CORE's ARM64 drivers use cleanly instead of aborting | FineWine |
| `stage1-macos/0013` | `ntoskrnl`: emulate reads of the kernel-mode shared data alias on aarch64 | FineWine |
| `stage1-macos/0014` | `nsi`: wait for cancelled change notifications | FineWine |
| `stage2-dwproton/ace-core/0003`–`0006`, `0015`, `0017` | as x64 | see x64 |
| `stage2-dwproton/misc/0008`–`0011` | as x64 | dw-proton |
| `winemac-shim/fwalpha.m` | the launcher's black margin, at run time | FineWine |

`stage1-macos/0010` to `0013` let ACE's ARM64 drivers start: a `wdfldr.sys` stub and `ntoskrnl` fixes.
`stage1-macos/0014` makes `CancelIPChangeNotify` wait for the cancelled request to finish; without it
the late status write corrupted freed memory in the game and crashed `GetAdaptersAddresses`. It goes
into `nsi.dll`, which is built as ARM64X from a second, `arm64ec,aarch64` build tree (doc 19).
See [17-arm-logo-freeze.md](../docs/project-information/17-arm-logo-freeze.md).

`winemac-shim/fwalpha.m` is the ARM version of `x64/stage1-macos/0009` (the launcher's black margin).
CrossOver ARM's `winemac.so` can't be rebuilt, so this library applies the same change at runtime,
for both the Metal and the OpenGL drawing paths, and the patcher adds a load command for it to
`winemac.so`. `patches/x64/moltenvk` also serves ARM: the ARM payload carries an arm64 build. See
[16-launcher-black-margin.md](../docs/project-information/16-launcher-black-margin.md).

---

# FineWine runtime series

## `runtime/` — FineWine's own Wine runtime

Applied by `scripts/build-finewine-runtime.sh apply` to upstream Wine 12.0-rc1 (`WINE_TAG` and
`WINE_COMMIT` in `finewine-sources.lock`), after the `patches/ARM` series minus three patches
(`SKIP_ARM_PATCHES`): the two x86-only `kernel32` hacks, which cannot be built as ARM64EC, and
`misc/0011`, which Wine has since 12.0-rc1. The runtime moved from Wine 11.21 to 12.0-rc1 on
2026-12-07; every patch kept its number, three were reworked and two dropped (see the end of the
list, and [54-wine-12-rebase.md](../docs/project-information/54-wine-12-rebase.md)).
Doc numbers below refer to [`docs/project-information/`](../docs/project-information/).

| Patch | What it does | Origin / upstream |
|---|---|---|
| `0001` | MSync: Mach-semaphore synchronisation (`WINEMSYNC=1`) | CrossOver 26.3 source (CodeWeavers) + this project's fixes |
| `0002` | run on a stock Mac: no x18, no memory below 4 GB | FineWine; reworked for Wine 12 |
| `0003` | writable and executable pages switched on demand | FineWine |
| `0004` | emulate reads of the shared data page | FineWine |
| `0005` | repair TEB accesses made through x18 | FineWine |
| `0006` | search `WINEDLLPATH` before the built-in directory | FineWine |
| `0007` | Direct3D 12 keeps working with DXMT's DXGI (`winedxgi.dll`) | FineWine; DXMT half is `dxmt/0001` |
| `0008` | wined3d reports an Apple GPU as what it is | FineWine |
| `0009` | vkd3d: `nvngx.dll` can record MetalFX work in a command list | FineWine |
| `0010` | report the GPU a prefix asks for | FineWine |
| `0011` | Game Mode: a program can run as a game | FineWine |
| `0012` | full screen in a Space or borderless; Metal HUD toggle | FineWine |
| `0013` | `<prefix>/.finewine-alive` held open (Force Shut Down) | FineWine |
| `0014` | do-nothing stand-in for 32-bit runtime setup programs | FineWine |
| `0015` | Chromium programs draw in the main process, in software | FineWine |
| `0016` | zero partial host pages on decommit (16K pages) | FineWine |
| `0017` | programs go by their own name; tray icons in the menu bar | FineWine |
| `0018` | round corners for windows without a Mac title bar | FineWine |
| `0019` | export `macdrv_functions` for DXMT | FineWine |
| `0020` | step past addresses macOS will not map | FineWine |
| `0021` | a connected socket's real local port | FineWine |
| `0022` | Command-C/V/X/A/Z as the Control combinations | FineWine |
| `0023` | one switch for the Metal HUD | FineWine |
| `0024` | each program starts from a bundle of its own name | FineWine |
| `0025` | a display with a camera housing is the part below it | FineWine |
| `0026` | DXMT views survive paints; blur-behind transparency | FineWine (`x64/stage1-macos/0009`, `0010` for this Wine) |
| `0027` | ARM64EC stack walks stop at the real frames | FineWine (source form of the patcher's `ArmNtdllFix`) |
| `0028` | `pipe2()` only where macOS has it | FineWine (`x64/stage1-macos/0012`) |
| `0029` | Chinese, Japanese and Korean text with the Mac's fonts | FineWine |
| `0030` | the Dock shows a program's largest icon as a Mac app icon | FineWine |
| `0031` | jump past macOS mappings when looking for free memory | FineWine |
| `0032` | a program's bundle carries its icon for Game Mode | FineWine |
| `0033` | re-read the displays on activation only when they changed | FineWine |
| `0034` | memory log (`FINEWINE_MEMORY_TRACE`) | FineWine |
| `0035` | commit the ARM64EC code map as it is read | FineWine |
| `0036` | zero pages from a file (`FINEWINE_ZERO_PAGES`) | FineWine |
| `0037` | switch to commit the code map whole | FineWine; changed for Wine 12 |
| `0038` | report hardware GPU scheduling | FineWine |
| `0039` | a stand-in under the Windows file name for Discord | FineWine |
| `0040` | MetalFX upscaling menu switch and render size | FineWine |
| `0041` | playback follows the Mac's output device | FineWine |
| `0042` | Steam's client library redirected to the bridge to the Mac's Steam | FineWine, after Proton's Wine |
| `0043` | 32-bit programs in a window above 4 GB | FineWine |
| `0044` | opengl32: 32-bit pointers, sizes and buffer offsets | FineWine |
| `0045` | 32-bit programs keep their address space to themselves | FineWine |
| `0046` | unmap a library whose imports fail; 32-bit Steam bridge | FineWine |
| `0047` | a display mode a program asks for is emulated in a Space | FineWine; partly upstream since Wine 12 (d9590c21) |
| `0048` | Vulkan for 32-bit programs | FineWine |
| `0049` | resolve a multisampled back buffer before the Vulkan blit | FineWine |
| `0050` | Direct3D 9 texture formats for the Vulkan renderer | FineWine |
| `0051` | whole-number vertex elements reach D3D9 shaders as floats on Vulkan | FineWine |
| `0052` | a sampler's largest mip level on Vulkan | FineWine |
| `0053` | the emulator's wait does not take a 32-bit program's wake-up | FineWine |
| `0054` | write-only OpenGL mappings copied by the range | FineWine |
| `0055` | MSync: shared page address hint | FineWine |
| `0056` | the Mac's open and save panels for file dialogs | FineWine |
| `0057` | what Honkai: Star Rail needs to start | ported from the Linux builds (DWProton) |
| `0058` | Proton's compatibility switches | Proton |
| `0059` | single-game cases from Proton's Wine | Proton |
| `0060` | the runtime's own GStreamer plugins | FineWine |
| `0061` | a key goes to the input method only when it takes it | FineWine |
| `0062` | timer overflow, IOSB store, flush buffers | MacGameFix, Siliconium |
| `0063` | dual-stack IPv4 socket options | MacGameFix |
| `0064` | no host credential is not a failure in `CredEnumerate` | MacGameFix |
| `0065` | functions games and launchers ask for | doc 36 |
| `0066` | what GPUI programs need to open a window | MacGameFix 0039, 0040 |
| `0067` | media source buffers are 2D buffers | MacGameFix |
| `0068` | D3D9Ex shared resource creation fails cleanly | MacGameFix |
| `0069` | rumble does not hold up the controller | Siliconium |
| `0070` | raw mouse movement for games | Siliconium; reworked for Wine 12 |
| `0071` | the gamma ramp comes back after Command-Tab | Siliconium |
| `0072` | the device's own buffer size | Siliconium |
| `0073` | a GPU's 32-bit memory size | Siliconium |
| `0074` | WIC conversions to 64bppRGBA | Siliconium |
| `0075` | `InternetGetConnectedState` does not scan every adapter | Siliconium |
| `0076` | a full-screen game comes back after Command-Tab | Siliconium |
| `0077` | full screen at the display's own resolution | Siliconium |
| `0078` | audio endpoints through SetupAPI | MacGameFix 0009, 0010 |
| `0079` | XAudio2 mastering voice on the device asked for | MacGameFix 0011 |
| `0080` | a wired DualSense and its speaker are one device | MacGameFix 0001-0003 |
| `0081` | D3D12/DXGI answers MacGameFix found games relying on | MacGameFix |
| `0082` | Windows Media reader samples report their length | FineWine |
| `0083` | VP9 decoder and WebM byte stream handler | MacGameFix |
| `0084` | Bluetooth DualSense shown as wired | MacGameFix 0004, 0005, 0030 |
| `0085` | XInput rumble and trigger effects on a DualSense | MacGameFix 0006-0008 |
| `0086` | DualSense Edge audio as a DualSense's | MacGameFix 0012 |
| `0087` | DualSense shown as a DualShock 4 | MacGameFix 0013 |
| `0088` | trigger effects in place of the game's; rumble flag 0x02 | MacGameFix 0014, 0016 |
| `0090` | vkd3d-shader: fx_2_0 effects with compiled shaders and samplers | FineWine |
| `0091` | the default x64 program range is free at start | FineWine |
| `0092` | the CPU's ARM features from macOS | FineWine |
| `0093` | illegal-instruction bytes in the SEH trace | FineWine |
| `0094` | ARM64EC: x64 debug registers kept and read back | FineWine |
| `0095` | a second Vulkan driver (KosmicKrisp) per process | FineWine |
| `0096` | DXGI swap chains for vkd3d-proton queues | FineWine |
| `0097` | winevulkan: layered API properties reach the driver | FineWine (upstream bug) |
| `0098` | an overlay while shaders compile | FineWine |
| `0099` | FineWine's signed `nvngx.dll` trusted only when the prefix opts in | FineWine |
| `0100` | an OpenGL context freed on a Wine thread is not released again | FineWine (upstream bug) |
| `0101` | a fault on a non-Wine thread crashes instead of hanging | FineWine |
| `0102` | 32-bit network sends and receives find their buffers | FineWine |
| `0103` | message boxes and controls drawn as the Mac's | FineWine (doc 41) |
| `0105` | Electron 43; ANGLE on SwiftShader for newer Chromium | FineWine |
| `0106` | Burn's own children and Paradox's launcher stubs run for real | FineWine |
| `0107` | Windows menus as Mac menus | FineWine (doc 42) |
| `0108` | taskbar progress on the Dock icon; balloons as notifications | FineWine (doc 43) |
| `0109` | task dialogs, colour and font panels as the Mac's | FineWine (doc 43) |
| `0110` | live AppKit controls over Win32 controls (experimental) | FineWine (doc 44) |
| `0111` | tab controls as a Mac segmented control | FineWine (doc 41) |
| `0112` | combo box lists as Mac menus | FineWine (doc 42) |
| `0113` | a game's overlay program in the game's full-screen Space | FineWine (issue 135) |
| `0114` | input method text handled on the window's thread | FineWine, as CrossOver does it |
| `0115` | Windows-sized wheel steps without momentum | FineWine (doc 45) |
| `0116` | HDR swapchains and an HDR output on an EDR screen | FineWine (doc 46) |
| `0117` | shader overlay counts pipelines; detail setting | FineWine |
| `0118` | tell FineWine when macOS privacy refuses a folder | FineWine (doc 47) |
| `0119` | throttle `GetConnectivity` for DEATH STRANDING 2 | Valve 1729f00e (experimental_10.0 only) |
| `0120` | Proton's command-line switches for named Chromium programs | Proton |
| `0121` | Proton's H.264 decoder cases for four games | Proton |
| `0122` | `WINE_IGNORE_STARTUP_SHOW_WINDOW` | Proton |
| `0123` | a Steam game's volume root is not a mount point | Proton (CW bug 28091) |
| `0124` | spatial audio objects go inactive | Valve (CW bug 28119) |
| `0126` | a thread joined by the owner of its lock ends | FineWine |
| `0127` | a builtin loaded from a program folder finds its imports in system32 | FineWine |
| `0128` | DXGI swap chain methods take x64 hooks on ARM64EC | FineWine |
| `0129` | Lucida Console is a Mac monospaced font | after Proton 11.0-3 (Valve 138d30cc) |
| `0130` | Mac progress panels; the configuration update as one | FineWine (doc 55) |
| `0131` | `IProgressDialog` as a Mac progress panel | FineWine (doc 55) |
| `0132` | file operation confirmations as Mac alerts | FineWine (doc 55) |
| `0133` | Mono and Gecko installers as a Mac alert and progress panel | FineWine (doc 55) |
| `0134` | the program error dialog as a Mac alert | FineWine (doc 55) |
| `0135` | `ShellAbout` as a Mac alert | FineWine (doc 55) |
| `0136` | a program not answering at shut down as a Mac alert | FineWine (doc 55) |
| `0137` | Wine's own dialogs and programs in the Mac's system font | FineWine (doc 55) |
| `0138` | live Mac controls in Wine's own programs | FineWine (doc 55) |
| `0139` | Mac-looking tooltips in Wine's own programs | FineWine (doc 55) |
| `0140` | a key waits at most 250 ms for the Mac input method | FineWine (doc 35) |
| `0141` | ending a job holds each process while it ends the others | FineWine; upstream bug, still in 12.0-rc1 |
| `0142` | game windows type in English whatever the input source | FineWine |
| `0143` | a plain keyboard layout is never an input-method layout | FineWine |
| `0144` | raw mouse input from GameController only while it delivers | FineWine |
| `0145` | a program's bundle starts with FineWine's icon | FineWine |
| `0146` | a program macOS leaves inactive activates itself once | FineWine |
| `0147` | each program's bundle has its own identifier and starts with its own icon | FineWine |
| `0155-arm64ec` | supply exit thunks for implicit C runtime calls in nine Wine modules (doc 61) | FineWine |
| `0155-ntdll` | stop an ARM64EC exception search that repeats the same leaf frame | FineWine |
| `0156` | start fixed low-address x64 MinGW executables with recognizable startup tables | FineWine |

Not in the folder: `0089` (never used), `0104` and `0125` (dropped, upstream in Wine 12).

### Runtime patch details

- `0001-msync-mach-semaphore-synchronization.patch` adds MSync as the macOS implementation of
  Wine's in-process synchronisation interface. The code comes from the Wine tree CodeWeavers
  publishes for CrossOver 26.3 (LGPL-2.1-or-later), with this project's fixes, moved from Wine
  11.0 to 11.21 and then to 12.0-rc1. It changes the server protocol, so the script runs `tools/make_requests` after
  applying. With `WINEMSYNC=1` a prefix boots and the server reports MSync running.
- `0002-macos-arm64-run-without-x18-or-low-memory.patch` lets Wine start on a stock Mac. macOS
  clears register x18 (where Windows on ARM keeps the TEB) and gives an ARM64 process no memory
  below 4 GB unless it holds an Apple-issued entitlement. The patch reads the TEB from
  thread-specific data slot 6 instead, moves the shared data page to `0x17ffe0000`, and links
  the loader with macOS's default layout. It covers code built from this tree only. Reworked
  for Wine 12, which has macOS ARM64 support of its own that needs Apple's entitlement:
  upstream's path is kept behind `WINE_MACOS_ARM64_ENTITLED`, which is never defined (doc 54).
- `0003-ntdll-writable-and-executable-pages-on-macos-arm64.patch` makes
  `PAGE_EXECUTE_READWRITE` memory work. macOS will not map ordinary memory writable and
  executable at once, so such a page is switched between the two on demand. Programs that
  generate code at run time, which includes any x64 emulator, need this.
- `0004-ntdll-emulate-reads-of-the-shared-data-page-on-macos.patch` handles code that still
  reads the Windows shared data page at `0x7ffe0000` (third-party ARM64 programs, and x64
  programs under FEX): the fault handler performs the read from the page's real location.
- `0005-ntdll-repair-teb-accesses-made-through-x18-on-macos.patch` repairs TEB accesses made
  through x18 by code not built from this tree: prebuilt toolchain start-up code linked into
  DLLs, compiler-generated thread-local accesses, and third-party ARM64 programs.
- `0006-ntdll-search-winedllpath-before-the-built-in-directory.patch` lets a DLL folder named in
  `WINEDLLPATH` replace Wine's built-in DLLs, which is how a prefix selects DXMT.
- `0007-d3d12-winedxgi-keep-direct3d-12-working-with-another-dxgi.patch` keeps Direct3D 12
  (vkd3d on MoltenVK) working in a prefix that has DXMT selected. It builds Wine's DXGI a second
  time as `winedxgi.dll`, which DXMT never replaces, and has Direct3D 12 use it.
- `0008-wined3d-report-an-apple-gpu-as-what-it-is.patch` makes Wine's built-in Direct3D report
  an Apple GPU by its real name ("Apple M3"), Apple's vendor id and half the shared memory,
  instead of a placeholder NVIDIA card. These are the values DXMT reports.
- `0009-vkd3d-let-nvngx-record-metalfx-work-in-a-command-list.patch` gives Direct3D 12 two
  private data GUIDs through which `nvngx.dll` gets a texture's VkImage and records DLSS work
  in a command list, to be carried out by MoltenVK as MetalFX.
- `0010-wined3d-win32u-report-the-gpu-a-prefix-asks-for.patch` lets a prefix have the GPU
  reported as another one, by name and PCI ids (an NVIDIA GeForce RTX 5080, for games that only offer DLSS
  on NVIDIA).
- `0011-loader-ntdll-win32u-let-a-program-run-as-a-game-for-game-mode.patch` is the runtime's
  half of macOS Game Mode: the loader works from inside the app bundle that says it is a
  game, a variable picks that copy of the loader for a program and its children, and using
  Vulkan or Direct3D 12 leaves a marker by which FineWine learns that a program renders.
- `0012-winemac-full-screen-like-mac-games-and-a-metal-hud-toggle.patch` lets a full-screen
  window live in a macOS full-screen Space of its own, or stay a borderless window on the
  desktop, instead of being raised above the menu bar; and adds a View menu and Option-F12 to
  show and hide Metal's performance overlay.
- `0013-ntdll-keep-a-file-in-the-prefix-open-so-its-processes-can-be-found.patch` makes every
  Wine process hold `<prefix>/.finewine-alive` open, so that a frozen program can be traced to
  its prefix and ended (Force Shut Down). `ps` cannot do it: Wine overwrites a process's
  arguments and environment with its Windows command line.
- `0014-ntdll-run-a-do-nothing-program-in-place-of-32-bit-runtime-setup-programs.patch`: written
  when the runtime could not run 32-bit Windows programs, and kept because the runtime has those
  libraries already. When a program starts the 32-bit setup program of the Visual C++ or DirectX runtime
  (`vc_redist*`, `vcredist*`, `dxsetup`, `dxwebsetup`, `directx_*`, `ue4prereqsetup*`,
  `ueprereqsetup*`), a built-in program that does nothing and succeeds runs in its place, so
  the installer that started it carries on. Other 32-bit programs run (0043), and so do Burn's own
  children (0106).
- `0015-kernelbase-keep-chromium-drawing-in-the-main-process-in-software.patch`: programs with Chromium's
  files beside them (CEF, Electron) get `--in-process-gpu --disable-gpu --disable-gpu-compositing`: neither DXMT nor the Mac driver
  can draw into a window from a process that does not own it, which is what Chromium's GPU process does.
  `FINEWINE_CHROMIUM_FLAGS` names other switches, or `none`.
- `0016-ntdll-zero-partial-host-pages-when-memory-is-decommitted.patch`: memory that is
  decommitted and committed again must read as zeroes; with the Mac's 16K pages the 4K pages at
  the ends of a range kept their contents, and Chromium's JavaScript engine crashed on them.
- `0017-winemac-programs-go-by-their-own-name-and-tray-icons-show-in-the-menu-bar.patch`: macOS
  calls a program by its own name (the one FineWine lists it under, else its version
  information, else its file name) in the menu bar, Dock and app switcher, where it said "wine";
  and notification-area ("tray") icons are menu bar items again (they were made with a custom
  view, which macOS no longer shows).
- `0018-winemac-round-the-corners-of-windows-without-a-mac-title-bar.patch`: borderless app
  windows (launchers, games in a window) get a Mac window's round corners; not full-screen,
  small or self-shaped ones. `FINEWINE_ROUNDED_WINDOWS=0` turns it off.
- `0019-winemac-give-dxmt-the-interface-it-presents-through.patch`: exports the
  `macdrv_functions` structure DXMT looks up to put its Metal view into a window. Without it
  no Direct3D 10 or 11 program could present ("Failed to create metal view").
- `0020-ntdll-step-past-addresses-macos-will-not-map.patch`: a search for free memory "above
  4 GB" stopped at its first step, because macOS refuses everything below the program's own
  image with an error Wine took for out of memory.
- `0021-server-report-a-connected-socket-s-real-local-port.patch`: `getsockname()` on a socket
  that was connected without being bound returned port 0 on macOS. libcurl's loopback socket
  pair check then failed, and with it every name lookup of a Unity game.
- `0022-winemac-command-c-v-x-a-z-as-the-control-combinations.patch`: the Mac's copy, paste,
  cut, select-all and undo chords reach Windows programs as Control with the key.
  `FINEWINE_COMMAND_SHORTCUTS=0` turns it off.
- `0023-winemac-one-switch-for-the-metal-hud.patch`: the system's Metal HUD menu item, View >
  Show/Hide Metal HUD and the shortcuts (Control-Command-H, Option-F12) are one switch; the
  system's item did nothing before, once the layers had a HUD setting of their own.
- `0024-ntdll-winemac-start-each-program-from-a-bundle-of-its-own-name.patch`: the Dock labels a
  program with the name of the app bundle its executable is in, so every program said "wine" or
  "FineWine Game" there whatever `0017` told the rest of macOS. A program is now started through
  a small bundle of its own name in the prefix (`.finewine-apps/<game or program>/<name>.app`: a
  link to the loader and the loader's Info.plist under that name). The name is worked out before
  the program starts and handed to it in `FINEWINE_PROCESS_NAME`. Windows' own programs keep the
  plain loader. `FINEWINE_DOCK_NAMES=0` turns it off.
- `0025-winemac-a-display-with-a-camera-housing-is-the-part-below-it.patch`: with full-screen
  windows in a Space of their own, a display with a camera housing is reported without the rows
  the housing is in (3024x1898 on a 14-inch MacBook Pro) and Windows' screen coordinates start
  below them. A game that sizes its window to "the display" then fits its Space exactly; before,
  the bottom of the picture was cut off and clicks landed 33 points low.
  `FINEWINE_KEEP_CAMERA_ROWS=1` turns it off.
- `0026-winemac-dwmapi-show-what-dxmt-draws-in-windows-that-also-paint-and-keep-their-transparency.patch`:
  two fixes for launcher windows drawn with Direct3D through DXMT. A window that was also
  painted the ordinary way (Qt fills its window once) had DXMT's view hidden for good and stayed
  white; DXMT's views are no longer hidden by a paint. And a translucent window that asks
  Windows' compositor to honour its alpha (`DwmEnableBlurBehindWindow`) had its see-through
  margin drawn black; dwmapi marks such windows and the Mac driver makes them and their Metal
  layer non-opaque. The second is `patches/x64/stage1-macos/0009` and `0010` done for this Wine.
- `0027-ntdll-arm64ec-stop-stack-walks-that-leave-the-real-frames.patch`: the source form of the
  patcher's `ArmNtdllFix` for CrossOver ARM. `RtlWalkFrameChain` stops where there is no unwind
  data (as the x86_64 version does), and `RtlIsEcCode` no longer reads past its bitmap for a
  junk address. Without them Arknights: Endfield hung at its logo, its main thread walking the
  stack for IL2CPP for good.
- `0028-ntdll-msv1_0-use-pipe2-only-where-macos-has-it.patch`: the same as
  `x64/stage1-macos/0012` for this Wine, plus the two calls in `msv1_0`.
- `0029-win32u-dwrite-chinese-japanese-and-korean-text-with-the-mac-s-own-fonts.patch`: Chinese,
  Japanese and Korean text drew as empty boxes in every font, through GDI and DirectWrite
  (Chromium launchers), because Wine's font links and DirectWrite's fallback name Windows' and
  Linux's CJK fonts. `wine.inf` now maps the Windows names ("MS Gothic", "Microsoft YaHei",
  "PMingLiU", "Malgun Gothic", ...) to the Mac's own fonts (Hiragino, Songti, Heiti, Apple SD
  Gothic Neo) under `HKCU\Software\Wine\Fonts\Replacements`, which both read. The links then
  resolve, and are picked by the ANSI code page when MS Shell Dlg is set to a font they are not
  keyed on. DirectWrite falls back to the Windows names too, and matches a region locale
  ("zh-CN") to the mappings for its script ("zh-Hans"). Checked by `tests/runtime/cjk.c`.
- `0030-winemac-the-dock-shows-a-program-s-largest-icon-drawn-as-a-mac-app-icon.patch`: only one
  picture of a program's icon ever reached the Dock (Wine read the icon list off the program's
  stack after reusing it), 16 pixels as often as 256; now every size does. A window's icon
  replaces the program's when it is larger: a whole group from whichever module it was loaded
  from, or the icon itself if it was made at run time. Wine's stand-in logo for windows without
  an icon never does. The icon is drawn on Apple's icon grid, the rounded square of a Mac app
  icon: a square picture fills it, any other shape stands on a light plate.
  `FINEWINE_MAC_ICONS=0` turns the drawing off. Checked by `tests/runtime/app-icon.c`.
- `0031-ntdll-jump-past-macos-mappings-when-looking-for-free-memory.patch`: the search for free
  address space jumps past macOS's own mappings instead of stepping through them 64K at a time
  (creating 300 x64 threads: 420 s to 0.2 s). Checked by `tests/runtime/threads.c`.
- `0032-winemac-a-program-s-bundle-carries-its-icon-for-game-mode.patch`: the program's bundle in
  the prefix gets the icon as `AppIcon.icns`, which is what Game Mode's menu and notice show.
- `0033-winemac-read-the-displays-again-on-activation-only-when-they-changed.patch`: switching
  to a Wine program made Wine read every display again (modes, EDID, GPUs, registry keys) on the
  program's message thread, 2.4 seconds in a game. Now only when the displays differ from what
  Wine was last told. `FINEWINE_DISPLAY_RESYNC=always` brings the old behaviour back. Checked by
  `tests/runtime/idle-window.c` with `activate.swift` (`FINEWINE_TEST_ACTIVATE=1`).
- `0034-ntdll-a-memory-log-for-a-running-program.patch`: `FINEWINE_MEMORY_TRACE=<folder>` makes
  each process write `<program>-<pid>.log` there: every memory operation of 8 MB or more
  (`FINEWINE_MEMORY_TRACE_MIN`) with its thread and likely callers, and totals with the footprint
  every five seconds. FineWine's "Play with Memory Log" sets it. Checked by
  `tests/runtime/memtrace.c`.
- `0035-ntdll-commit-the-arm64ec-code-map-as-it-is-read-on-macos.patch`: Wine's map of which
  pages hold ARM64EC code is 4 GB and was committed in full, read-only. On macOS a page that is
  read becomes real memory, so a program that reads through its committed memory paid for all
  of it (3.6 GB in Arknights: Endfield). The map now starts reserved and a page is committed
  when it is first read. Tested by `tests/runtime/scan-memory.c` together with fex 0005. Threads that
  fault on the same page at once all get through (`tests/runtime/code-map-race.c`; the first
  version of this patch crashed there).
- `0036-ntdll-zero-pages-for-macos-behind-a-switch.patch`: with `FINEWINE_ZERO_PAGES=1`,
  memory from NtAllocateVirtualMemory and thread stacks is backed by private mappings of one
  32 MB file of zeroes instead of anonymous memory, so reading memory that was never written
  costs nothing, as on Linux. The first write to a page is about 1 µs slower. On by default
  in FineWine prefixes (PrefixSettings); can be toggled off if a program misbehaves.
- `0037-ntdll-a-switch-to-commit-the-arm64ec-code-map-whole.patch`: `FINEWINE_EAGER_CODE_MAP=1`
  commits the map whole again, as before `0035`. Costs up to 4 GB; for finding a fault only.
  Since Wine 12, which allocates a view's page protection table only when the view is committed,
  this patch also makes the lazy map of 0035 allocate its table when it is reserved (one byte
  per page, about 256 KB); without it every x64 program crashed at start (doc 54).
- `0038-win32u-report-hardware-gpu-scheduling.patch`: `D3DKMTQueryAdapterInfo` answers
  `KMTQAITYPE_WDDM_2_7_CAPS` with hardware GPU scheduling on, which Streamline reads before
  frame generation is offered.
- `0039-winemac-a-stand-in-under-the-windows-file-name-so-discord-finds-the-game.patch`: Discord
  finds a game by the file name of a running app that is not in a bundle and has a window. A
  program here runs from a bundle of its own name, so the Mac driver starts
  `finewine-presence` (`runtime-extras/presence-helper`) next to it under the Windows file
  name: no Dock icon, one clear pixel of window, gone when the program ends.
  `FINEWINE_GAME_PRESENCE=0` turns it off.
- `0040-winemac-win32u-a-menu-switch-for-metalfx-upscaling-and-a-render-size.patch`: View >
  MetalFX Upscaling (Control-Command-U) switches upscaling while a program runs.
  `FINEWINE_RENDER_SCALE=<percent>` makes programs see a smaller screen through Wine's display
  mode emulation, so games draw fewer pixels and MetalFX upscales; sizes are snapped to ones
  Wine's 16-bit scaling fractions can hold.
- `0041-winecoreaudio-playback-follows-the-mac-s-output-device.patch`: a playback stream opened on
  the Mac's output device moves to the new one when macOS changes it (headphones connected while
  a game runs), by getting a new audio unit there; its buffer and position are untouched.
  `FINEWINE_AUDIO_FOLLOW_OUTPUT=0` turns it off.
- `0042-ntdll-point-steam-s-client-library-at-the-bridge-to-the-mac-s-steam.patch`: a Steam
  game reaches Steam through `steamclient64.dll`, and there is no Windows Steam behind it on a
  Mac. With `FINEWINE_STEAM_BRIDGE` set (only FineWine's Steam tool sets it), loading a 64-bit
  `steamclient64.dll` that is not a Wine module loads Valve's bridge `lsteamclient.dll` (from
  Proton) instead, overwrites every export the two share with a jump to the bridge and makes the
  entry point return success. If the bridge cannot be loaded, the library loads as before. The
  same as Proton's Wine does, done in the loader. 0046 adds the 32-bit redirect.
- `0043-32-bit-programs-in-a-window-above-4-gb.patch` runs 32-bit Windows programs. macOS gives
  an ARM64 process no memory below 4 GB, so a 32-bit process's 4 GB are a window at 1 TB
  (`0x10000000000`, a multiple of 4 GB: a real address cut to 32 bits is the program's address).
  The memory manager places a 32-bit process's memory inside it and maps the shared user data
  page there a second time; `ULongToPtr`/`UlongToPtr` add the base in the 32-to-64 call layer
  (`wow64`, `wow64win`) and, through `include/basetsd.h` and `__wine_wow_window_base` exported
  by `ntdll.so`, in every library's Mac-side 32-bit thunks; pointer-carrying window messages
  and `NtUserCall…Param` codes are converted. The base is zero in every other process. Needs
  FEX patch 0011 and the i386 Windows side (`--enable-archs=arm64ec,aarch64,i386`). Write-up:
  [25-32-bit-programs-and-installers.md](../docs/project-information/25-32-bit-programs-and-installers.md).
- `0044-opengl32-32-bit-programs-pointers-sizes-and-buffer-offsets.patch`: Direct3D 9 and older
  (WineD3D's OpenGL renderer) and OpenGL from 32-bit programs. With 0043 the 32-bit thunks of
  the OpenGL call layer must tell addresses from numbers: a context the 32-bit side allocated
  is a pointer; sizes and offsets are not; and an argument that is an address or an offset into
  the bound buffer object (vertex array pointers, draw indices, pixel data) gets the base only
  while no buffer is bound. Changes the generated `unix_thunks.c` directly.
- `0045-ntdll-wow64-32-bit-programs-keep-their-address-space-to-themselves.patch`: found with
  Portal's "Out of memory". The 64-bit side's own allocations (the emulator's tables for each
  thread) were served from the 32-bit program's window, 150 to 500 MB a thread; only requests
  confined to the window are now. `VirtualAlloc2` from a 32-bit program with requirements that
  give no upper limit (mimalloc) gets the program's limit. And for every program: the physical
  memory size was counted in 16K pages and reported in 4K ones (24 GB shown as 6 GB).
- `0046-ntdll-a-library-whose-imports-fail-is-unmapped-steam-bridge-for-32-bit-games.patch`: a
  native library whose imports cannot be resolved was left mapped (so upstream); a Steam game
  that cannot load Steam's client library retries thousands of times, and a 32-bit one ran out
  of address space. It is unmapped now, with its thread-local slot released. Also the Steam
  redirect of 0042 for 32-bit games: `steamclient.dll` to the 32-bit `lsteamclient.dll`.
- `0047-win32u-winemac-wined3d-a-display-mode-a-program-asks-for-is-emulated-in-a-space.patch`:
  with full screen in a Space or as a borderless window, a program that sets a display mode
  (Direct3D 9 games in exclusive full screen do; Portal asks for 960x600) no longer changes the
  Mac's real mode: the mode is emulated and the picture brought to the size of the Space, by
  MetalFX for Direct3D 10/11 and Vulkan and by Wine's blit for OpenGL. For that the Mac driver
  gives Wine an OpenGL surface of the real size when Wine scales, WineD3D sizes its full-screen
  window in real pixels (programs that are not DPI aware got a window twice their screen), and
  a scaling ratio that does not fit 16 bits is shortened instead of asserting.
  `FINEWINE_EMULATE_MODES=0` turns the emulation off. Since Wine 12 the opengl.c and gdi.c parts
  are upstream (d9590c21) and only the win32u/winemac part is left (doc 54).
- `0048-win32u-winevulkan-vulkan-for-32-bit-programs.patch`: Vulkan in a 32-bit program. A
  command pool's handle (the address of the program's own structure) gets the base of the
  program's memory window, and mapped device memory is accepted when it lies inside that
  window instead of below 4 GB. With it Wine's Direct3D runs on its Vulkan renderer in 32-bit
  games (the prefix setting "Direct3D 9 and older on Vulkan"), and 32-bit Direct3D 12 starts.
- `0049-wined3d-a-multisampled-back-buffer-is-resolved-before-the-vulkan-swapchain-blit.patch`:
  WineD3D's Vulkan renderer presented an antialiased back buffer with a blit, which Vulkan
  does not allow from a multisampled image; on MoltenVK the window stayed black (Portal 2).
  It is resolved into a single-sample image first.
- `0050-wined3d-direct3d-9-texture-formats-the-vulkan-renderer-left-out.patch`: L8, A8L8, L16,
  X1R5G5B5, A2R10G10B10, X8B8G8R8, ATI1N and ATI2N in WineD3D's Vulkan format table, which the
  OpenGL renderer has and Direct3D 9 games use (Portal 2 drew garbage without them).
- `0051-wined3d-whole-number-vertex-elements-reach-direct3d-9-shaders-as-floats-on-vulkan.patch`:
  UBYTE4 and SHORT vertex elements are given to the Vulkan renderer's pipelines as SCALED
  formats for Direct3D 9 shaders, which read them as floats; as integer formats MoltenVK
  could not build the pipelines and the draws were lost (Portal 2's world).
- `0052-wined3d-the-largest-mip-level-of-a-sampler-on-vulkan.patch`: D3DSAMP_MAXMIPLEVEL and a
  texture's level of detail are applied by the Vulkan renderer's samplers; without it a game
  that streams its textures in was shown mip levels it had not filled yet (noise in Portal 2).
- `0053-ntdll-a-wait-of-the-emulator-does-not-take-the-wake-up-of-a-32-bit-program-s-wait.patch`:
  32-bit programs froze now and then with every thread waiting (Portal 2 at start). A thread
  has one alert flag; the emulator's own lock wait, 64-bit code on the program's thread, took
  the wake-up meant for the program's wait. The 64-bit wait now leaves alerts that are not
  its own and sets the flag again on the way out.
- `0054-opengl32-a-write-only-mapping-with-explicit-flushes-is-copied-by-the-range.patch`: a
  32-bit program gets a copy of a mapped OpenGL buffer; for the way WineD3D maps (the whole
  buffer, write-only, with the written ranges flushed) only those ranges are copied now, not
  the whole buffer in and out for every lock. About 16 times faster per lock in the benchmark.
- `0055-server-msync-the-address-a-shared-page-is-asked-for-at-is-set.patch`: MSync mapped
  its shared pages with an uninitialised address hint; now and then the kernel found no room
  above it, and the server crashed, leaving a game with a black window. The hint is 0.
- `0056-comdlg32-shell32-winemac-the-mac-s-open-and-save-panels-for-the-file-dialogs.patch`:
  a program that asks for a file or a folder (the item dialog, `GetOpenFileName` and
  `GetSaveFileName`, `SHBrowseForFolder`) gets the Mac's open or save panel in place of
  Wine's dialog, and Windows paths for what was chosen. Dialogs a program customises, hooks
  or gives a template stay Wine's. `FINEWINE_NATIVE_FILE_DIALOGS=0` turns it off. See
  `docs/project-information/32-mac-file-panels.md`.
- `0057-ws2_32-wintrust-what-honkai-star-rail-needs-to-start.patch`: for a program whose file
  is `StarRail.exe`, the first `connect` is refused and the first signature-catalogue lookup
  answers with success, the two special cases the Linux builds that run the game carry.
  Without them the game ends about ten seconds after it starts. `FINEWINE_STARRAIL_WORKAROUNDS`
  `=0` turns them off (a prefix setting), `=1` on for any program. Tested by
  `tests/runtime/starrail-start.c`; not tried with the game. Write-up:
  [`docs/project-information/24-steam-stand-in-for-hoyoverse.md`](../docs/project-information/24-steam-stand-in-for-hoyoverse.md).
- `0058-ntdll-ws2_32-proton-s-compatibility-switches.patch`: Proton's switches for programs
  that depend on a detail of Windows or the machine, under Proton's names: heap behaviour
  (`WINE_HEAP_DELAY_FREE`, `_ZERO_MEMORY`, `_TOP_DOWN`), a processor limit (`WINE_CPU_TOPOLOGY`,
  count only), `WINE_RAM_REPORTING_BIAS`, `WINE_DISABLE_SFN`, `WINE_BLOCK_HOSTS`, and
  `FINEWINE_HIDE_WINE_EXPORTS` (ntdll's Wine functions are not found by name; the runtime's own
  parts use two new names that stay). The app sets them for the games in Proton's table. Tested
  by `tests/runtime/compat-switches.c`. Write-up:
  [`docs/project-information/34-proton-features.md`](../docs/project-information/34-proton-features.md).
- `0059-single-game-cases-from-proton-s-wine.patch`: twelve places where Proton's Wine does
  something different for one game by its Steam app id, for thirteen games (VRChat, Far Cry 4,
  The Witcher 3, Skyrim Special Edition and others), in ntdll, xinput, gdiplus, d2d1, user32,
  rsaenh, ieframe, ddraw, d3d8, win32u and mshtml. The list and what was left out are in
  [`docs/project-information/34-proton-features.md`](../docs/project-information/34-proton-features.md).
- `0060-winegstreamer-the-runtime-s-own-gstreamer-plugins.patch`: the runtime now brings
  GStreamer (built by `scripts/build-finewine-deps.sh`, decoding through macOS's own decoders).
  Before GStreamer is initialised, winegstreamer points it at `<runtime>/lib/gstreamer-1.0`,
  found from its own location, turns off the separate plugin scanner and keeps the plugin
  list in the prefix. Tested by `tests/runtime/media.c`.
- `0061-imm32-win32u-winemac-a-key-goes-to-the-input-method-only-when-it-takes-it.patch`: with
  a Chinese input method selected on the Mac, imm32 claimed every key, so games got
  `VK_PROCESSKEY` instead of W/A/S/D (HoYoverse games, Palworld). Now a key goes to the input
  method only while it is open and only when macOS's input method takes it, decided before the
  program sees the key through a new driver call (`WINE_IME_PROCESS_KEY`, `pImeProcessKey`, driver
  version 111); English-mode typing goes through as plain keys. Also fixes the precedence bug in
  `macdrv_ActivateKeyboardLayout` and patch 0022 swallowing releases of keys it had not
  converted. Tested by `tests/runtime/ime-keys.c`. Write-up:
  [`docs/project-information/35-keys-with-a-chinese-input-method.md`](../docs/project-information/35-keys-with-a-chinese-input-method.md).
- `0062-ntdll-timer-overflow-iosb-store-flush-buffers.patch`: a relative timer close to
  -MAXLONGLONG no longer overflows in wineserver (from MacGameFix); the status of an
  asynchronous request is written and read without the ARM64 load/store-acquire/release that
  faults across 16 bytes (from MacGameFix, readers added here); NtFlushProcessWriteBuffers is
  done one thread at a time on macOS (a hang found by Siliconium). Tested by
  `tests/runtime/flush-buffers.c`. All of 0062 to 0072: [`docs/project-information/36-fixes-from-siliconium-and-macgamefix.md`](../docs/project-information/36-fixes-from-siliconium-and-macgamefix.md).
- `0063-ntdll-dualstack-ipv4-socket-options.patch`: `IP_TTL`, `IP_DONTFRAGMENT` and the
  multicast options on a dual-stack IPv6 socket are mapped to their IPv6 counterparts, which
  macOS accepts (Forza Horizon 6 online; from MacGameFix). `FINEWINE_DUALSTACK_IPV4_OPTIONS=0`
  turns it off. Tested by `tests/runtime/dualstack-sockopt.c`.
- `0064-advapi32-no-host-credential-is-not-a-failure-in-credenumerate.patch`: CredEnumerateW
  no longer fails when the Mac's keychain has nothing to add, so Xbox sign-in finds its device
  key and is not asked for at every start (Forza Horizon 6; from MacGameFix). Also fixes an
  overflow between its two passes and a NULL dereference in mountmgr for an exact name.
  Tested by `tests/runtime/cred-enumerate.c`.
- `0065-kernelbase-user32-cfgmgr32-functions-games-and-launchers-ask-for.patch`:
  `SetThreadIdealProcessorEx` (Embree), `FindPackagesByPackageFamily` (EA SPORTS FC 27),
  `GetPointerDevice` (2XKO) and the enumerator name of a device in cfgmgr32 (EA SPORTS FC 27).
  Tested by `tests/runtime/missing-functions.c`.
- `0066-dwrite-directmanipulation-what-gpui-programs-need-to-open-a-window.patch`:
  `IDWriteFontSet::GetMatchingFonts` by family, and Direct Manipulation viewports that can be
  set up, for GPUI programs (Zed, the Swofty launcher). From MacGameFix 0039 and 0040. Tested by
  `tests/runtime/dwrite-matching.c`.
- `0067-winegstreamer-media-source-buffers-are-2d-buffers.patch`: the media source's
  uncompressed video samples have 2D buffers, as on Windows (METAL GEAR SOLID: Peace Walker
  crashed; found by MacGameFix). Tested by `tests/runtime/media-2d-buffer.c`.
- `0068-d3d9-creating-a-shared-resource-fails-instead-of-returning-no-handle.patch`: a D3D9Ex
  request for a new shared resource fails with `D3DERR_NOTAVAILABLE` instead of returning
  D3D_OK and a NULL handle (Nioh, Nioh 2, Persona 5 Strikers crashed on the NULL; found by
  MacGameFix). `FINEWINE_D3D9_SHARED_FAIL=0` gives the old answer.
- `0069-xinput-winebus-rumble-does-not-hold-up-the-controller.patch`: XInputSetState records
  the vibration and a thread of xinput's own sends it, newest value first and stops at once;
  winebus.sys writes output reports without the device's lock. Controller input no longer
  waits for a rumble report over Bluetooth. From Siliconium. Tested by `tests/runtime/xinput-rumble.c`
  (without a controller).
- `0070-winemac-raw-mouse-movement-for-games.patch`: with `FINEWINE_RAW_MOUSE=1`, while a
  program hides the cursor the mouse is detached from it and moves go to the program as
  deltas, with AppKit's coalescing off, so aiming with a fast mouse stops stuttering. Always
  on: a click from before the last cursor warp no longer moves the cursor back (the jump when
  aiming and firing together), and on macOS 26 an invisible cursor replaces hiding it, which
  had lowered the frame rate. From Siliconium. Reworked for Wine 12, whose
  `macdrv_send_mouse_input` changed (doc 54); see also 0144.
- `0071-winemac-the-gamma-ramp-comes-back-after-cmd-tab.patch`: the last gamma ramp a program
  set is applied again when it becomes active or captures the displays (Call of Duty came back
  at half brightness after Command-Tab). From Siliconium. `FINEWINE_RESTORE_GAMMA=0` turns it off.
- `0072-winecoreaudio-the-device-s-own-buffer-size-when-it-is-longer-than-wine-s-period.patch`:
  the device's buffer size is asked for in the device's frames, not the stream's (a 48 kHz
  stream on a 44.1 kHz device asked for a longer block than its period), also after a move to
  another device (patch 0041); a stream whose device keeps a longer block gets that block as
  its period. From Siliconium. `FINEWINE_AUDIO_DEVICE_PERIOD=0` turns it off. Tested by
  `tests/runtime/audio-period.c`.
- `0073-win32u-the-32-bit-memory-size-of-a-gpu-is-cut-to-32-bits.patch`: a GPU's 32-bit
  `MemorySize` was cut with the Mac's 64-bit `ULONG_MAX` (0 for an exact multiple of 4 GB;
  Battle.net, Black Ops 4; Siliconium). Tested by `tests/runtime/gpu-memory-size.c`.
- `0074-windowscodecs-conversions-to-64bpprgba.patch`: 16bppGray converts to 64bppRGBA at full
  precision, and the support check asks the conversion it goes through (BO3 Mod Tools;
  Siliconium). Tested by `tests/runtime/wic-64bpp.c`.
- `0075-wininet-iphlpapi-internetgetconnectedstate-does-not-query-every-adapter-each-call.patch`:
  InternetGetConnectedState keeps its answer for a second instead of scanning every network
  adapter each call (Call of Duty: WWII online ran at 38 FPS against 65 offline; Siliconium).
  Tested by `tests/runtime/netstate.c`.
- `0076-winemac-a-full-screen-game-comes-back-after-command-tab.patch`: a window the program
  minimized before it was first active is restored when the user switches to it, and the
  Mac driver's other activation fault behind Siliconium's Command-Tab helper.
  `FINEWINE_ACTIVATION_FIXES=0` turns them off.
- `0077-winemac-full-screen-at-the-display-s-own-resolution.patch`: with
  `FINEWINE_NATIVE_DISPLAY_MODE=1` (prefix setting, off by default), a display in a scaled
  HiDPI mode is switched to the unscaled mode of the same size while a program is full screen
  on it, and back when it leaves full screen or is no longer active (from Siliconium; about
  twice the frame rate in Black Ops). Not tried by hand.
- `0078-setupapi-mmdevapi-audio-endpoints-listed-through-setupapi-and-the-container-id-as-text.patch`:
  audio endpoints are listed through SetupAPI with their container id, and
  `SPDRP_BASE_CONTAINERID` is text in the A function too (MacGameFix 0009, 0010). Tested by
  `tests/runtime/audio-endpoints.c`.
- `0079-xaudio2-a-mastering-voice-on-the-device-asked-for.patch`: `CreateMasteringVoice` plays
  on the device id it is given instead of always the default (MacGameFix 0011).
- `0080-winebus-winecoreaudio-mmdevapi-a-wired-dualsense-and-its-speaker-are-one-device.patch`:
  a DualSense on a cable and its audio output get the same container id, from the USB
  location id, so games find its haptics output (MacGameFix's engine patches 0001 to 0003).
- `0081-d3d12-dxgi-answers-macgamefix-found-games-relying-on.patch`: `QueryVideoMemoryInfo`
  fails for a node past 0 (an Unreal freeze), `D3D12CreateDevice` takes
  `D3D_FEATURE_LEVEL_1_0_CORE`, and Direct3D 12 resources have `ID3DDestructionNotifier`.
  Tested by `tests/runtime/d3d12-guards.c`.
- `0082-winegstreamer-the-windows-media-reader-s-samples-report-their-length.patch`:
  `INSSBuffer::GetLength` on a Windows Media reader sample was a stub, so a program that asks
  it after `GetBuffer` read every frame as 0 bytes. Found by `tests/runtime/media-wm.c`.
- `0083-winegstreamer-a-vp9-decoder-transform-and-a-webm-byte-stream-handler.patch`: a VP9
  decoder transform (`CLSID_MSVPxDecoder`) and `.webm`/`.mkv` byte stream handlers, for games
  that ask before they play (Ninja Gaiden 4; MacGameFix). Not registered for 32-bit programs,
  whose decoder transforms give no frames yet. Tested by `tests/runtime/media-vp9.c`.
- `0084-winebus-winecoreaudio-a-bluetooth-dualsense-shown-as-the-same-pad-on-a-cable.patch`:
  with `FINEWINE_DS_BLUETOOTH=wired` a Bluetooth DualSense is shown to games as the same pad on
  a cable, with a haptics output whose sound is sent to the pad over Bluetooth (MacGameFix 0004,
  0005, 0030). None of 0084 to 0088 was tried with a controller.
- `0085-winebus-hidclass-xinput-xinput-rumble-and-trigger-effects-on-a-dualsense.patch`:
  XInput rumble on a DualSense read through the raw HID bus, the pad as an XInput controller
  (`FINEWINE_DS_XINPUT=rumble|pad`), and trigger effects for games that set none
  (`FINEWINE_DS_TRIGGER_R2/L2`) (MacGameFix 0006 to 0008).
- `0086-winecoreaudio-a-dualsense-edge-shown-as-a-dualsense-has-a-dualsense-s-audio-device.patch`:
  with `FINEWINE_DS_EDGE=dualsense` an Edge's audio device also carries a DualSense's name
  (MacGameFix 0012).
- `0087-winebus-a-dualsense-shown-as-a-dualshock-4.patch`: with `FINEWINE_DS_PAD_AS=dualshock4`
  a DualSense is a USB DualShock 4 to games whose Sony code knows only that (Mortal Kombat 11;
  MacGameFix 0013).
- `0088-winebus-trigger-effects-in-place-of-the-game-s-and-rumble-flag-0x02-keeps-the-motors.patch`:
  the chosen trigger effects can replace a game's own (`FINEWINE_DS_TRIGGER_*_REPLACE=on`), and
  rumble flag 0x02 keeps the motors (MacGameFix 0014, 0016).
- `0090-vkd3d-shader-fx-2-0-effects-with-shaders-compiled-in-a-pass-and-samplers.patch`: Wine's
  effect compiler writes fx_2_0 effects with shaders compiled in a pass, sampler parameters and
  `Sampler[n]`/`Texture` states. GLDirect builds its pipeline from such effects and draws with
  it; run-time `.fx` files of Direct3D 9 games get the same. Tested by `tests/runtime/gl-on-d3d9.c`
  through GLDirect.
- `0091-loader-the-default-x64-program-range-is-free-when-a-program-starts.patch`: an x64
  program without relocations must load at 0x140000000, and macOS's allocator sometimes put a
  block of its own there before Wine started ("failed to create main module", c0000018; Call
  of Duty: Infinite Warfare, about one start in twenty). The loader now starts itself again
  when anything is mapped in 0x140000000-0x160000000, at most 16 times.
- `0092-ntdll-the-cpu-s-arm-features-from-macos-for-fex-and-programs.patch`: the ARM ID
  registers (`CP 4030` and the rest under `CentralProcessor`) are made from macOS's
  `hw.optional.arm.FEAT_*`; on macOS they were all 0. FEX then reported no SSE4.2, AES,
  PCLMULQDQ or SHA to x86 programs and did atomics with retry loops. FEAT_AFP is left out on
  purpose (FPCR switches at every x64/ARM64EC call cost 4-5x on calls). Tested by
  `tests/runtime/x86-features.c`.
- `0093-ntdll-the-bytes-of-an-illegal-instruction-in-the-seh-trace.patch`: with
  `WINEDEBUG=+seh`, illegal and privileged instruction exceptions also log the 16 bytes at the
  faulting address, for code that is only decrypted while it runs. A diagnostic only.
- `0094-ntdll-arm64ec-x64-debug-registers-are-kept-and-read-back.patch`: an x64 program's
  debug registers (Dr0-Dr3, Dr6, Dr7) are kept per thread, sanitized as Windows does, and read
  back through GetThreadContext and in exception contexts, kept in the thread's own TEB (no lock);
  before, a write reported success and read back zeros. Exception contexts also carry CONTEXT_SEGMENTS and CONTEXT_DEBUG_REGISTERS, as
  on Windows. They do not fire (as under Rosetta). Found needed for Call of Duty: Infinite
  Warfare, whose copy protection writes and checks them. Test: `tests/runtime/debug-registers.c`.
- `0095-win32u-winemac-a-second-vulkan-driver-chosen-per-process.patch`:
  `FINEWINE_VULKAN_DRIVER=kosmickrisp` makes a process use KosmicKrisp, Mesa's Vulkan driver on
  Metal (macOS 26 and later), in place of MoltenVK; unset, empty or `moltenvk` is MoltenVK
  exactly as before. win32u drives the driver through its ICD entry points, without the Vulkan
  loader, from `<runtime>/lib/kosmickrisp/libvulkan_kosmickrisp.dylib` (or
  `FINEWINE_VULKAN_DRIVER_PATH`, for tests). A driver that is missing or does not load gives
  one error line and MoltenVK; a line "finewine: Vulkan driver: KosmicKrisp" (or MoltenVK)
  says which one the process got. winemac accepts the driver's surface extension, and one
  win32u call that used a Vulkan 1.1 name on a 1.0 instance uses the extension's name. The
  driver must be the same for every process of a prefix, and `FINEWINE_DLSS` must not be set
  with KosmicKrisp. See docs/project-information/37 and the `kosmickrisp/` section below.
- `0096-dxgi-swap-chains-for-vkd3d-proton-queues.patch`: vkd3d-proton ships no DXGI, and a
  swap chain for one of its command queues can only be made through an interface the queue
  answers (`IDXGIVkSwapChainFactory`). Wine's DXGI did not know it and called Wine's own vkd3d
  on a foreign object. `CreateSwapChainForHwnd` now asks for that interface first and wraps
  the presenter it gets in an `IDXGISwapChain4` (new `vkd3d_proton_swapchain.c`): back
  buffers, presents, resizing, frame latency and its waitable object, colour space and frame
  statistics go to the presenter; full-screen state goes through wined3d's swap chain state,
  so FineWine's display mode emulation applies. Every other device takes the path it took
  before. The same sources build `winedxgi.dll`, so it works behind DXMT's DXGI too. Tested by
  `tests/runtime/d3d12-clear.c` with both; full-screen mode has not been run.
- `0097-winevulkan-the-vulkan-properties-inside-a-layered-api-entry-reach-the-driver.patch`:
  a program that asks a Vulkan driver what it is layered on (VK_KHR_maintenance7, with
  `VkPhysicalDeviceLayeredApiVulkanPropertiesKHR` chained to a list entry) died with
  "Exception 0xc0000005 in Unix call": winevulkan's copy of the chain left the type and chain
  of the embedded `VkPhysicalDeviceProperties2` uninitialized and followed that pointer on the
  way back. ARM64, x64 and 32-bit, on MoltenVK and on KosmicKrisp alike; vkd3d-proton's
  D3D12CreateDevice failed this way. `make_vulkan` now treats such an embedded structure as
  input; the six generated lines are added to `vulkan_thunks.c` by hand (only `winevulkan.so`
  changes). Test: `tests/runtime/vulkan-layered-api.c`.
- `0098-win32u-winemac-an-overlay-while-shaders-compile.patch`: while a program compiles Metal
  shaders and pipelines, the Mac driver shows a small capsule, "Compiling shaders… N" (and
  "(M waiting)" when a layer knows of more), with a thin progress bar under the text, in the
  top-right corner of the program's window, and fades it out 1.5 s after the last compile. The
  bar shows the share of the burst's compiles done (done / (done + compiling + waiting)); it
  never moves back (when more work turns up it holds and its rest stands for the work left
  then), is indeterminate when nothing is compiling and nothing is known to wait (rather than a
  full bar), and is shown full for 0.35 s before the fade-out. Track in the label colour, fill
  in the accent colour, its own Core Animation layers animated by the window server and set on
  the overlay's 0.1 s tick only. There is no setting: it always shows while
  shaders compile. `win32u.so` exports a block of counters, `finewine_shader_activity`
  (`include/wine/finewine_shader_activity.h`, ABI 1), which DXMT, mtld3d, MoltenVK and
  KosmicKrisp count into (their patches below); a compile costs two atomic adds and one load.
  The first compile after the overlay went idle signals a run-loop source of the overlay's own
  (no allocation, no lock); between bursts there is no timer, window or observer. The overlay
  (new `cocoa_shaderoverlay.m`) is a borderless, non-activating panel that ignores the mouse
  and can never be key, a child window of the program's frontmost visible window (one with a
  Metal view first, else one of at least 320x200), at its level, taken off during full-screen
  transitions, top-left when the Metal HUD is shown, always over the part of the window that
  is on its screen (the screen's corner when too little is). A stuck guard stops compiles that
  never end (60 s, nothing changing) from keeping it up; a later compile is never hidden by
  it. Liquid Glass (`NSGlassEffectView`) on macOS 26 and later, a HUD `NSVisualEffectView` on
  macOS 15-25. Console and windowless
  programs never show it. `WINEDEBUG=+fwoverlay` traces it; `FINEWINE_TEST_OVERLAY_FALLBACK_MATERIAL=1`
  forces the macOS 15 material for tests (it cannot hide the overlay). Tests:
  `tests/runtime/shader-activity-protocol.c`, `shader-overlay.c` with `shader-overlay-driver.m`,
  `shader-overlay-compile.c`, and `tests/moltenvk/shader-activity.c`.
- `0099-wintrust-finewine-s-signed-nvngx-dll-counts-only-when-the-prefix-opts-in.patch`:
  NVIDIA's Streamline (Control Resonant and other Streamline games) loads an NGX core library
  from `C:\windows\system32` only if `CryptQueryObject` finds an embedded signature in it and
  `WinVerifyTrust` accepts it. `scripts/build-dxmt.sh` signs FineWine's `nvngx.dll` (DXMT's
  DLSS-to-MetalFX shim) with a throwaway key; since Wine does not check who signed a file, that
  alone would make the shim load in every prefix. This patch makes `CryptSIPGetSignedDataMsg`
  for PE files treat a Wine built-in's signature as absent unless `FINEWINE_TRUST_FINEWINE_NVNGX=1`
  (the app setting "Let Streamline load FineWine's DLSS"; off by default) and the file actually
  opened, judged by its handle, is `C:\windows\system32\nvngx.dll`. A built-in is judged by the
  loader's own rule ("Wine builtin DLL" at offset 0x40). Files that are not Wine built-ins are
  never touched, and nothing is forced to success: a shown signature is checked as usual, so a
  changed file fails its digest. Test: `tests/runtime/wintrust-finewine-nvngx.c` (wired into
  `scripts/test-finewine-runtime.sh`); Streamline then reports DLSS and DLSS-G supported.
- `0100-winemac-an-opengl-context-freed-on-a-wine-thread-is-not-released-again-on-the-main-thread.patch`:
  upstream's `WineOpenGLContext` ran `[super clearDrawable]` on the main thread in an
  `OnMainThread` block that captured `self`. When `wglDeleteContext` dropped the last reference
  on a Wine thread, `-[NSOpenGLContext dealloc]` called `-clearDrawable`, the block retained the
  context mid-dealloc (a no-op), and its release on the main thread, after the Wine thread had
  gone on, reached freed memory. wined3d's OpenGL probe, run when a game makes a new DXGI
  factory (Control turning DLSS frame generation on), took that path. The blocks in
  `-clearDrawable`, `-setView:` and `-resetSurfaceIfBackingSizeChanged` now hold the context as a
  plain pointer and call the superclass through `objc_msgSendSuper` (`OnMainThread` waits for
  the body, so it is alive while that runs); `-dealloc` no longer releases the view a second
  time. Test: `tests/runtime/swapchain-churn.c` under `NSZombieEnabled=YES` (wired into
  `scripts/test-finewine-runtime.sh`: 25 Direct3D 12 rounds on vkd3d-proton/KosmicKrisp and
  150 OpenGL-only rounds); the old runtime stopped in every 150-round run, the patched one in
  none of 13 runs.
- `0101-ntdll-a-fault-on-a-thread-wine-did-not-create-crashes-the-process-instead-of-hanging-it.patch`:
  Wine's fault handlers need the faulting thread's TEB, which threads Wine did not create lack
  (the Cocoa main thread has thread data without one; GCD, Metal and Core Audio threads have no
  thread data). There `setup_raise_exception` faulted again inside the handler, with the signal
  blocked, and macOS re-ran the load forever: the process hung at full CPU with no crash report
  (Control Resonant with DLSS frame generation turned on). Now such a thread still gets the
  handling that needs no TEB (shared data page reads, write watches and write/execute page
  flips through `virtual_handle_fault`, the `CurrentEL` emulation); anything else logs one
  "not a Windows thread" line, puts the signal back to its default action and lets the
  instruction run again, so the process crashes with a normal crash report (a sent signal, such
  as `abort()`, is raised again). Test: `tests/runtime/native-thread-fault.c`, a library
  injected with `DYLD_INSERT_LIBRARIES` that faults on a pthread of its own and on the main
  thread (wired into `scripts/test-finewine-runtime.sh`, 20 s limit).
- `0102-ntdll-network-sends-and-receives-from-32-bit-programs-find-their-buffers.patch`: ws2_32
  hands socket requests to ntdll with 64-bit pointer fields that hold a 32-bit program's own
  pointers, and `socket.c` cast them back without the window base of 0043, so every send and
  receive of a 32-bit program failed with `WSAEFAULT` (the Paradox Launcher's Burn installer
  could not download the VC++ runtime). `u64_to_user_ptr` now adds the base. Tested with a
  small wininet program, 32- and 64-bit.
- `0103-user32-uxtheme-comctl32-winemac-message-boxes-and-controls-drawn-as-the-mac-s.patch`:
  message boxes become an `NSAlert`, and push buttons, check boxes, radio buttons, group boxes,
  text fields, combo boxes, progress bars, scroll bars, sliders and up-down controls are drawn
  by AppKit, light and dark. `FINEWINE_NATIVE_MESSAGE_BOXES=0` and `FINEWINE_MAC_CONTROLS=0`
  turn the two halves off; `FINEWINE_ALERT_ANSWER` answers alerts in tests. Write-up:
  [`docs/project-information/41-mac-look-for-wine-windows.md`](../docs/project-information/41-mac-look-for-wine-windows.md).
- `0105-kernelbase-recognise-electron-43-and-ask-newer-chromium-for-angle-on-swiftshader.patch`:
  0015 found Electron programs by `ffmpeg.dll` among their imports, which Electron 43 (the
  Paradox Launcher 2026.15) no longer has; Electron is now also found by its
  `napi_module_register` export (the `.pak` file beside it is still required). Chromium 150
  showed no window until also given `--use-angle=swiftshader --use-gl=angle`, which are now in
  the default set. Tried with the Paradox Launcher (window shown); `FINEWINE_CHROMIUM_FLAGS`
  still replaces the whole set.
- `0106-ntdll-run-burn-s-own-children-and-paradox-s-launcher-stubs-for-real.patch`: a program
  started with one of WiX Burn's `-burn.*` switches runs for real instead of 0014's stand-in
  (the bundle waited five minutes for a child that never connected, then failed with
  `ERROR_TIMEOUT`); and Paradox's `dowser.exe` and `bootstrapper-v2.exe`, x64 programs that can
  only load below 4 GB, are replaced by the runtime's stand-in (`runtime-extras/paradox-dowser`),
  which does their job and starts the Paradox Launcher. Tested with the Paradox Launcher's
  installer and its restart after an update.
- `0107-win32u-winemac-windows-menus-shown-as-mac-menus.patch`: pop-up menus are `NSMenu`s, and
  a window's menu bar is shown in the Mac's menu bar (through a new Mac driver call).
  `FINEWINE_MAC_MENUS=0` and `FINEWINE_MAC_MENU_BAR=0` turn them off; `FINEWINE_MENU_ANSWER`
  picks an item in tests. Write-up:
  [`docs/project-information/42-mac-menus.md`](../docs/project-information/42-mac-menus.md).
- `0108-explorerframe-winemac-taskbar-progress-on-the-dock-icon-and-balloons-as-notifications.patch`:
  `ITaskbarList3` progress and overlay icons show on the program's Dock icon, and
  notification-area balloons become Mac notifications. `FINEWINE_MAC_SHELL=0` turns them off.
  Write-up: [`docs/project-information/43-dock-notifications-and-mac-dialogs.md`](../docs/project-information/43-dock-notifications-and-mac-dialogs.md).
- `0109-user32-comctl32-shlwapi-comdlg32-winemac-task-dialogs-colour-and-font-panels-as-the-mac-s.patch`:
  task dialogs, `SHMessageBoxCheck` and Help message boxes become alerts, and the colour and font
  pickers the Mac's colour and font panels. `FINEWINE_NATIVE_MESSAGE_BOXES=0` and
  `FINEWINE_NATIVE_PICKERS=0` turn them off; `FINEWINE_PICKER_ANSWER` answers in tests. Same
  write-up as 0108.
- `0110-user32-comctl32-winemac-live-appkit-controls-over-win32-controls-experimental.patch`:
  experimental, off for programs: real AppKit controls placed over Win32 buttons and the like
  (`FINEWINE_LIVE_CONTROLS=1`). On by default in Wine's own programs since 0138. Write-up:
  [`docs/project-information/44-live-mac-controls.md`](../docs/project-information/44-live-mac-controls.md).
- `0111-uxtheme-comctl32-winemac-tab-controls-drawn-as-a-mac-segmented-control.patch`: tab
  controls are drawn as a Mac segmented control. Part of the Mac-drawn controls of 0103 (and
  their switch). See doc 41.
- `0112-user32-comctl32-win32u-winemac-combo-box-lists-as-mac-menus.patch`: a drop-down combo
  box opens its list as a Mac menu. `FINEWINE_MAC_DROPDOWNS=0` turns it off. See doc 42.
- `0113-winemac-a-game-s-overlay-program-is-shown-in-the-game-s-full-screen-space.patch`: a
  window owned by another process's full-screen window (Hypergryph's `PlatformProcess.exe`,
  whose notices sit over Arknights and Endfield) joins the game's full-screen Space, stays at
  least at the floating level, and belongs to an accessory app when its process has shown no
  ordinary window. Only with `FINEWINE_FULLSCREEN=space` (issue 135).
- `0114-winemac-win32u-input-method-text-is-handled-on-the-window-s-thread.patch`: the Mac
  driver's text-input methods ran on the macOS main thread (not a Wine thread) and called into
  win32u from there; an input method answering late made win32u post a window message from that
  thread. Suspected cause of Genshin freezing on the first key press with a Chinese input method.
  As in CrossOver, the text now goes to the window's thread as an `IM_SET_TEXT` event, handled
  straight after the input method has had the key; win32u keeps the key in hand per thread.
  Not tried with a real input method. Same write-up as 0061.
- `0115-winemac-scrolling-gives-windows-sized-wheel-steps-without-momentum.patch`: scrolling
  went much too far and kept going in Arknights. The Mac driver (upstream, same in CrossOver
  26.3) passed on macOS's momentum events, sized trackpad travel at 20 points per WHEEL_DELTA,
  turned one accelerated wheel click into several WHEEL_DELTAs, and sent fractional sizes. Now
  momentum is dropped (`ScrollMomentum=y` to keep it), each click is one step of 120, 48 points
  of travel make a step, and `UsePreciseScrolling` is off by default, so trackpad movement
  comes in whole steps. Test: `tests/runtime/wheel.c` with `wheel-events.swift`. Not tried in a
  game. Write-up: [`docs/project-information/45-scrolling.md`](../docs/project-information/45-scrolling.md).
- `0116-dxgi-d3d12-win32u-hdr-swapchains-and-an-hdr-output-on-an-edr-mac-screen.patch`: HDR
  for Direct3D 12 through Wine's DXGI (vkd3d on MoltenVK). The swapchain took sRGB only and
  always made an sRGB Vulkan swapchain, while DXMT's DXGI told games the screen was HDR10. Now
  CheckColorSpaceSupport/SetColorSpace1 take HDR10 (PQ) and scRGB when the Vulkan driver lists
  them (the swapchain is recreated on the worker thread), SetHDRMetaData reaches
  vkSetHdrMetadataEXT, and d3d12 enables VK_EXT_swapchain_colorspace / VK_EXT_hdr_metadata.
  Wine's GetDesc1 reports HDR10 (P3, 1000 nits) when win32u's advanced colour is on (the Mac
  driver's EDR check), WineD3D's Direct3D 11 swapchain says it presents sRGB only, and win32u
  answers DISPLAYCONFIG_DEVICE_INFO_GET_SDR_WHITE_LEVEL (100 nits on an EDR screen). Also built
  into `winedxgi.dll`. Test: `tests/runtime/hdr-swapchain.c`. Write-up: [`docs/project-information/46-hdr.md`](../docs/project-information/46-hdr.md).
- `0117-win32u-winemac-the-shader-overlay-counts-pipelines-and-has-a-detail-setting.patch`: the
  overlay of 0098 grows. The shared block (`include/wine/finewine_shader_activity.h`) gets
  whole-pipeline counters (48 to 72 bytes, ABI version 1), which KosmicKrisp fills, counting the
  pipelines it serves from its shader cache. Three detail levels: compact (the old capsule),
  detailed ("Building pipelines… 3,412 · 6/s · 1,204 from cache · 7 in progress") and off.
  Set at start by `FINEWINE_SHADER_OVERLAY` and live by the Darwin notification state
  `finewine.shaderoverlay` (1 off, 2 compact, 3 detailed), which FineWine's Metal HUD window sets.
  Test: `tests/runtime/shader-overlay-compile.c` vulkan with +fwoverlay (the text is traced).
- `0118-server-ntdll-tell-finewine-when-macos-privacy-refuses-a-folder.patch`: macOS privacy
  (TCC) lets a program without permission create files in Documents, Desktop or Downloads but
  refuses opening existing ones and listing folders (EPERM), so a game's saves and caches seem to
  vanish. The server's `open_fd` and ntdll's case-insensitive lookup append the refused path to
  `<prefix>/.finewine-privacy-refused` and post the Darwin notification
  `finewine.privacy-refused`; FineWine turns that into a notification with "Open Privacy
  Settings" and "Keep in Prefix" (docs/project-information/47-mac-folder-privacy.md). Statuses are
  unchanged. Test: the runtime suite's unchangeable-file check (`chflags uchg` gives the same EPERM).
- `0119-netprofm-throttle-getconnectivity-for-death-stranding-2.patch`: Valve's DEATH STRANDING 2
  fix (ValveSoftware/wine 1729f00e, only on Valve's experimental_10.0): with SteamGameId (or
  SteamAppId) 3280350, `INetworkListManager::GetConnectivity` sleeps 1 ms per call, so the game's
  tight polling loop stops taking the cores its workers need (ValveSoftware/Proton#9593). FineWine's
  Steam start now always sets SteamGameId/SteamAppId. Test: `tests/runtime/connectivity-throttle.c`.
- `0120-kernelbase-proton-s-command-line-switches-for-named-chromium-programs.patch`: Proton's
  table of switches appended when named NW.js/CEF/WebView2 programs start (Valve's bleeding-edge
  2026-12-03), including `msedgewebview2.exe --no-sandbox` on ARM64; Proton's Paradox Launcher entry
  is left out (FineWine's 0105 handles it). Test: `tests/runtime/command-line-additions.c`.
- `0121-winegstreamer-proton-s-h264-decoder-cases-for-four-games.patch`: no Direct3D 11 output
  from the H.264 decoder for 2009100, 2555360 and Phantom Blade Zero (4115450), no low-latency
  decoding for 2009100, 2555360 and 1630110. Test: `tests/runtime/h264-game-cases.c`.
- `0122-win32u-wine-ignore-startup-show-window-from-proton.patch`: `WINE_IGNORE_STARTUP_SHOW_WINDOW=1`
  ignores the start-up show state (Proton sets it for Darktide; so does GameFixes).
  Test: `tests/runtime/startup-show-window.c`.
- `0123-ntdll-the-root-of-a-steam-game-s-volume-is-not-a-mount-point.patch`: the root of the volume
  in STEAM_COMPAT_INSTALL_PATH is not reported as a reparse point (Proton, CW bug 28091).
  Test: `tests/runtime/library-root.c`.
- `0124-mmdevapi-spatial-audio-objects-go-inactive-from-proton.patch`: Valve's spatial-audio series
  (CW bug 28119): SetEndOfStream/IsActive implemented, inactive objects not mixed and refused by
  GetBuffer. Test: Wine's own spatialaudio test built standalone (482 tests, 0 failures).
  What was compared and what was left out (0119-0125; 0125 has since been dropped, see the end of this list): [`docs/project-information/48-proton-update-2026-12.md`](../docs/project-information/48-proton-update-2026-12.md).
- `0126-ntdll-a-thread-joined-by-the-owner-of-the-lock-it-waits-for-ends.patch`: The Division's
  Quit hang (a thread join under a lock, lost under FEX).
- `0127-ntdll-a-builtin-loaded-from-a-program-folder-finds-its-imports-in-system32.patch`: a
  not-found import of a Wine builtin is retried in system32. The Division's DX12 setting kept
  reverting because the builtin d3dcompiler_47 loaded from its folder could not find wined3d.dll.
  Test: `tests/runtime/builtin-import-search.c`.
- `0128-dxgi-swap-chain-methods-take-x64-hooks-on-arm64ec.patch`: game overlays (Ubisoft
  Connect's, Steam's, Discord's) hook swap chains by writing an x64 jump over the start of
  their methods. On ARM64EC that jump ran as ARM64 code. The Division on DX12 with Ubisoft's
  overlay ended about 4 s in, inside `vk_swapchain_Release` (0096), with a 32-bit stack pointer and
  no crash report. Swap chain methods (Wine's D3D11/D3D12 ones and 0096's) and the factory's
  CreateSwapChain* are now hybrid patchable (`DECLSPEC_CHPE_PATCHABLE`, so not static on
  ARM64EC: `DXGI_HOOKABLE`). Their vtable entries are x64 entries with a patchable prologue. Checked
  in the built DLL; not yet run with the overlay.
- `0129-wine-inf-lucida-console-is-a-mac-monospaced-font-from-proton.patch`: Proton 11.0-3 ships
  a generated "Lucida Console" (Valve 138d30cc), because without it programs get a proportional
  font and columns overlap. FineWine ships no generated fonts, so `wine.inf` maps the name to
  Menlo, then Monaco, Andale Mono and Courier New, as 0029 does for CJK. A real Lucida Console in
  the prefix still wins. Test: `tests/runtime/lucida-console.c`.

Patches 0130 to 0139 put Wine's own windows on native Mac components (the user's decision
of 2026-12-07; write-up:
[`docs/project-information/55-native-mac-ui-by-default.md`](../docs/project-information/55-native-mac-ui-by-default.md)).
Each has a switch to bring the Win32 dialog back; none changes a game's own interface.

- `0130-winemac-wineboot-progress-panels-and-the-configuration-update-as-a-mac-panel.patch`: a
  Mac progress panel in the Mac driver (`maclook_progress_*` in `maclook_client.h`), not shown
  while a game has captured the displays; wineboot's "configuration is being updated" window is
  its first user. `FINEWINE_NATIVE_PROGRESS=0` keeps the classic dialogs.
- `0131-browseui-iprogressdialog-as-a-mac-progress-panel.patch`: `IProgressDialog` drives that
  panel; its dialog still exists, hidden, and Cancel still reaches `HasUserCancelled`.
- `0132-shell32-file-operation-confirmations-as-mac-alerts.patch`: `SHFileOperation`'s
  confirmations (delete, overwrite, move to Trash) as an `NSAlert` with the same answers and
  their translated text.
- `0133-appwiz-cpl-the-mono-and-gecko-installers-as-a-mac-alert-and-progress-panel.patch`: the
  Wine Mono / Gecko prompt as an alert, the download under a progress panel.
- `0134-winedbg-the-program-error-dialog-as-a-mac-alert.patch`: "Program Error" as a critical
  alert; Show Details opens winedbg's classic details window.
- `0135-shell32-shellabout-as-a-mac-alert.patch`: `ShellAbout` as an alert with the program's
  icon.
- `0136-wineboot-a-program-that-does-not-answer-at-shut-down-as-a-mac-alert.patch`: wineboot's
  end-task window as a non-blocking warning alert (closes if the program quits meanwhile).
- `0137-user32-win32u-wine-s-own-dialogs-and-programs-in-the-mac-s-system-font.patch`: Wine's own
  programs (winecfg, regedit, notepad and the rest) and dialogs from Wine's built-in modules use
  the Mac's system font at 13 pt; a program's own dialogs and named fonts are unchanged.
  `FINEWINE_MAC_FONT=0` turns it off. Test: `tests/runtime/mac-system-font.c`.
- `0138-user32-comctl32-live-mac-controls-in-wine-s-own-programs.patch`: the live controls of
  0110 are on by default in Wine's own programs (the list of 0137), still off for others.
- `0139-comctl32-tooltips-in-wine-s-own-programs-look-like-the-mac-s.patch`: plain tooltips in
  Wine's own programs get the Mac's tooltip colours and rounded corners.

Keyboard, mouse and activation fixes after the tester reports of 2026-12-08 (write-up for the
input-method ones:
[`docs/project-information/35-keys-with-a-chinese-input-method.md`](../docs/project-information/35-keys-with-a-chinese-input-method.md)):

- `0140-winemac-a-key-waits-at-most-250-ms-for-the-mac-input-method.patch`: the wait of 0061 and
  0114 for macOS's input method on the main thread had no limit (Genshin Impact on a Chinese Mac
  still froze on a key press). It now gives up after 250 ms: the key goes to the program as it
  is, an error line is logged, and later keys skip the input method until the late call ends.
- `0141-server-ending-a-job-holds-each-process-while-it-ends-the-others.patch`: `terminate_job`
  could walk into a process freed while it ended another, and wineserver stopped on an
  assertion, taking every program of the prefix with it (force-quitting a game the HoYoverse
  launcher started). Every process and child job is now held while the job is ended. An
  upstream Wine bug, still in 12.0-rc1.
- `0142-winemac-game-windows-type-in-english-whatever-the-mac-s-input-source.patch`: while a
  window a game draws into with the GPU is key and the Mac's input source is an input method,
  the Mac switches to the user's last ASCII-capable layout (normally ABC), and back when the
  game leaves the front. A source the user picks while playing is left alone; a record in the
  temporary folder restores the input method after a force quit.
  `FINEWINE_GAME_INPUT_SOURCE=0` turns it off.
- `0143-winemac-a-plain-keyboard-layout-is-never-an-input-method-layout.patch`: a plain keyboard
  layout of a language Windows has input methods for (Vietnamese, Devanagari, Tamil...) got
  that language's input-method HKL, so every key took the input-method path; it now gets a
  layout HKL of its own.
- `0144-winemac-raw-mouse-input-from-game-controller-only-when-it-delivers.patch`: Wine 12 takes
  raw mouse movement from GameController's `GCMouse`, which only the active app gets, so a game
  in front but not active had a camera that would not move (Star Rail, Zenless Zone Zero, Petit
  Planet). GameController now counts only while it has delivered a move in the last second;
  otherwise the ordinary mouse events carry the movement, as before Wine 12.
- `0145-ntdll-a-program-s-bundle-starts-with-finewine-s-icon.patch`: the bundle of 0024 starts
  with FineWine's icon, so a game's first start no longer shows a blank icon in the Dock and Game
  Mode's notice; 0032 still writes the program's own icon over it.
- `0146-winemac-a-program-macos-leaves-inactive-at-start-activates-itself-once.patch`: since
  macOS 14 an app is activated only if the active one yields, and a game started by a hidden
  launcher found nobody to yield. A program that has never been active and is still inactive
  one second after asking is activated once with `activateIgnoringOtherApps:`. Checked on macOS
  27.3. `FINEWINE_FORCE_ACTIVATION=0` turns it off.
- `0147-ntdll-winemac-each-program-s-bundle-has-its-own-identifier-and-icon.patch`: Screen Time
  counts an app, and Game Mode's notice finds its icon, by bundle identifier, and every bundle of
  0024 had the loader's (`org.finewine.game` / `org.finewine.program`), so Screen Time counted
  every game as "FineWine Game". Each bundle now gets its own: the loader's, the name in letters
  and digits, and a hash of the whole name (`org.finewine.game.Cool-Game-Deluxe-54899041`), the
  same in every prefix. The icon the app names in `FINEWINE_APP_ICON` goes into the bundle before
  the program starts, replacing only FineWine's icon (0145) or one put there this way before;
  an icon the program set itself (0032) stays. winemac re-registers a changed bundle with
  LaunchServices at start-up (`FINEWINE_BUNDLE_CHANGED`). Checked with a test program: macOS
  registers the running process under the new identifier; Screen Time itself not yet looked at.
- `0155-arm64ec-exit-thunks-for-the-c-runtime-calls-the-compiler-makes-on-its-own.patch`:
  nine Wine modules need exit thunks when an implicit call goes to Microsoft's x64 code.
  `vcruntime140_1` needs only `memmove` and the SEH handler. The nine rebuilt DLLs kept
  their 3.5.1 imports and passed the Visual C++ thunk check (doc 61).
- `0155-ntdll-arm64ec-stop-a-stalled-leaf-unwind-in-exception-search.patch`: after a stack
  overflow, the ARM64EC exception search spent two minutes unwinding the same frame. For a
  return address Wine looks up the preceding instruction, but a leaf with no unwind entry
  returns to the link register without moving the stack pointer. If both the actual PC and SP
  stay unchanged on such a return, stop the search with the original exception unhandled.
  This stops the spin, not the preceding stack overflow. `tests/test-arm64ec-unwind.py`
  runs the search from the patched Wine source with a bounded, scripted unwinder.
- `0156-ntdll-rebase-fixed-low-x64-mingw-images.patch`: some x64 MinGW launchers use
  RIP-relative code but their startup tables need addresses below 4 GB, unavailable on
  Apple silicon. Wine adjusts the tables in its private mapping, not the file. This needs
  GNU ld's recognizable reference, TLS and constructor tables; it cannot recover arbitrary
  missing relocations. Checked by `tests/runtime/fixed-x64.c` with MinGW GCC.

Dropped in the move to Wine 12.0-rc1 because upstream has them (doc 54): `0104` (msi: x64 custom
actions in an x64/ARM64EC custom action server on ARM64; upstream a1e2ee08) and `0125` (win32u:
8-bit bitmaps from an 8-bit display DC get the default palette; upstream 80bac988, Wine bug
60531). Their numbers stay unused, as does `0089`.

## `fex/` — the x64 emulator

Applied by `scripts/build-fex.sh` to FEX at the commit pinned in `finewine-sources.lock`
(release FEX-2612). FEX's Windows ARM64EC build is installed in the runtime as `xtajit64.dll`,
and its WOW64 build (for 32-bit programs) as `xtajit.dll`. All are FineWine's own local patches:
FEX does not accept AI-written code, so none is sent upstream. Moving FEX: test the new build in
a private prefix first ([53-fex-2612-update.md](../docs/project-information/53-fex-2612-update.md)).

Both Windows builds use the ordinary calling convention for fallback helpers. The pinned
compiler's `preserve_all` code overwrote a saved register in x87 sine and cosine, corrupting
loop indices in x64 programs. `tests/runtime/x87-precision.c` checks the index and the result
in both precision modes.

| Patch | What it does |
|---|---|
| `0001` | read the TEB from thread-specific data on macOS (not x18) |
| `0002` | guard the call-return stack with whole 16K host pages |
| `0003` | name an unknown ARM CPU as the host does ("Apple M3") |
| `0004` | conditional loops can be suspended (Genshin warning-screen freeze) |
| `0005` | commit the lookup tables a piece at a time under Wine |
| `0006` | rpmalloc commits a page as its blocks are handed out |
| `0007` | commit call-return stacks and compile buffers as they are used |
| `0008` | a compact record of each thread's cached blocks |
| `0009` | remove the overcommit mark before freeing the tables (upstream ordering bug) |
| `0010` | switches to turn off piecewise commit and the loop-suspend check |
| `0011` | 32-bit guests in a window above 4 GB |
| `0012` | 32-bit guests: FEX's own data read through guest memory operations |
| `0013` | ARM64EC: dropping a block from generated code counts as inside the emulator |
| `0014` | trap writes to generated code a host page at a time (issue 128) |
| `0015` | Wine's processor count; FineWine's names for Wine's exports |
| `0016` | the hidden hypervisor bit hides the hypervisor leaves too |
| `0017` | take `CTR_EL0` from the registry, not the register (FEX-2612 on macOS) |

- `0001-arm64ec-read-the-teb-from-thread-specific-data-on-macos.patch` replaces FEX's ten reads
  of the TEB through x18 with the thread-specific data lookup the runtime uses.
- `0002-windows-guard-the-call-ret-stack-with-whole-host-pages.patch`: the call-return stack's
  guard pages are 64 KB, whole 16 KB Mac pages, instead of 4 KB.
- `0003-cpuid-name-an-unknown-arm-cpu-as-the-host-does.patch`: x64 programs are told the Mac's
  own name for its CPU ("Apple M3") instead of "Unknown ARM CPU" (macOS does not give programs
  the CPU ID FEX names CPUs by). The source form of the patcher's `ArmEmulatorIdentity` brand
  edit for CrossOver ARM. Its other part, the hypervisor bit, is FineWine's "Hide the hypervisor
  flag" setting (`FEX_HIDEHYPERVISORBIT=1`), on by default.
- `0004-jit-let-conditional-loops-be-suspended.patch`: a thread spinning in a loop that ends in a
  conditional jump back can be suspended. FEX looked for suspend requests only at block starts
  and unconditional jumps back, so SuspendThread + GetThreadContext on such a thread waited
  forever. Garbage collectors stop threads this way; Genshin Impact froze on its warning screen.
  Costs about 5% in a three-instruction loop, less in real ones. Tested by
  `tests/runtime/suspend-spin.c`.
- `0005-windows-commit-the-lookup-tables-a-piece-at-a-time-under-wine.patch`: each emulated
  thread reserves 272 MB for its block lookup tables. Under Wine FEX committed all of it at the
  first use; on Windows it commits 64 KB around each fault, and now does the same under Wine.
  Committed memory can be read, and on macOS a page that is only read still becomes real memory.
  Arknights: Endfield reads through its writable memory and grew to 40 GB in seven minutes.
  Tested by `tests/runtime/scan-memory.c` (16 idle threads: about 5 GB before, 370 MB after).
- `0006-rpmalloc-commit-a-page-as-its-blocks-are-handed-out.patch`: FEX's allocator committed
  a whole page at first use, 4 MB for an object up to 256 KB and 64 MB for one up to 8 MB. It
  hands blocks out in address order, so a page is now committed in 64 KB pieces as far as its
  blocks have been handed out. 6.5 GB of Endfield's 15.4 GB was in these pages. The patch
  reaches into the `External/rpmalloc` submodule; `git apply` in the FEX tree handles that.
- `0007-windows-commit-call-return-stacks-and-compile-buffers-as-they-are-used.patch`: the
  4 MB call-return stack and the 8 and 16 MB compile buffers of each thread are reserved and
  committed by the fault handler 64 KB at a time (`FEXCore::Allocator::VirtualOvercommit`).
  Only for memory that system calls never see. With 0006: 32 threads that ran 24,000 blocks
  each and then had all their memory read went from 1655 MB to 265 MB; speed unchanged.
- `0008-lookup-cache-a-compact-record-of-each-threads-cached-blocks.patch`: with
  `FEX_COMPACTBLOCKRECORDS=1`, each thread's record of the blocks it has cached is a sorted
  array of 32-bit offsets for each page of guest code instead of a hash set (about 60 bytes a
  block). On by default in FineWine prefixes; can be toggled off if a game misbehaves. In a
  32-thread test FEX's heap went from 103 MB to 56 MB. Tested either way by
  `tests/runtime/code-rewrite.c`.
- `0009-lookup-cache-remove-the-overcommit-mark-before-freeing-the-tables.patch`: an exiting
  thread freed its lookup tables and then removed their mark from the list of ranges that are
  committed on a fault; a thread starting in between could get the same address and lose its
  own mark, and then hung in exception handling. An upstream ordering bug.
  `tests/runtime/thread-churn.c` hung every time before.
- `0010-switches-to-turn-off-piecewise-commit-and-the-loop-suspend-check.patch`: for finding
  a fault without another build. `FEX_EAGERCOMMIT=1` commits lookup tables, allocator pages,
  call-return stacks and compile buffers whole again (undoes `0005`-`0007` at run time, and
  their memory saving); `FEX_NOLOOPSUSPENDCHECK=1` leaves out the check of `0004` (Genshin
  Impact then hangs again). `tests/runtime/reg-fault.c` checks that registers, flags and float
  state survive the commit faults taken in translated code.
- `0011-32-bit-guests-in-a-window-above-4-gb.patch`: the WOW64 build reaches all guest memory
  through a base (`FEX_GUEST_BASE`, 1 TB; see runtime patch 0043). Generated code adds it on
  every guest memory access, using x19 and x24, which are taken out of register allocation for
  32-bit guests; the decoder, the syscall bridge and the invalidation tracker convert between
  guest and host addresses (`FEXCore/Core/GuestBase.h`). The ARM64EC build has a base of zero
  at compile time and generates the code it did before.
- `0012-32-bit-guests-fex-s-own-data-read-through-guest-memory-operations.patch`: two places
  in the 32-bit build read FEX's own data with a guest memory operation, which 0011 sends
  through the guest's window: the x87 stack's slow path (now through the state register) and
  the segment descriptor table read when a segment register is loaded (now allocated inside
  the window). They worked only while FEX's memory happened to be inside the window.
- `0013-arm64ec-dropping-a-block-from-generated-code-counts-as-inside-the-emulator.patch`: the
  dispatcher's handler for a checked block whose code has changed was not marked as inside the
  emulator, so Wine reported its memory calls back while it held the code invalidation lock and
  the thread waited for itself. x64 programs hung with `FEX_SMCCHECKS=full` and would have with
  0014's check; the 32-bit build was not affected.
- `0014-windows-trap-writes-to-generated-code-a-host-page-at-a-time.patch`: a program that
  rewrites code it generated (a regular-expression or script compiler) tells nobody, so FEX
  traps the write by taking the write permission off the page. It did so 4K page by 4K page;
  the Mac's pages are 16K and Wine gives a host page every permission any of its four pages
  has, so the trap did nothing while a neighbour was writable, and lifting it for one page
  lifted it for four. Old translations kept running: HoYoPlay crashed in a Qt regular
  expression when a second game was located (issue 128). Pages are now trapped, untrapped and
  invalidated a host page at a time (16K under Wine on macOS); code that shares a host page
  with ordinary writable data cannot be trapped and is checked before each run instead.
  `FEX_SMCGRANULE=4096` puts the old unit back. Tested by `tests/runtime/code-rewrite-silent.c`.
  Write-up: [`docs/project-information/33-rewritten-code-and-16k-pages.md`](../docs/project-information/33-rewritten-code-and-16k-pages.md).
- `0015-windows-the-processor-count-wine-reports-and-finewine-s-names-for-wine-s-exports.patch`:
  FEX replaced the processor count Wine reports with its own plus one, so x64 and 32-bit
  programs saw one processor too many (9 on an 8-core Mac); Wine's count is kept, which also
  makes it follow `WINE_CPU_TOPOLOGY`. And FEX asks ntdll for `__finewine_get_version` and
  `__finewine_get_host_version` first, which a prefix that hides Wine's exports keeps.
- `0016-cpuid-hidden-hypervisor-bit-hides-the-hypervisor-leaves-too.patch`: with
  `FEX_HIDEHYPERVISORBIT=1` (the prefix setting "Hide the hypervisor flag", on by default) the
  hypervisor leaves from 0x40000000 answer zeros too; they named FEX ("FEXIFEXIEMU") to checks
  for a virtual machine whatever the bit said. Tested by `tests/runtime/cpu-identity.c`.
- `0017-windows-take-ctr-el0-from-the-registry-not-the-register.patch`: FEX-2612 reads the host's
  ID registers at process start, `CTR_EL0` with `mrs`, which macOS does not let programs do: every
  x64 and 32-bit program ended at once with an illegal instruction inside `xtajit64.dll` /
  `xtajit.dll`. The Windows front ends now take `CTR_EL0` from Wine's processor key
  (`CP 5801`), as they already did for every other ID register. `scripts/build-fex.sh` checks
  the built DLLs for the instruction. Write-up:
  [`docs/project-information/53-fex-2612-update.md`](../docs/project-information/53-fex-2612-update.md).

## `dxmt/` — Direct3D 10 and 11 on Metal

Applied by `scripts/build-dxmt.sh` to DXMT at `DXMT_COMMIT` in `finewine-sources.lock`, in name
order (two patches share the number `0009`). The DLLs are built for ARM64EC with
`build-arm64ec-finewine.txt`, and a second time for 32-bit programs.

| Patch | What it does | Origin |
|---|---|---|
| `0001` | hand Direct3D 12 swap chains to Wine's DXGI (`winedxgi.dll`) | FineWine (half of runtime 0007) |
| `0002` | NGX for Direct3D 12 and Vulkan, with frame generation | FineWine |
| `0003` | tell FineWine when a program starts rendering | FineWine |
| `0004` | upscale a picture smaller than its window with MetalFX | FineWine |
| `0005` | what Streamline asks about the GPU at start-up | FineWine |
| `0006` | register `nvngx` under the name newer NGX SDKs read | FineWine |
| `0007` | upscaling follows a switch that can be thrown while running | FineWine |
| `0008` | pointers of 32-bit programs in FineWine's memory window | FineWine |
| `0009` | Honkai: Star Rail gets the GPU identity of its sister games | FineWine |
| `0010` | tessellation quad workloads fit what the pipeline declares | Siliconium |
| `0011` | three-float typed buffer views read three floats | MacGameFix |
| `0012` | a missing multisample count falls back to the highest the GPU has | Siliconium |
| `0013` | a render target larger than the depth buffer is drawn without it | Siliconium |
| `0014` | God of War gets `defuseFma` | MacGameFix |
| `0015` | DLSS for Direct3D 12 on vkd3d-proton | FineWine |
| `0016` | shader and pipeline compiles reach the FineWine overlay | FineWine |
| `0017` | Streamline's DLSS-G sees frame interpolation available | FineWine |
| `0018` | HDR keeps its brightness and is tone-mapped to the screen | FineWine |
| `0019` | the shared overlay header has the pipeline counters | FineWine |
| `0020` | count Metal views per window (white screen on swap chain recreation) | contributed (pull request 144, issue 82) |

- `0001-dxgi-hand-direct3d-12-swap-chains-to-wine-s-dxgi.patch` is the DXMT half of runtime
  patch 0007: DXMT's DXGI forwards swap chain creation for a Direct3D 12 command queue to
  `winedxgi.dll`.
- `0002-nvngx-ngx-for-direct3d-12-and-vulkan-with-frame-generation.patch` adds the Direct3D 12
  and Vulkan NGX entry points to DXMT's `nvngx.dll`, with DLSS super resolution and frame
  generation. They do no rendering themselves: each evaluation is handed to MoltenVK
  (`patches/moltenvk/0004`), for Direct3D 12 through Wine's vkd3d (`patches/runtime/0009`).
- `0003-winemetal-tell-finewine-when-a-program-starts-rendering.patch` leaves the same marker
  as runtime patch 0011 when a program starts using Direct3D 10 or 11.
- `0004-d3d11-upscale-a-picture-smaller-than-its-window-with-metalfx.patch`: a swap chain whose
  buffers are smaller than its window is in display pixels (by 5% to 4x) is upscaled to the
  window's pixels with MetalFX's spatial scaler, instead of being stretched by the window
  server. `FINEWINE_METALFX_AUTO=0` turns it off.
- `0005-nvapi-dxgi-what-streamline-asks-about-the-gpu-at-startup.patch`: adds
  `NvAPI_GetLogicalGPUFromPhysicalGPU`, where NVIDIA's Streamline stopped at startup in Endfield
  with the GPU reported as NVIDIA, and makes DXGI and NVAPI report Wine's adapter LUID so it
  agrees with `D3DKMTEnumAdapters2` and Vulkan. Whether the game then offers DLSS is untested.
- `0006-dxgi-register-nvngx-under-the-name-newer-ngx-sdks-read.patch`: the NGX SDK inside
  Streamline 2.10 reads the folder of `nvngx.dll` from the value `NGXPath` (driver service key,
  then the global key), not `FullPath`. Both are now written. Without it every NGX call came
  back "not implemented" and Endfield offered no DLSS.
- `0007-d3d11-winemetal-upscaling-follows-a-switch-that-can-be-thrown-while-running.patch`: the
  Direct3D 11 upscaling of `0004` can be switched while a program runs. `FINEWINE_METALFX_AUTO=0`
  only says it starts off; the notification state `finewine.metalfx.<process id>` (1 on, 2 off)
  overrides it. `FINEWINE_METALFX_SWAPCHAIN=0` turns the mechanism off.
- `0008-winemetal-pointers-of-32-bit-programs-in-finewine-s-memory-window.patch`: DXMT for
  32-bit programs. `scripts/build-dxmt.sh` builds DXMT's Windows DLLs a second time for 32-bit
  x86 (DXMT's own `build-win32.txt`) into `lib/dxmt/i386-windows` and
  `lib/wine/i386-windows/winemetal.dll`; they call the same `winemetal.so`. Its 32-bit side
  passes pointers as 32-bit values in 64-bit fields, and the Mac side now adds the base of the
  program's memory window to them (runtime patch 0043) and takes it off a buffer's contents
  pointer that lies inside the window. The base is 0 in every other process. The NVIDIA
  stand-ins (DLSS as MetalFX) stay 64-bit only.
- `0009-config-honkai-star-rail-gets-the-gpu-identity-of-its-sister-games.patch`: adds
  `StarRail.exe` to DXMT's built-in setting that reports an AMD Radeon Pro 5300M to Genshin
  Impact and Zenless Zone Zero; it had been told "Apple M5" with vendor and device id 0.
- `0010-airconv-tessellation-quad-workloads-fit-what-the-pipeline-declares.patch`: the quad
  domain could make one tessellation workload more than its payload had room for (from
  Siliconium: Advanced Warfare, Infinite Warfare, WWII).
- `0011-d3d11-airconv-three-float-typed-buffer-views-read-three-floats.patch`: an
  `R32G32B32` buffer view gave a shader one float per element (Mortal Kombat 11's faces,
  found by MacGameFix).
- `0012-d3d11-a-multisample-count-the-gpu-lacks-falls-back-to-the-highest-it-has.patch`: a
  texture asked for with 8 samples is made with the most the GPU has instead of failing
  (Black Ops III, Siliconium).
- `0013-d3d11-a-render-target-larger-than-the-depth-buffer-is-drawn-without-it.patch`: such a
  set of views is bound without the depth buffer instead of being refused (Black Ops III,
  Siliconium).
- `0014-config-god-of-war-gets-the-unfused-multiply-add-of-shadow-of-the-tomb-raider.patch`:
  DXMT's `defuseFma` for God of War's depth prepass (white specks, MacGameFix).
- `0015-nvngx-nvapi-dlss-for-direct3d-12-on-vkd3d-proton.patch`: DLSS for Direct3D 12 on
  vkd3d-proton. nvngx.dll asks the command list's device for `ID3D12DXVKInteropDevice1`, takes
  each resource's VkImage from it and records FineWine's MetalFX request between
  `BeginVkCommandBufferInterop` and `EndVkCommandBufferInterop`, with a full barrier on either
  side; Wine's vkd3d keeps the two FineWine GUIDs of runtime patch 0009. The request goes only to
  a driver that takes it (MoltenVK's driver id, or "FineWine MetalFX" in `driverInfo`, checked
  once for the process and once for vkd3d-proton's device); elsewhere DLSS is reported as not
  available. NVAPI gains the Direct3D 12 calls Control Resonant asks for
  (`SetCreatePipelineStateOptions`) and those dxvk-nvapi answers for an Ada GPU (shader
  extensions off, graphics and ray tracing caps, meta commands none, Reflex markers as no-ops);
  the depth-bounds calls are left out, as KosmicKrisp has no depth bounds.
- `0016-winemetal-shader-and-pipeline-compiles-reach-the-finewine-overlay.patch`: DXBC→AIR
  translations (`SM50Compile` and the tessellation and geometry stage thunks, 64-bit and
  32-bit; any thread) and the pipeline states made on Direct3D 11's pipeline workers count into
  runtime 0098's `finewine_shader_activity` block. The workers mark themselves once with the
  new `WMTSetShaderCompileThread` (unix call 146, exported by both `winemetal.dll` builds);
  DXMT's own clear, copy and presenter pipelines and DXMT shader-cache hits do not count.
  Direct3D 12 is not touched.
- `0017-nvngx-streamline-s-dlss-g-sees-frame-interpolation-available.patch`: Streamline's
  `sl.dlss_g` (by its disassembly) reads both `FrameGeneration.Available` and
  `FrameInterpolation.Available` from the NGX capability parameters. The shim's `GetCapabilityParameters` (Direct3D 12 / Vulkan path, `nvngx_moltenvk.cpp`)
  now sets `FrameInterpolation.Available` (and its `FeatureInitResult` / `NeedsUpdatedDriver`)
  alongside `FrameGeneration` — supported when the driver takes the MetalFX request, not
  supported otherwise. The MetalFX frame interpolator does the work for either name. (Tested with
  Control Resonant's Streamline 2.12: DLSS-G was reported supported without this too, so it only
  keeps the two names in step.)
- `0018-d3d11-dxmt-hdr-keeps-its-brightness-and-is-tone-mapped-to-the-screen.patch`: the
  washed-out HDR picture. DXMT's present shader multiplied every HDR frame by current/potential
  EDR headroom (a quarter of the brightness at typical settings) and its tone mapping lifted
  blacks to 1 nit. Now HDR keeps its levels and only highlights above the current headroom ×
  100 nits are tone-mapped (BT.2408 EETF), from the peak the game was told about or its HDR10
  metadata, which SetHDRMetaData now passes on (upstream returned before using it). MetalFX
  upscaling of float back buffers uses the HDR mode. `FINEWINE_HDR_LOG=1` prints what the layer
  got. Write-up: [`docs/project-information/46-hdr.md`](../docs/project-information/46-hdr.md).
- `0019-winemetal-the-shared-overlay-header-has-the-pipeline-counters.patch`: the header copy
  of runtime 0117 (pipeline counters, 72 bytes). DXMT does not use the new fields.
- `0020-winemetal-refcount-metal-view-per-window.patch`: the Mac driver hands out one Metal view
  per window without retaining it, and a swap chain's teardown released it. A game that makes a
  new swap chain on the same window before releasing the old one (resolution, full-screen,
  V-Sync or focus changes) lost the view the new one presented into: a white window (issue 82,
  pull request 144). The Metal view and layer are now counted per window in
  `winemetal_unix.c` and released with the last swap chain. Numbered 0009 until 2026-12-10 (it shared
  that number with the Star Rail patch); moved to the end, where it applies cleanly and gives
  the same source. Test: `tests/runtime/d3d11-window.c`.
- `build-arm64ec-finewine.txt` is the meson cross file `scripts/build-dxmt.sh` builds DXMT with.
  It is DXMT's own ARM64EC cross file plus one linker flag (see the comment in the file).

## `dxvk/` — DXVK's Direct3D 9, for the FineWine runtime

Applied by `scripts/build-dxvk.sh` to DXVK 1.10.3 as it is in CrossOver's source archive (which
has CodeWeavers' changes for MoltenVK). Only `d3d9.dll` is built, for 32-bit and 64-bit
programs; it is what the prefix setting "Direct3D 9 and older on Vulkan" uses.

| Patch | What it does | Origin |
|---|---|---|
| `0001` | builds with llvm-mingw 2025's MinGW headers | FineWine |
| `0002` | one shader variable for a sampler's binding (Metal) | FineWine |
| `0003` | a pixel shader's push constants are declared with their size (a DXVK slip) | FineWine |

- `0001-build-with-the-mingw-headers-of-llvm-mingw-2025.patch`: a structure the MinGW headers
  now define themselves, and a missing `<algorithm>`.
- `0002-d3d9-one-shader-variable-for-a-sampler-s-binding.patch`: DXVK gives every sampler a
  colour and a depth-comparing shader variable at one binding, which Metal cannot have, so no
  shader that samples a texture compiled (Portal 2: a black screen). One variable per
  sampler now (`d3d9.singleSamplerVariant`); the cost is depth-comparing sampling, which some
  games draw shadows with.
- `0003-d3d9-a-pixel-shader-s-push-constants-are-declared-with-their-size.patch`: a slip in
  DXVK (`pushConstSize = m_pushConstOffset`) left pixel shaders older than 3.0 without declared
  push constants; MoltenVK then did not bind them, the shader read an unbound buffer and the
  GPU dropped the command buffer (Portal 2 froze while loading, "Lost VkDevice").

MoltenVK's side of it is `moltenvk/0007-features-dxvk-asks-for-when-finewine-runs-direct3d-9-on-it.patch`:
with `FINEWINE_DXVK_FEATURES=1` the runtime's MoltenVK reports geometry shaders, cull
distances, 64-bit floats and depth clamping, which DXVK will not create a device without and
Direct3D 9 does not use. FineWine sets the variable only together with the setting.

## `gldirect/` — GLDirect 5, OpenGL 1.x on Direct3D 9

Applied by `scripts/build-gldirect.sh` to github.com/MrRendroc/gldirect at the commit in
`finewine-sources.lock`. Builds a 32-bit `opengl32.dll` for old OpenGL games (Call of Duty,
United Offensive), which then draw through DXVK's Direct3D 9. See
[36-fixes-from-siliconium-and-macgamefix.md](../docs/project-information/36-fixes-from-siliconium-and-macgamefix.md) for how it is used and what Wine still lacks for it.

| Patch | What it does | Origin |
|---|---|---|
| `0001` | mingw port, S3TC, effect cache, shader alpha test and fog | Siliconium (MIT), unchanged |

- `0001-siliconium-mingw-port-s3tc-effect-cache-shader-alpha-test-and-fog.patch`:
  Siliconium's `kit/patches/gldirect-cod1.patch` (MIT), unchanged below a header naming it.
  The mingw port, S3TC textures, the compiled-effect cache and worker thread, fewer effect
  variants, and the GL alpha test, fog and directional lights done in the shaders.

llvm-mingw's clang needs no source changes, only `-Wno-error=incompatible-pointer-types`
(set in the script).

## `mtld3d/` — mtld3d's Mac side

Applied by `scripts/build-mtld3d.sh build` to github.com/athei/mtld3d at the commit of the
release in `finewine-sources.lock` (`MTLD3D_*`). Only `mtld3d.so` is built from source (Rust,
the crates its `unix/Cargo.lock` pins); the DLLs are the release's.

| Patch | What it does | Origin |
|---|---|---|
| `0001` | pointers of 32-bit programs in FineWine's memory window | FineWine |
| `0002` | shader and pipeline compiles reach the FineWine overlay | FineWine |
| `0003` | the overlay block mirror has the pipeline counters | FineWine |

- `0001-unix-pointers-of-32-bit-programs-in-finewine-s-memory-window.patch`: the i386 DLLs
  pass 32-bit addresses, and `mtld3d.so` used them without the base of the program's memory
  window (runtime patch 0043), so a 32-bit program hung on its first Direct3D 9 call. One
  module (`unix/shared/src/wow_window.rs`) reads `__wine_wow_window_base` and translates; the
  completion cell handed back to the 32-bit side loses the base again. The base is 0 in every
  other process. With a built `mtld3d.so` the script also installs the release's
  `i386-windows` DLLs.
- `0002-shader-and-pipeline-compiles-reach-the-finewine-overlay.patch`: `mtld3d.so` counts
  each MSL library and render pipeline it compiles (`compile_shader_library`,
  `create_render_pipeline`; live and prewarm) into runtime 0098's block, through a Rust mirror
  of the header (`unix/unix/src/shader_activity.rs`), and reports the prewarm list as `queued`.
  Its helper pipelines (present, blit, clears, uploads, depth transfer) stay out. The Metal view
  exists before the prewarm starts (`AttachMetalLayer` comes before `spawn_native_encoder`).
- `0003-the-overlay-block-mirror-has-the-pipeline-counters.patch`: the Rust mirror of the block
  gets runtime 0117's three pipeline counters (72 bytes); mtld3d does not use them.

## `moltenvk/` — FineWine's additions to MoltenVK

Applied by `MVK_FLAVOR=finewine scripts/build-moltenvk.sh` after `patches/x64/moltenvk`, to the
MoltenVK that goes into the FineWine runtime only (`build/moltenvk-out-finewine`). The MoltenVK
builds for the CrossOver payloads do not get these. Apache-2.0, like MoltenVK.

| Patch | What it does | Origin |
|---|---|---|
| `0001` | ray queries on Metal acceleration structures | FineWine |
| `0002` | acceleration structure host commands, serialization and queries | FineWine |
| `0003` | ray tracing pipelines as one compute shader | FineWine |
| `spirv-cross/0001` | `CandidateAABBOpaque` was inverted | FineWine |
| `0004` | MetalFX as a command (DLSS); reported GPU ids | FineWine |
| `0005` | the pipeline cache header carries the reported GPU ids | FineWine |
| `0006` | upscale a swapchain smaller than its window with MetalFX | FineWine |
| `0007` | features DXVK asks for when FineWine runs Direct3D 9 on it | FineWine |
| `0008` | shader and pipeline compiles reach the FineWine overlay | FineWine |
| `0009` | HDR swapchains get HDR10 metadata so macOS tone-maps them | FineWine |
| `0010` | the shared overlay header has the pipeline counters | FineWine |

- `0001-ray-queries-on-metal-acceleration-structures.patch` adds `VK_KHR_acceleration_structure`
  and `VK_KHR_ray_query` on macOS 15 and later: acceleration structure objects, builds, updates,
  copies, build sizes, and the descriptor type, on Metal acceleration structures.
- `0002-acceleration-structure-host-commands-serialization-and-queries.patch` adds the rest of
  that extension: building and copying on the host, the compacted-size and serialization-size
  queries, and serializing a structure and reading it back. Metal cannot serialize an
  acceleration structure, so what is written is what it was built from.
- `0003-ray-tracing-pipelines-as-one-compute-shader.patch` adds `VK_KHR_ray_tracing_pipeline`.
  Metal has no ray tracing shader stages, so a new SPIR-V pass in MoltenVKShaderConverter
  merges a pipeline's shaders into one compute shader built on ray queries, and
  `vkCmdTraceRaysKHR` dispatches it with one thread per ray.
- `spirv-cross/0001-msl-candidate-aabb-opaque-was-inverted.patch` fixes a ray query operation
  SPIRV-Cross translated to its opposite; the pipeline lowering depends on it.
- `0004-metalfx-as-a-command-and-reported-gpu-ids.patch` adds a command that records a MetalFX
  upscale or frame interpolation in a command buffer, which is what DLSS is mapped to for
  Direct3D 12 and Vulkan programs, and lets a prefix choose the GPU ids Vulkan reports.
- `0005-pipeline-cache-header-carries-the-reported-gpu-ids.patch`: with another GPU reported,
  the pipeline cache header still carried Apple's ids, so Unity (Endfield) dropped its cache and
  stopped saving it. The header now carries the reported ids.
- `0006-upscale-a-swapchain-smaller-than-its-window-with-metalfx.patch`: a swapchain smaller than
  its layer is in display pixels (a lower resolution in a game, a render size, Retina mode off)
  is drawn off screen and upscaled into the drawable with MetalFX's spatial scaler at present:
  what `patches/dxmt/0004` does for Direct3D 11, for Vulkan and Direct3D 12. Same switches as
  DXMT (`FINEWINE_METALFX_AUTO`, `finewine.metalfx.<process id>`, `FINEWINE_METALFX_SWAPCHAIN=0`).
- `0007-features-dxvk-asks-for-when-finewine-runs-direct3d-9-on-it.patch`: with
  `FINEWINE_DXVK_FEATURES=1`, features DXVK will not create a device without; see the
  [`dxvk/`](#dxvk--dxvks-direct3d-9-for-the-finewine-runtime) section.
- `0008-shader-and-pipeline-compiles-reach-the-finewine-overlay.patch`: the Metal libraries,
  function specializations and pipeline states MoltenVK compiles for the program, including
  the pipeline cache's background replay, count into runtime 0098's `finewine_shader_activity`
  block (`Utility/finewine_shader_activity.h`, `MVKFineWineShaderActivity.h`), on the calling
  thread. Support shaders, the watermark and library cache hits do not count; a pipeline
  already in MoltenVK's caches still counts its pipeline state and specializations, which Metal
  makes again. Test: `tests/moltenvk/shader-activity.c`.
- `0009-hdr-swapchains-get-hdr10-metadata-so-macos-tone-maps-them.patch`: HDR swapchains
  (PQ, scRGB) get CAEDRMetadata from the start, so macOS tone-maps to the screen's current
  headroom instead of clipping; the game's metadata (vkSetHdrMetadataEXT) is built with the
  right opticalOutputScale (80 for scRGB, 10,000 otherwise; upstream's 1 makes scRGB near
  black) and is ignored for SDR swapchains; MetalFX upscaling of float swapchains uses the HDR
  colour mode. `FINEWINE_HDR_LOG=1` prints what the layer got. Write-up: [`docs/project-information/46-hdr.md`](../docs/project-information/46-hdr.md).
- `0010-the-shared-overlay-header-has-the-pipeline-counters.patch`: the header copy of runtime
  0117 (pipeline counters, 72 bytes). MoltenVK does not use the new fields.

The patches apply as a series on `0001`. Details and limits are in
[`docs/project-information/21-metal4-and-ray-tracing.md`](../docs/project-information/21-metal4-and-ray-tracing.md).

## `kosmickrisp/` — KosmicKrisp, the runtime's second Vulkan driver

Applied by `scripts/build-kosmickrisp.sh` to Mesa at the commit in `finewine-sources.lock`
(`MESA_*`), in name order. Only the KosmicKrisp driver (Vulkan on Metal) is built, for arm64
and macOS 26.0 and later; it goes into the runtime as
`lib/kosmickrisp/libvulkan_kosmickrisp.dylib`, and a prefix uses it with
`FINEWINE_VULKAN_DRIVER=kosmickrisp` (runtime patch 0095). With the variable unset the runtime uses
MoltenVK; the app sets KosmicKrisp for new prefixes on macOS 26 and later. The
first three patches close the gaps that kept vkd3d-proton from creating a device or offering
Shader Model 6.2 and above; they are ported from Mach9's Mesa fork (github.com/athei/mesa,
branch `macos-patched`; MIT, as Mesa; LLM-generated upstream of Mach9 and carried by the
user's decision). See [37-kosmickrisp-and-vkd3d-proton.md](../docs/project-information/37-kosmickrisp-and-vkd3d-proton.md).

| Patch | What it does | Origin |
|---|---|---|
| `0001` | transform feedback | Mach9 441644ace |
| `0002` | single-texel alignment for texel buffer views | Mach9 b5b1758ff |
| `0003` | denormal preserve and flush-to-zero for 32-bit floats | Mach9 6be324baa |
| `0004` | transform feedback counter copies run in order | FineWine |
| `0005` | a swapchain not the size of its layer is stretched | FineWine |
| `0006` | sampler min/max reduction emulated before Apple family 10 | Mach9 31852efe, a30df858 |
| `0007` | custom border colours and border colour swizzle by default | Mach9 c4667264 |
| `0008` | compute shader derivatives | Mach9 87d726df + FineWine fix |
| `0009` | 64-bit atomics on buffers, shared memory and R64 images | Mach9 a8a4de11 |
| `0010` | wireframe polygons through Metal's triangle fill mode | Mach9 e9f4bc19 (part) |
| `0011` | shader, image and limit fixes found by the Vulkan CTS | Mach9 11053cf4, acd5376e |
| `0012` | the emulated barrier returns to one serial thread | Mach9 0349fadc |
| `0013` | FIFO presents paced by a minimum duration | Mach9 073a4f86 |
| `0014` | the surface and its swapchains keep a reference to the layer | Mach9 4bf71394 |
| `0015` | presents the compositor holds are not waited on | Mach9 5fcb98bc |
| `0016` | drawables made resident per blit, not per queue | Mach9 9a6dbc6e |
| `0017` | render pipelines follow the colour attachments of the pass | FineWine |
| `0018` | a stand-in for a blended colour attachment the pass lacks | FineWine |
| `0019` | MetalFX as a command for DLSS on Direct3D 12 and Vulkan | FineWine |
| `0020` | upscale a swapchain smaller than its window with MetalFX | FineWine |
| `0021` | report the GPU a prefix asks for, except to vkd3d | FineWine |
| `0022` | device generated commands | Mach9 e1c0fdbf (after Hadron) |
| `0023` | device generated commands with geometry shaders | Mach9 a86f1cbe |
| `0024` | device generated commands wait for what their kernels wrote | FineWine |
| `0025` | shader and pipeline compiles reach the FineWine overlay | FineWine |
| `0026` | log GPU failures and Vulkan errors when asked | FineWine |
| `0027` | per-lane atomic operands after subgroup loops (`KK_WORKAROUND_21`) | FineWine |
| `0028` | the geometry heap grows; draws that do not fit come out empty | FineWine |
| `0029` | hang diagnostics when debug logging is on | FineWine |
| `0030` | a copy-stage barrier also waits for compute dispatches | FineWine |
| `0031` | generated draws run only the sequences the count gives (ICBs) | FineWine |
| `0032` | command allocators above a size are released, not pooled | FineWine |
| `0033` | preprocessed generated draws run inside the render pass | FineWine |
| `0034` | generated commands are sized by what their calls used | FineWine |
| `0035` | timestamp query pools above 4096 span several counter heaps | FineWine |
| `0036` | a pipeline archive on disk per prefix | FineWine |
| `0037` | shaders keep their MSL compressed once their pipelines exist | FineWine |
| `0038` | pipeline recipes for shader preparation | FineWine |
| `0039` | HDR10 swapchains get EDR and HDR metadata with the right scale | FineWine |
| `0040` | pipelines reach the FineWine overlay, with cache hits | FineWine |
| `0041` | MSL values are declared where they are defined | FineWine |
| `0042` | packed MSL uses zlib's fastest level | FineWine |
| `0043` | a cap on forced loop unrolling | FineWine |
| `0044` | compiled shaders are kept in Mesa's disk cache | FineWine |
| `0045` | compile statistics in the driver log | FineWine |
| `0046` | custom border emulation has a size budget | FineWine |
| `0047` | null descriptors read stand-in textures instead of branching | FineWine |
| `0048` | render pipelines Metal cannot build for ICBs are built without | FineWine |

- `0001-kk-transform-feedback.patch`: VK_EXT_transform_feedback, which vkd3d-proton will not
  create a device without ("Lacking support for transform feedback") and Direct3D stream
  output is built on. It runs through the driver's geometry shader emulation: buffer and
  counter bindings, stream queries and draws from a byte count. From Mach9 441644ace, with six
  hunks placed by hand for the locked commit.

- `0002-kk-single-texel-alignment-for-texel-buffer-views.patch`: vkd3d-proton also refuses a
  device unless texel buffer views may start at any element. Metal wants the offset aligned
  (16 bytes), so a view is created at the aligned offset below and shaders add the texels in
  between; `maxTexelBufferElements` is 15 lower. From Mach9 b5b1758ff, unchanged.

- `0003-kk-denormal-preserve-and-flush-to-zero-for-32-bit-floats.patch`: vkd3d-proton offers
  Shader Model 6.2 and above only with denormal controls for 32-bit floats. They are now
  reported, and a shader that asks for either mode gets the operations Metal treats otherwise
  done in software (new `kk_nir_lower_denorm.c`). The 16-bit preserve flag is Mach9's claim
  and was not checked. From Mach9 6be324baa, with three hunks placed by hand.

- `0004-kk-transform-feedback-counter-copies-run-in-order.patch`: FineWine's fix on top of
  0001. Stopping transform feedback into a counter buffer and resuming from it lost the
  position, and a byte-count draw drew a wrong number of vertices: the counter copies are
  compute dispatches, which Metal 4 runs in no fixed order without a barrier between them.
  Barriers are added around them. Found and checked with a native test (30 runs of 30).

- `0005-wsi-metal-a-swapchain-that-is-not-the-size-of-its-layer-is-stretched.patch`:
  FineWine's change to Mesa's Metal window code. A swap chain smaller than its layer (a render
  size below 100%, an emulated display mode) was already stretched to the window by Core
  Animation, but the driver said it supports no scaling and returned `VK_SUBOPTIMAL_KHR` from
  every present (712 of 712 at render size 75%), which makes a program create its swap chain
  again after every frame. It now reports stretching, honours the request for it, and
  presents without that result (0 of 713). Checked with `tests/runtime/vulkan-upscale.c`.

Rendering fixes for Direct3D 12 games on vkd3d-proton (phase 5, Control Resonant's grey
world). 0006 to 0016 are ported from Mach9's fork (commit ids, the author and the MIT licence
in each patch; several say they are based on Hadron's patches); 0017 and 0018 are FineWine's.
Each was checked with a native test that loads the driver directly (in
`build/kk-render-build`) and the Wine-side tests named below.

- `0006-kk-sampler-min-max-reduction-emulated-before-apple-family-10.patch`: samplerFilterMinmax
  on every Apple GPU. Metal samplers have a reduction mode only from Apple family 10, so on an
  M1 to M4 vkd3d-proton made Direct3D 12 MINIMUM/MAXIMUM samplers (depth pyramids, occlusion
  culling) into averaging ones. Before family 10 the shader now does the reduction itself
  (new `kk_nir_lower_sampler_minmax.c`). Mach9 31852efe and a30df858 plus one hunk of its sparse
  commit. 15472 native checks exact; `tests/runtime/d3d12-minmax.c` gives reductions, not
  averages, through vkd3d-proton. Review fix: the pass runs before the custom border colour
  lowering, so border texels take part in a MIN/MAX reduction with the border colour (before,
  a blend of two reductions); a clamp-to-border case added to the native test, 16336 exact.
- `0007-kk-custom-border-colours-and-border-colour-swizzle-by-default.patch`:
  VK_EXT_custom_border_color (with format-less colours, as vkd3d-proton makes them) and
  VK_EXT_border_color_swizzle reported without the experimental flag; depth comparisons take
  the border too. Mach9 c4667264. 13 of 13 native checks.
- `0008-kk-compute-shader-derivatives.patch`: VK_KHR_compute_shader_derivatives (quad and linear
  groups), one of the three things vkd3d-proton needs for Shader Model 6.6. Mach9 87d726df, plus
  FineWine's fix: in quad groups the global invocation id is rebuilt from the shuffled local id
  (before it, dFdy was 0 and implicit LODs one level too coarse). 384 of 384 native checks.
- `0009-kk-64-bit-atomics-on-buffers-shared-memory-and-r64-images.patch`: 64-bit atomics on
  buffers, shared memory and R64 images, lowered to a lock arena (Metal has almost none). With
  0008, vkd3d-proton logs "Enabling support for SM 6.6". Mach9 a8a4de11, seven hunks placed by
  hand. 9 of 9 native checks.
- `0010-kk-wireframe-polygons-through-metal-triangle-fill-mode.patch`: fillModeNonSolid through
  Metal's triangle fill mode (lines only; points are drawn as lines). Part of Mach9 e9f4bc19.
- `0011-kk-shader-image-and-limit-fixes-found-by-the-vulkan-cts.patch`: Mach9's corrections from
  the Vulkan CTS that can touch a Direct3D 12 game (fragment output types and swizzles, a 32-bit
  sampler LOD bias, alpha to coverage, 3D image views and copies, limits). Mach9 11053cf4 and
  acd5376e; three-component 32-bit texel buffers left out.
- `0012-util-the-emulated-barrier-returns-to-one-serial-thread.patch`: Mesa's emulated
  pthread barrier (macOS has none) let every thread through as the serial one. Mach9 0349fadc.
- `0013-wsi-metal-fifo-presents-paced-by-a-minimum-duration.patch`: FIFO paced by a minimum
  present duration of one refresh instead of display sync, so ProMotion panels are not held to
  a fraction of their rate. Mach9 073a4f86.
- `0014-wsi-metal-the-surface-and-its-swapchains-keep-a-reference-to-the-layer.patch`: the
  surface and its swap chains retain the CAMetalLayer (Wine releases it when a window goes).
  Mach9 4bf71394.
- `0015-wsi-metal-presents-the-compositor-holds-are-not-waited-on.patch`: a covered or minimised
  window no longer blocks vkd3d-proton's present waits; nextDrawable runs on a queue of the
  swap chain's own. Mach9 5fcb98bc.
- `0016-kk-wsi-metal-drawables-made-resident-per-blit-not-per-queue.patch`: a layer's residency
  set is used by the blit command buffer instead of being added to the queue (at most 32 per
  queue). Mach9 9a6dbc6e. 0012 to 0016 together: 0 suboptimal presents at 100% and 75% render
  size, about 120 frames a second.
- `0017-kk-render-pipelines-follow-the-color-attachments-of-the-render-pass.patch`:
  VK_EXT_dynamic_rendering_unused_attachments, which vkd3d-proton says it needs "for correct
  operation". On Apple GPUs a pipeline whose colour attachments are not the pass's writes the
  later attachments at the wrong tile offsets (each G-buffer target got the next one's colour,
  the last zeros). Render pipelines are now built per set of pass formats. FineWine's own; 84
  of 84 native checks.
- `0018-kk-a-color-attachment-a-fragment-function-blends-with-gets-a-stand-in.patch`: a pass
  with no attachment where the pipeline blends (a null RTV in a blended slot) gets a memoryless
  stand-in, as Metal refuses such a pipeline. FineWine's own; with 0017, 90 of 90 native checks
  under Metal API validation, and vkd3d-proton's unknown-RTV-format test passes.

MetalFX and DLSS (phase 8), FineWine's own, the KosmicKrisp counterparts of
`patches/moltenvk/0004` to `0006`; they carry Mesa's `Generated-by: LLM` trailer.

- `0019-kk-metalfx-as-a-command-for-dlss-on-direct3d-12-and-vulkan.patch`: the MetalFX request
  nvngx.dll records for DLSS (`vkCmdPushConstants` with a null layout and the stage mask
  0x584D5746) is taken in `kk_CmdPushConstants2KHR`: temporal upscale (MTL4FXTemporalScaler),
  frame interpolation (MTL4FXFrameInterpolator), release. The command recorder in
  `vk_cmd_queue_gen.py` skips a null layout, so replayed and secondary command buffers work.
  `driverInfo` ends in ", FineWine MetalFX", which nvngx.dll (`patches/dxmt/0015`) looks for
  before it sends a request and `scripts/build-kosmickrisp.sh` looks for before it writes
  `"metalfx": true` into the runtime's `vulkan-kosmickrisp` entry (the app then keeps
  `FINEWINE_DLSS` for prefixes on KosmicKrisp). Review fixes: effects are made for the whole
  input texture and take the render subrect per frame (dynamic resolution no longer makes them
  again every frame); the command buffer keeps every Metal object it recorded with
  (`kk_cmd_buffer::metal_objects`) until it is reset; outputs not in private storage go
  through a texture of our own; without MetalFX the colour is scaled to the output with a
  filtered blit; the marker is only reported where MTL4FXTemporalScaler runs.
- `0020-wsi-metal-kk-upscale-a-swapchain-smaller-than-its-window-with-metalfx.patch`: a swap
  chain 5% to 4x smaller than its window gets drawables of the window's size and MTL4FXSpatialScaler
  in place of the present blit; the same switch as MoltenVK's (`FINEWINE_METALFX_AUTO`,
  `finewine.metalfx.<pid>`, `FINEWINE_METALFX_SWAPCHAIN=0`). Rebased onto 0013 to 0016: the
  drawable size is set before a fetch starts, and each drawable's own size decides blit or upscale.
  Review fixes: one scaler per swap chain (new `destroy_upscale_state` hook), and the drawable
  size is set on the fetch queue just before `nextDrawable`, never under a fetch still running.
- `0021-kk-report-the-gpu-a-prefix-asks-for-except-to-vkd3d.patch`: `FINEWINE_GPU_VENDOR_ID`,
  `_DEVICE_ID` and `_NAME` written into the device's properties (so the pipeline cache header
  matches), except for instances whose engine is "vkd3d": vkd3d-proton turns on NVIDIA-only code
  paths for vendor 0x10de, and Direct3D 12 games get the adapter from DXGI and NVAPI anyway.

Device generated commands (ExecuteIndirect with per-command state), made on 0001-0005 as
`build/kk-dgc-patches/dgc-0001` to `0003` and rebased onto 0006-0021 as 0022-0024; each patch
says what the rebase changed and how it was checked.

- `0022-kk-device-generated-commands.patch`: VK_EXT_device_generated_commands, which
  vkd3d-proton builds Direct3D 12 command signatures that change root constants, root
  descriptors, vertex or index buffer views per command on; without it each command draws
  with the state bound before ("Device generated commands is not supported by
  implementation"). A libkk kernel (`kk_dgc.cl`) writes a root table and Metal indirect
  arguments per sequence, then one indirect draw or dispatch per sequence. Mach9 e1c0fdbf
  (based on Hadron's patches), MIT; three hunks placed by hand for 681b4df, and the
  extension-list line placed by hand in the rebase (0007 and 0017 had added extensions
  around it).
- `0023-kk-device-generated-commands-with-geometry-shaders.patch`: the geometry stage too, as
  vkd3d-proton turns the feature off unless every graphics stage and compute is supported;
  generated draws run through the geometry and tessellation emulation. Mach9 a86f1cbe; the
  "is a geometry stage emulated" test asks `kk_gs_info` (transform feedback, 0001, emulates
  one too).
- `0024-kk-device-generated-commands-wait-for-what-their-kernels-wrote.patch`: FineWine's own.
  Metal 4 orders nothing by itself, and nothing ordered the generation kernels before the
  draws and dispatches that read what they wrote (draws with zeroed arguments in some runs, a
  generated dispatch that never wrote). Barriers after each generation kernel, and
  VK_PIPELINE_STAGE_2_COMMAND_PREPROCESS_BIT_EXT mapped to Metal's dispatch stage. Native
  test `kkdgc` 12 of 12 cases in 10 runs of 10, also under Metal validation;
  `tests/runtime/d3d12-execute-indirect.c` passes through vkd3d-proton, ARM64 and x64 (a suite
  check; with a driver of 0001-0021 it fails 6 of 6).
- `0025-kk-shader-and-pipeline-compiles-reach-the-finewine-overlay.patch`: FineWine's own.
  KosmicKrisp's compute and graphics libraries and pipeline states, and the render-pipeline
  variants of 0017, count into runtime 0098's `finewine_shader_activity` block. Mesa's
  `vk_meta` pipelines (clears, blits, resolves) are left out through a thread-local depth
  counter around the three pipeline-creating calls in the common `src/vulkan/runtime/vk_meta.c`;
  the driver's own kernels (`kk_device_lib.c`, device generated commands) never reach the
  counted functions. A pipeline found in Mesa's cache counts nothing. Test:
  `tests/moltenvk/shader-activity.c` (with the meta exclusion off, 6 + 6 meta compiles counted).

Logging, a compiler workaround, the geometry heap and hang diagnostics, made in
`build/kk-logging`, `build/kk-atomicwa` and `build/kk-diag` and put on 0001-0025 as commits in
`build/kk-release/mesa`, which also has the build scripts and the new test `adjtest/kkadj`.
Each patch says how it was checked; all four are FineWine's own.

- `0026-kk-log-gpu-failures-and-vulkan-errors-when-asked.patch`: with `FINEWINE_KK_LOG=1`, or
  `MESA_LOG_FILE` / `MESA_LOG_FILE_AUTO` set, the instance prints Vulkan error and device-lost
  reasons (`enable_debug_logging`), failed command buffers with the whole Metal error (its
  userInfo says which fault) and command buffers slower than `FINEWINE_KK_SLOW_MS` (250 ms).
  `MESA_LOG_FILE` takes `%n` (program) and `%p` (pid) and is then opened for appending, so the
  Steam stand-in's process no longer truncates the game's file. The driver carries the text
  `FineWine log files %n %p`, which the app looks for before it uses `%n-%p`; keep it. Off,
  nothing changes.
- `0027-kk-per-lane-atomic-operands-after-subgroup-loops.patch`: `KK_WORKAROUND_21`, two
  Metal compiler problems after loops with subgroup operations (an atomic of the loop counter
  combined as if every lane had one lane's value; a ballot in a break branch run after the
  loop by every lane). A NIR pass gives such atomics their value through a shuffle of the
  lane's own value, and such breaks get `KK_WORKAROUND_9`'s condition in every shader.
  `FW_KK_ATOMIC_WA=0` or `MESA_KK_DISABLE_WORKAROUNDS=21` turns it off. Tests `kkwf`, `kkcull`;
  `docs/drivers/kosmickrisp/workarounds.rst` has the entry.
- `0028-kk-the-geometry-heap-grows-and-draws-that-do-not-fit-come-out-empty.patch`: the
  128 MB heap that index unrolling, geometry shaders and tessellation allocate from on the GPU.
  Past its end, upstream aborted the allocating thread only (a work group waiting at a barrier
  until the GPU watchdog) and kept adding failed requests to its bottom (which could wrap).
  Now allocations can fail without moving the bottom past the end, failing draws come out
  empty (restart, adjacency and generated-draw unrolling, GS and tessellation setup), the
  GPU records what the heap would have needed for the largest failed request (the bottom, at
  most the heap's size, plus that request), and the driver grows the heap for later command
  buffers (up to 2 GB; old heaps freed with the device; a size the allocation refused is not
  asked for again). Index counts above 64M are
  treated as garbage. Left: the tessellator's per-patch point allocation still aborts its
  thread (no barrier waits on it). Tests `kkadj` (new), `kkheap heap`. In the generated-draw
  benchmark (`kkdgc_dgcstress bench`) 0001-0029 is within run-to-run spread of 0001-0025; a
  first version that reserved every request with compare-and-swap cost about 10%.
- `0029-kk-hang-diagnostics-when-debug-logging-is-on.patch`: the diagnostics of `build/kk-diag`,
  off unless `FINEWINE_KK_LOG=1` (the debug-logging box) or one of `FW_KK_HANG_TS`,
  `FW_KK_HANG_MS`, `FW_KK_DGC_SNAP`, `FW_KK_DGC_CLAMP` is set; off, each hook is one inline
  check and the generated-commands kernels take their old path. On: a record of each command
  buffer's encoders and pipelines, sparse "watchdog" timestamps by default (`FW_KK_HANG_TS`
  off / watchdog / cmdbuf / encoder), a GPU-written copy of what each generated-commands call
  processed (`FW_KK_DGC_SNAP`, 128 sequences), and for a failed command buffer or one slower
  than `FW_KK_HANG_MS` (1000) a report ("FineWine hang:" and "FineWine dgc:" lines) with the
  MSL of the pipelines involved in `kk-shaders/` beside the log file. `FW_KK_DGC_CLAMP=n`
  (zero generated draws above n instances or 64M indices) changes rendering and is never on by
  default. The ad hoc counters and "FineWine diag:" lines of `build/kk-diag` are left out
  (0026 covers them). Timestamps come from at most 4 Metal counter heaps per device (Metal
  allows 32 per process, the app's timestamp query pools included, of at most 4096 entries),
  made when needed and handed out in blocks of 64 to command buffers, which give them back
  after their report; no free block or a refused heap is logged once, never per buffer (the
  first version made a heap per command buffer and, in Control Resonant, logged 5300 heap
  errors and timed nothing). A report lists every encoder of the buffer (kind, timing, draws,
  dispatches, libkk kernels, pipelines with debug names and MSL hashes) and dumps the MSL of
  every pipeline in it (once per hash, at most 64 MB per process).
  `FW_KK_SKIP_PIPELINES=<hash>[,<hash>...]` (hashes as the reports print them) leaves out the
  draws, dispatches and generated-commands calls whose bound shaders have a listed MSL hash,
  counts them and logs each hash once, with or without the diagnostics: a bisect switch for a
  hang, never on by default. Tests `kkdgc_dgcdiag`, `kkdgc_dgcreset`, `hangtest_short` (and
  2000 short command buffers, up to 250 in flight, with no heap error and every timestamp
  back); off, the same benchmark as 0028 is within run-to-run spread of 0001-0025.
- `0030-kk-a-copy-stage-barrier-also-waits-for-compute-dispatches.patch`: FineWine's own fix for
  Control Resonant's GPU timeouts. `VK_PIPELINE_STAGE_2_COPY_BIT` now maps to blit and dispatch,
  because KosmicKrisp runs `vkCmdUpdateBuffer`/`vkCmdFillBuffer` as compute dispatches; without it
  vkd3d-proton's `cs_resolve_query` could read a stale query map in the same compute encoder and
  loop forever on a cyclic list. Found with 0029's diagnostics; confirmation in the game pending.
- `0031-kk-generated-draws-run-only-the-sequences-the-count-gives.patch`: FineWine's own change
  for Control Resonant's ExecuteIndirect cost. vkd3d-proton passes a command signature's
  MaxCommandCount as `maxSequenceCount`, and KosmicKrisp recorded one Metal draw (with a root
  table bind) per sequence up to it, empty past the count: 3,437,860 draws in one frame, 9.4 s
  of GPU time. Now the processing kernel writes the count it read into a small state buffer, a
  hand-written MSL kernel (`kk_dgc_icb.c`) encodes one Metal indirect command buffer (ICB)
  command per sequence used (root table, sampler table and per-draw data as buffers, the draw,
  or reset() when empty), and the encoder runs the ICB with that range; pipeline and encoder
  state are inherited. Indexed draws always go through `libkk_dgc_unroll` first (ICB draws have
  no index buffer length), which now runs one threadgroup per sequence used on both paths.
  Dispatches use a compute ICB the same way. Every pipeline of a device with
  `deviceGeneratedCommands` is made with `supportIndirectCommandBuffers` (no measurable compile
  or draw cost). Two ICBs per kind per command buffer, pooled per device, sized to
  `maxSequenceCount` rounded up to 4096 (about 720 bytes per command; 45,056: about 31 MB),
  with fences when one is used again in the same command buffer. ICB memory is bounded by
  `FW_KK_DGC_ICB_BUDGET_MB` (768, all ICBs; over it a call goes one by one) and
  `FW_KK_DGC_ICB_POOL_MB` (256, idle ones). Draws with the bound index buffer unroll into the
  preprocess buffer, not into a new allocation per call. The per-sequence path stays for
  tessellation, geometry shaders and transform feedback, adjacency, fans and last-vertex flat
  shading without indices, multiview, compute shaders with per-draw data, more than
  `FW_KK_DGC_ICB_MAX` (131072) sequences, calls over the budget and `FW_KK_DGC_ICB=0`; `FW_KK_DGC_ICB_LOG=1` logs
  each call's path. Native test `build/kk-final/dgctest/kkdgc` (24 new cases: 4096 sequences
  with few used, count 0 and maximum, conditional rendering, bound index buffer with negative
  vertexOffset, restart strips, 8-bit indices, occlusion, several calls, dispatches) passes
  with the switch on and off and under `MTL_DEBUG_LAYER=1`. Benchmark per call, 40,000
  sequences with 300 used (CPU record + submit and wait): 1.6 + 0.6 ms -> 0.13 + 0.33 ms
  without root tables, 9.8 + 2.4 -> 0.2-0.4 + 0.9-1.1 ms with push constants and vertex
  buffers, 11.9 + 6.5 -> 0.3 + 0.5 ms indexed. Driver `build/kk-release/libvulkan_kosmickrisp-hunt-run3.dylib`
  (0001-0031). Not checked in the game.
- `0032-kk-command-allocators-above-a-size-are-released-not-pooled.patch`: FineWine's own fix
  for memory Control Resonant kept after leaving the world (21 GB at the main menu, 17 GB of
  it IOAccelerator regions of 32 and 48 KB). A Metal 4 command allocator keeps its high-water
  size for life; KosmicKrisp pooled them per command pool and never released them before the
  pool went away. Now a command buffer keeps its allocator until it is reset or freed (when
  the GPU is done with it; before, the pool's other command buffers shared it while it was
  pending), then it is reset and pooled. Allocators over 64 MB are pooled only until they are
  10 s old, then released when they come back or found idle (`FW_KK_ALLOCATOR_KEEP_MB`,
  `FW_KK_ALLOCATOR_BIG_S`; releasing every time instead cost 32% frame time on 200,000-draw
  command buffers). `vkTrimCommandPool` releases pooled allocators too. `FW_KK_ALLOCATOR_LOG=1`
  logs every allocator that comes back. Native test `build/kk-alloc/alloctest/kkalloc`: four
  pools held 271 MB after small frames before, 15 MB after. Not checked in the game.
- `0033-kk-preprocessed-generated-draws-run-inside-the-render-pass.patch`: FineWine's own change
  for Control Resonant's ExecuteIndirect cost after 0031. Measured in the game (3024x1898, M3):
  222 render passes with generated draws took 48.9 ms a frame and the 222 compute passes between
  them 34.4 ms, because each call did its compute work in the render pass's place and so ended
  and restarted it (on Apple GPUs every split stores and reloads every attachment).
  vkd3d-proton already calls `vkCmdPreprocessGeneratedCommandsEXT` for nearly every
  ExecuteIndirect (batched before the render pass, or in an earlier command buffer); it was
  empty in KosmicKrisp. Now preprocessing does the work for draws: it uploads the state command
  buffer's root table and per-draw data, takes commands from a render indirect command buffer
  (ICB) that command buffer keeps until it is reset (16,384 commands shared by calls; a bigger
  call gets its own), and records one kernel that encodes them; execution with
  `isPreprocessed` runs that ICB inside the render pass with no compute work. One kernel per
  call (`kk_dgc_icb_process_fill_draw` / `_dispatch`) replaces `libkk_dgc_process`, the heap
  reset, `libkk_dgc_unroll` and the fill kernel, also when nothing was preprocessed; root tables
  per sequence copy only the parts in use. Indexed draws read the application's index buffer
  (token or bound) where the direct draws would (lists, strips with restart, no last-vertex flat
  shading, no 8-bit indices), with each index count clamped on the GPU to what the index buffer
  holds past firstIndex; the rest keeps the unroll. Left to execution: dispatches, conditional
  rendering, what needs the unroll, multiview, calls above `FW_KK_DGC_PRE_MAX` (65,536),
  preprocessing ICBs past 3/4 of `FW_KK_DGC_ICB_BUDGET_MB`, and re-recorded submissions (the
  queue's replay never preprocesses). Preprocessing into another command buffer: the state words
  live in the preprocess buffer, the template in the preprocessing command buffer, and the ICB is
  shared, so either command buffer may be reset first. A preprocess left to execution marks its
  preprocess buffer, so an older call preprocessed into it is not run instead. Root tables copy
  push constants up to what `vkCmdPushConstants` set too.
  Switches `FW_KK_DGC_FUSED=0`, `FW_KK_DGC_PRE=0`; `FW_KK_DGC_ICB_LOG=1` logs preprocessing and
  preprocessed executes. With hang diagnostics on, the new paths stay on (timestamps measure
  them) and only calls on the old path get "FineWine dgc:" copies; `FW_KK_DGC_DIAG=1` sends all
  there. `kkdgc` (29 new cases: batched and hoisted, re-submitted, conditional rendering after
  preprocessing, three calls sharing an ICB, a refused preprocess of a reused buffer, the state
  command buffer reset first, a replay while the state command buffer records, push constants
  past the commands layout's range) passes in every switch setting and under
  `MTL_DEBUG_LAYER=1`. Benchmark per call with two noise-filled 3024x1898 targets: 0.42 ms ->
  0.05 ms (100 small calls, batched), 0.41-0.51 -> 0.07-0.11 ms (with a few 13,000-sequence
  calls). Driver `build/kk-release/libvulkan_kosmickrisp-perf2.dylib` (0001-0033). Not checked
  in the game.
- `0034-kk-generated-commands-are-sized-by-what-their-calls-used.patch`: FineWine's own fix for
  Control Resonant losing the device when DLSS was switched to Ultra Performance. 0031 made every
  indirect command buffer (ICB) for maxSequenceCount (Control: 106,319 and 114,917, with 0-4,833
  used; about 720 bytes a command, 77 MB each), so a few command buffers in flight filled the
  768 MB budget, and the calls that did not fit ran one by one: 16 calls of 106,319 Metal draws,
  1.7 million draws and 5.2 s of GPU time in one command buffer, then an out-of-memory command
  buffer error and VK_ERROR_DEVICE_LOST. The same sizes kept 0033's preprocessing from being
  used (above `FW_KK_DGC_PRE_MAX`, or over the preprocessing budget). Now each call key
  (indirect commands layout + the power of two of maxSequenceCount; a new key starts from what
  its layout used) has a word in a small shared buffer that the processing kernel raises to the
  count it read; later calls of the key get an ICB of the next
  power of two of twice the most used (at least `FW_KK_DGC_CAP_MIN`, 4096; at most
  maxSequenceCount and `FW_KK_DGC_ICB_MAX`), preprocessing reserves that many commands, and the
  GPU runs at most that many sequences. A call above its limit draws its first sequences once,
  is counted in an overflow record (read at completion and at recording; the first one is
  logged) and the next recording is large enough. Calls without a count buffer are sized for
  maxSequenceCount. The one-by-one path draws one and a half times the most used (1024 to
  `FW_KK_DGC_SEQ_MAX`, 16,384) and at most `FW_KK_DGC_SEQ_BUDGET` (65,536, about 0.2 s of GPU
  time) per command buffer; a geometry shader, tessellation or transform feedback sequence
  restarts the render pass and counts as 128 draws (sized in steps of 16). `FW_KK_DGC_DEMAND=0`
  sizes by maxSequenceCount again. `kkdgc` has eight new cases (16 calls per command buffer,
  maxSequenceCount 120,000, count 50 -> 5000; a jump to 20,000: one frame draws 4096 per call,
  the next all; a new maxSequenceCount every frame; geometry-shader calls); all 78 checks pass in
  every switch setting and under `MTL_DEBUG_LAYER=1`, the slowest plain frame 50 ms. ICB memory in that
  case 173 MB -> 5-23 MB; 300 used per call, batched: 5.7-7.9 -> 2.3-2.8 ms per frame. Driver
  `build/kk-release/libvulkan_kosmickrisp-demand.dylib` (0001-0034). Not checked in the game.

- `0035-kk-timestamp-query-pools-above-4096-span-several-counter-heaps.patch`: FineWine's own fix.
  Metal gives a timestamp counter heap at most 4096 entries, and a timestamp query pool was one
  heap, so Unreal Engine 5's 8192-entry D3D12 timestamp heap failed (vkd3d-proton: E_OUTOFMEMORY;
  Metal Gear Solid Delta: "Out of video memory trying to allocate a rendering resource"). A pool
  now spans ceil(count / 4096) heaps. Checked with `tests/runtime/d3d12-timestamps.c`. Seen and
  not changed: only the first four timestamp writes of a command list with no other GPU work land.

- `0036-kk-a-pipeline-archive-on-disk-per-prefix.patch`: FineWine's own. With
  `FW_KK_PIPELINE_ARCHIVE_DIR` (set by the app to a folder in the prefix) the Metal 4 compilers
  record built pipelines' GPU binaries into chunk files there, and every pipeline build looks
  them up as lookup archives. Writes happen only while no pipeline is built (Metal crashes when
  a serializer writes during builds: Metal Gear Solid Delta, reproduced with Metal alone): after
  5 s without builds and at most once a minute (`FW_KK_PIPELINE_ARCHIVE_IDLE_S`, `_FLUSH_S`), at
  compiler release and at exit (waiting up to 3 s); builds, MetalFX scalers included, wait for a
  running write. Oldest chunks
  are dropped beyond 128 files / 2 GB (`FW_KK_PIPELINE_ARCHIVE_MAX_FILES`, `_MAX_MB`), unloadable
  ones (another macOS or GPU) are deleted. `FW_KK_MAX_CONCURRENT_COMPILATION=1` sets
  `shouldMaximizeConcurrentCompilation` (no change on an 8-core M3).

- `0037-kk-shaders-keep-their-msl-compressed-once-their-pipelines-are-made.patch`: FineWine's
  own. Shaders kept their MSL for life in nir_to_msl's doubling string buffer, plus a copy per
  stage in the linked vertex shader: gigabytes in Metal Gear Solid Delta's shader setup (15 GB
  footprint, mostly swapped out). Once a shader's pipelines are made the MSL is zlib-compressed
  and the text freed; serialization, linking copies and hang dumps unpack a temporary copy.
  `FW_KK_PACK_MSL=0` keeps the text (cut to size). Built and tested; MSL compresses to about 13%; the saving in a game is not measured yet.
- `0038-kk-pipeline-recipes-for-shader-preparation.patch`: FineWine's own. With
  `FW_KK_RECIPES_DIR` set (the app sets it when "Prepare shaders in the background" or
  "Share shader lists with your other Macs" is on, both off by default), the Metal bridge writes
  down every library (MSL + compile options, zlib) and pipeline it asks Metal for, plus which are
  already in Metal's cache on this macOS build and GPU, so FineWine can build the same while the
  Mac is idle. Each pipeline also records Metal's cache folder, the main bundle's resource folder
  and Metal's modules cache path: Metal passes the last two to its compiler as
  `-working-directory` and `-fmodules-cache-path`, and the length of that option text is part of
  every library's cache key, so a replay must show the same lengths or the game finds nothing
  (measured: with them matched, a test program sent no library builds after preparation; before,
  all 67). Pipelines match as recorded: after preparation the program sent 3 small requests
  (cold: 67 library builds, 123 function builds, ~224 others). What is left on a fresh cache is
  the same for every program (Apple's OpenGL renderer warming its own shaders at process start),
  warm after any first run.
- `0039-wsi-metal-kk-hdr10-swapchains-get-edr-and-hdr-metadata-with-the-right-scale.patch`:
  an HDR10 swapchain in A2B10G10R10 (Direct3D 12's HDR10 through vkd3d-proton) got the PQ
  colour space with EDR off, as EDR was set only for float formats, which squeezes the picture
  into SDR. PQ and HLG now get EDR in any format; HDR swapchains get CAEDRMetadata from the
  start with the right scale (80 for scRGB, not 1), and MetalFX takes float input in its HDR
  mode. Write-up: [`docs/project-information/46-hdr.md`](../docs/project-information/46-hdr.md).
- `0040-kk-pipelines-reach-the-finewine-overlay-with-cache-hits.patch`: FineWine's own. Each
  vkCreateGraphicsPipelines / vkCreateComputePipelines counts its pipelines into runtime 0117's
  pipeline counters, as "from cache" when no shader set was compiled on its thread meanwhile
  (`kk_fw_pipelines.c`); vk_meta's pipelines are left out. Carries the 72-byte header.
- `0041-kk-msl-values-are-declared-where-they-are-defined.patch`: FineWine's own. nir_to_msl
  declares an SSA value at its definition (`float t5 = ...;`) instead of at the top of the
  function, when every use is inside the loop, if or function its block is in. Metal's SROA
  and inliner were most of the compile time with 55,000 top-level locals: DEATH STRANDING 2's
  biggest shader compiles in 12 s instead of 22 s.
- `0042-kk-packed-msl-uses-zlib-s-fastest-level.patch`: FineWine's own. Patch 0037's packed MSL
  is deflated at zlib level 1 instead of 9; level 9 took about a quarter of the pipeline
  thread's time in DEATH STRANDING 2's shader setup for about a tenth more saving. Same zlib
  stream, so `util_compress_inflate` still reads it (this Mesa build has zstd disabled).
- `0043-kk-a-cap-on-forced-loop-unrolling.patch`: FineWine's own. Loops marked "unroll" (HLSL
  `[unroll]` via dxil-spirv) whose unrolled cost (instruction cost × trip count) is above
  `FW_KK_UNROLL_LIMIT` (default 4096, 0 = no cap) lose the mark before each unroll pass and
  are left to Metal's compiler; one DS2 shader had become 5 MB of MSL.
- `0044-kk-compiled-shaders-are-kept-in-mesa-s-disk-cache.patch`: FineWine's own. Mesa's disk
  cache ("kosmickrisp") plus the device's in-memory pipeline cache (vkd3d-proton passes no
  VkPipelineCache), so a game's next start skips the NIR and MSL work. Keyed by the driver
  build, driconf/workaround settings, `FW_KK_UNROLL_LIMIT`, `FW_KK_PACK_MSL` (since 0046/0047 also
  `FW_KK_CUSTOM_BORDER_LIMIT`, `FW_KK_NULL_TEXTURES`) and the GPU; a new driver build starts cold.
  `FW_KK_DISK_CACHE=0` turns it off.
- `0045-kk-compile-statistics-in-the-driver-log.patch`: FineWine's own, for measuring. With
  `FW_KK_COMPILE_STATS=1` the driver log gets one line per 10 s of compiling: count, summed
  time, mean and longest per stage (shader sets, NIR+MSL, packing, Metal library, Metal
  pipeline), and MSL size. Off by default.
- `0046-kk-custom-border-emulation-has-a-size-budget.patch`: FineWine's own. The custom border
  colour emulation doubles every sample (triples depth compares); shaders with more than
  `FW_KK_CUSTOM_BORDER_LIMIT` samples (default 64, counting loops that will be unrolled;
  0 = no limit) skip it and get the Metal border colour nearest to the custom one (a
  custom-border sampler's own Metal sampler now has it; the emulation's clamp-to-1 sampler is a
  third plane). The Division's DX12 shadow shader (5,600 samples, 33 MB of MSL) took Metal
  210 s to compile with the emulation, 85 s without. The default is 64 because a graphics
  settings change in The Division builds ~385 MB of MSL, two thirds of it in shaders above 64
  samples, where the emulation doubles Metal's compile time (one such shader: 3.5 s → 1.7 s).
  The resulting freeze outlasted the game's "keep these settings?" countdown. Part of the disk
  cache key. Test:
  `tests/kosmickrisp/custom-border.c`.
- `0047-kk-null-descriptors-read-stand-in-textures-instead-of-branching.patch`: FineWine's own.
  With null descriptors (vkd3d-proton requires them) every texture instruction had its own
  branch around it. Now a handle used only by texture instructions points, when its descriptor
  is null, at a 1x1 stand-in texture of the same type (2D, 2D array, 3D, cube, cube array ×
  float, signed, unsigned, depth; resource IDs in the sampler table's last 32 slots, intrinsic
  `load_null_texture_addr_kk`) and the results are zeroed with a select. Image loads, stores,
  atomics, multisampled and buffer textures keep the branch. The Division's DX12 shadow shader:
  85 s → 61 s of Metal compiling. `maxSamplerAllocationCount` 4096 → 4064.
  `FW_KK_NULL_TEXTURES=0` restores the branches; part of the disk cache key. Test:
  `tests/kosmickrisp/null-textures.c`.
- `0048-kk-render-pipelines-metal-cannot-build-for-icbs-are-built-without.patch`: FineWine's own.
  0031 builds every render pipeline with indirect command buffer support, and with it Metal's
  compiler fails some fragment functions ("second-level indirections not handled in EI uniform
  ABI"); PRAGMATA's twelve such shaders made vkd3d-proton return E_OUTOFMEMORY to the game.
  Reproduced with `MTL4Compiler` alone. A render pipeline that fails with ICB support is built
  again without; its generated draws then take the direct path, and a warning is logged once
  per shader. Write-up: [`docs/project-information/50-re-engine.md`](../docs/project-information/50-re-engine.md).

## `vkd3d-proton/` — Direct3D 12 on KosmicKrisp

Applied by `scripts/build-vkd3d-proton.sh` to vkd3d-proton at the commit in
`finewine-sources.lock` (`VKD3D_PROTON_*`), built as ARM64X with its own `build-arm64x.txt`.
It is the prefix setting "Direct3D 12 backend" beside Wine's vkd3d, for prefixes on
KosmicKrisp: `d3d12.dll` and `d3d12core.dll` in the runtime's `lib/vkd3d-proton`, used when
that folder comes first on `WINEDLLPATH`. Wine's DXGI presents its swap chains (runtime patch
0096). Patches 0001 to 0008 are the eight commits of Mach9's vkd3d-proton
(github.com/athei/vkd3d-proton, branch `macos-patched`, by Alexander Theißen; LGPL 2.1 or
later, as vkd3d-proton), applied with no change to the code; 0009 to 0014 are FineWine's.

| Patch | What it does | Origin |
|---|---|---|
| `0001` | null descriptors written with a type each mutable set can hold | Mach9 |
| `0002` | typed views of raw buffer views stop at `maxTexelBufferElements` | Mach9 |
| `0003` | the back buffer index restarts from 0 on every ResizeBuffers | Mach9 |
| `0004` | presents to a minimized window are paced, not occluded | Mach9 |
| `0005` | the frame latency wait in Present has a deadline | Mach9 |
| `0006` | the frame latency handle is released when the GPU finishes a present | Mach9 |
| `0007` | the driver id of the API below only from a layer on Vulkan | Mach9 |
| `0008` | objects exported only when the Win32 external extensions exist | Mach9 |
| `0009` | the Vulkan properties of the API below only from a layer on Vulkan | FineWine |
| `0010` | preprocess buffers on KosmicKrisp from a pool of 32 MB blocks | FineWine |
| `0011` | KosmicKrisp reports feature level 12_0 without tiled resources | FineWine |
| `0012` | the instance enables swapchain colorspace (HDR) | FineWine |
| `0013` | RE Engine keeps transient buffer aliasing off without tiled resources | FineWine |
| `0014` | without tiled resources every reserved resource is a committed one | FineWine |

- `0001-vkd3d-null-descriptors-are-written-with-a-type-each-mutable-set-can-hold.patch`: a
  null descriptor was written with the type asked for into every bindless set, also into sets
  whose mutable type list does not contain it. KosmicKrisp sizes mutable descriptors by that
  list, so the write overran its slot and overwrote the neighbour.
- `0002-vkd3d-typed-descriptors-of-raw-buffer-views-stop-at-maxtexelbufferelements.patch`: the
  typed view written beside a raw or structured buffer view was created at full size even
  above the driver's limit; Metal refuses such a texture buffer with an assertion that ends
  the process (Jurassic World Evolution 2, a structured view over a 2 GB buffer). It is now
  clamped to the limit.
- `0003-vkd3d-the-back-buffer-index-restarts-from-0-on-every-changeproperties.patch`:
  `GetCurrentBackBufferIndex` returns 0 after every successful `ResizeBuffers`, as on Windows,
  also when nothing changed.
- `0004-vkd3d-presents-to-a-minimized-window-are-paced-not-reported-as-occluded.patch`:
  `Present` to a minimized window returned `DXGI_STATUS_OCCLUDED` and queued nothing, so a
  game waiting on its frame latency handle waited for ever and others drew as fast as they
  could. Presents are now always queued, and paced by the refresh rate when there is no swap
  chain to show them.
- `0005-vkd3d-the-internal-frame-latency-wait-in-present-has-a-deadline.patch`: `Present`
  could block for ever when the program signals a fence only after more presents. Each
  `Present` now waits one second at most and carries the counts it could not take over to the
  next.
- `0006-vkd3d-the-frame-latency-handle-is-released-when-the-gpu-has-finished-a-present.patch`:
  the waitable object was released once a frame was on screen, which on KosmicKrisp comes late
  enough that a game at frame latency 1 got one frame every four refreshes (about 30 a
  second). A second thread now releases it when the GPU has finished the present, as Windows
  does at the flip. The figures are Mach9's; FineWine has not measured them.
- `0007-vkd3d-the-driver-id-of-the-api-below-is-taken-only-from-a-layer-on-vulkan.patch`: the
  driver ID of "the Vulkan driver below" was read also when the driver is layered on Metal and
  left it alone; under Wine it then came back as left-over memory, and the device was treated
  as an AMD driver. It is taken only when the layer below is Vulkan.
- `0008-vkd3d-objects-are-exported-only-when-the-win32-external-extensions-are-there.patch`: a
  shared committed resource or fence called an export function that is a null pointer without
  the Win32 external memory and semaphore extensions, which Wine's Mac driver does not offer
  (an Unreal Engine 5 game with an embedded browser crashed in `CreateCommittedResource`). The
  resource is now created as an ordinary one; only sharing it fails.
- `0009-vkd3d-the-vulkan-properties-of-the-api-below-are-asked-for-only-from-a-layer-on-vulkan.patch`:
  FineWine's. The query of patch 0007 crashed inside winevulkan before any of vkd3d-proton's
  checks ran (the bug runtime patch 0097 fixes). The first query now chains only the list; a
  second one asks for the Vulkan properties when the layer below is Vulkan. Kept so that
  vkd3d-proton does not depend on the runtime's fix.
- `0010-vkd3d-preprocess-buffers-on-kosmickrisp-come-from-a-pool-of-32-mb-blocks.patch`:
  FineWine's. An ExecuteIndirect's preprocess buffer is several MB on KosmicKrisp (it grows with
  maxSequenceCount), above the 1 MB blocks of vkd3d-proton's scratch pool, so nearly every call
  allocated memory of its own: a Metal heap made, made resident and freed per call (Control
  Resonant: 63,216 "larger than limit" lines in 3.5 minutes, about 1.7 GB a second). On
  KosmicKrisp the pool now has 32 MB blocks, at most 32 kept. `FW_VKD3D_KK_PREPROCESS_POOL=0`
  turns it off.
- `0011-vkd3d-kosmickrisp-reports-feature-level-12-0-without-tiled-resources.patch`:
  FineWine's. vkd3d-proton gives 12_0 only with tiled resources tier 2 (sparse), which
  KosmicKrisp lacks, so the level stopped at 11_1 and Unreal Engine 5 games that ship only SM6
  shaders refused to start ("DirectX 12 is not supported on your system", Metal Gear Solid
  Delta). On KosmicKrisp the level is now 12_0 when the rest of 12_0 is there; tiled resources
  stay at tier 0. `FW_VKD3D_KK_FEATURE_LEVEL_12_0=0` turns it off.
- `0012-vkd3d-the-instance-enables-swapchain-colorspace-so-hdr-swapchains-are-possible.patch`:
  the instance never enabled VK_EXT_swapchain_colorspace, so KosmicKrisp listed only sRGB and
  every HDR10/scRGB CheckColorSpaceSupport answered no. It is now an optional instance
  extension. Write-up: [`docs/project-information/46-hdr.md`](../docs/project-information/46-hdr.md).
- `0013-vkd3d-re-engine-keeps-transient-buffer-aliasing-off-without-tiled-resources.patch`:
  FineWine's. With 0011's feature level 12_0 but no tiled resources, RE Engine turned on its
  transient-buffer aliasing without registering the buffers, and PRAGMATA crashed 20 s in. For
  an RE Engine program (vkd3d-proton's application database, or `re_chunk_000.pak` beside it)
  on a device below tiled tier 2, the one conditional jump that sets the capability bit is
  found by its shape and made unconditional, once per process; the original byte goes back at
  the first Present, as the game checks its code. `FW_VKD3D_RE_ENGINE_ALIASING_FIX=0` turns it
  off. Write-up: [`docs/project-information/50-re-engine.md`](../docs/project-information/50-re-engine.md).
- `0014-vkd3d-without-tiled-resources-every-reserved-resource-is-a-committed-one.patch`:
  FineWine's. Reserved buffers and 3D textures always became sparse Vulkan resources, which
  KosmicKrisp cannot make (Monster Hunter Wilds creates them). With TiledResourcesTier 0 every
  reserved resource is now a committed, fully resident one (warned once); `CopyTileMappings` is
  ignored on them as `UpdateTileMappings` already was, and the non-sparse tiling description
  handles 3D textures. Checked with a test program; no game with reserved resources was tried.

## `spike-32bit/` — not applied

The record of the 2026-11-20 experiment that first ran a 32-bit x86 program on FineWine's ARM64
runtime: two diffs (Wine and FEX) and two test programs. Superseded by `runtime/0043` and
`fex/0011`; no build script applies it. See [spike-32bit/README.md](spike-32bit/README.md).
