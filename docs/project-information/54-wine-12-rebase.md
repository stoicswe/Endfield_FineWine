# 54 — FineWine's runtime on Wine 12.0-rc1

**Rebased and built (first in the `wine-12-rebase` worktree, then brought into the main checkout), uncommitted (2026-12-07). Test results:
see the end.** FineWine's own Wine moved from wine-11.21 to **wine-12.0-rc1**
(`42c95e676ec8d00245af5839d39ba330dc6576d0`, `finewine-sources.lock`). Every patch in
`patches/runtime` kept its number. Wine Mono stays 11.3.0: Wine 12.0-rc1's appwiz.cpl still
asks for it.

> [!NOTE]
> **Status (2026-12-10):** committed in `a703721` ("wine upgrade", 2026-12-07), with the 0029,
> 0043 and `suite32.c` fixes and the test results added in `74a7e15` the same day;
> `WINE_TAG=wine-12.0-rc1` is the pin in `finewine-sources.lock`. FEX-2612 ([doc 53](53-fex-2612-update.md))
> is now the pinned FEX beside it, but the repo records no full test run of Wine 12 with
> FEX-2612 (see the end of this doc). Runtime patches have since grown to 0146 (0140-0146,
> keyboard/input-method and shut-down fixes, 2026-12-08 to 2026-12-10); 0104 and 0125 stay
> absent from `patches/runtime`.

Contents: [How the patches came across](#how-the-patches-came-across) ·
[Also in this change](#also-in-this-change) · [Test results](#test-results-2026-12-07) · [Risks](#risks)

## How the patches came across

There were 140 patches: runtime 0001–0129 (0129 is the Lucida Console mapping from the main
checkout) plus the ARM series the build script applies first. They were applied one by one onto
12.0-rc1 as one commit each.

| Result | Count |
|---|---|
| Applied exactly | 38 |
| Applied with offsets | 64 |
| Merged automatically (3-way) | 9 |
| Merged by hand | 24 |
| Merged with a union of both sides (0110, 0113) | 2 |
| Reworked | 3 |
| Dropped, now upstream | 3 |

### Dropped (upstream has them)

| Patch | Upstream |
|---|---|
| ARM series `0011-ntdll-Implement-NtDelayExecution-relative-wait-using.patch` | in Wine 12. `SKIP_ARM_PATCHES` skips it; the file stays for `build-wine-arm.sh` on 11.21 |
| runtime 0104 (msi: x64 custom actions in an x64/ARM64EC custom action server on ARM64) | a1e2ee08 |
| runtime 0125 (win32u: fill the palette of 8-bit bitmaps from an 8-bit display DC) | 80bac988 |

### Reworked

| Patch | What changed |
|---|---|
| 0002 (macOS ARM64 without x18 or low memory) | Wine 12 has its own macOS ARM64 support. It uses a custom x18 ABI on macOS 26.4 and later, 4K executable pages, an 8 GB PAGEZERO and an entitlement-signed `wine.app`, which needs Apple's entitlement that FineWine cannot get. FineWine keeps its own path. Upstream's code is kept behind `WINE_MACOS_ARM64_ENTITLED`, which is never defined, so it stays out of the build without large deletions. |
| 0047 (display modes emulated in a Space) | The opengl.c and gdi.c parts are upstream (d9590c21). What is left is win32u/winemac. `no_dpi` was removed in Wine 12, so it uses `get_virtual_screen_rect( 0, MDT_RAW_DPI )`. |
| 0070 (raw mouse movement for games) | Upstream changed `macdrv_send_mouse_input`. The GCMouse path now goes through the new signature. |

### Compile fixes for Wine 12 API changes

- **0018** (rounded corners): `WINDOW_MAXIMIZE_REQUESTED` is gone upstream (6a8402a6), so a
  maximize request calls `macdrv_window_maximize_requested()`.
- **0108** (Dock progress, balloons): Wine 12 names the mask `NIIF_ICON_MASK` (a881fa0c).
- **0137** (new, Mac system font): Wine 12's `Peb->ImageBaseAddress` is an `HMODULE`, so it
  needs a cast. CoreText does not list the system font (`SFNS.ttf`), so win32u adds it by path.

### Found by the runtime tests

All patches applied and built, but the first test run had no x64 or 32-bit program working.
Wine 12 changes hit FineWine patches that had applied cleanly:

- **x64 (ARM64EC) programs crashed at start** in `update_arm64ec_ranges` → `set_vprot`, a
  memset at a tiny address. Wine 12 allocates a view's page protection table only when the view
  is committed. FineWine reserves the 4 GB ARM64EC code map and commits it piece by piece
  (patch 0035, switch in 0037), so the table was never there. Fix in **0037**: the lazy map
  allocates its table when it is reserved (one byte per page, about 256 KB).
- **32-bit programs failed** with `Assertion failed: (!status), function virtual_alloc_first_teb`.
  Wine 12 replaced the free-space search with growing low and high ranges
  (`alloc_reserved_area`). FineWine's 32-bit window at 1 TB (patch 0043) lies outside both,
  so a request confined to the window was refused before the window was searched. Fix in
  **0043**: such a request is served from the window directly, as on 11.21. A prefix made while
  32-bit was broken has an empty `syswow64`, because wineboot's 32-bit half could not run.
  Make it again (or run `wineboot -u`) after the fix.
- **New 32-bit threads never ran**, and a program that waited for one hung at exit. Wine 12
  starts a thread in 64-bit mode when its entry point has bits above 4 GB (a9dd4878, so a
  64-bit debugger can call `DbgUiRemoteBreakin`). In FineWine's window every 32-bit address
  has the window's upper bits, so each new 32-bit thread ran its start address as 64-bit code.
  It recursed on exceptions until its stack ran out and died holding a lock of the 64-bit
  ntdll. Fix in **0043**: an entry point with the 32-bit TEB's upper bits counts as 32-bit.
  The main thread was not affected, so single-threaded 32-bit programs had run.
- **DirectWrite found no CJK fallback font without a locale.** Wine 12 lists four Noto fonts
  per neutral CJK entry, and patch 0029's Mac font names came after them in a list of four
  names. Fix in **0029**: room for eight.
- Not a runtime change: Wine 12 moves executables built with a dynamic base, as Windows does
  (8eb8dd99). `tests/runtime/suite32.c` expected 0x400000 and now checks the image's own flag.

### The Mac driver interface

Upstream Wine 12.0-rc1 is already at GDI driver version 111. Patch 0061 (driver-consulted
ProcessKey) takes it to 112 and patch 0107 (native menu bar) to 113. The patch texts and
doc 42 were updated. DXMT still finds winemac's `macdrv_functions` export from patch 0019.
The runtime tests check it (D3D11 presents through DXMT).

## Also in this change

The native Mac UI work (runtime patches 0130–0139) was built on this rebase: see
[55](55-native-mac-ui-by-default.md). The build script now also replaces Wine's wine-glass
icon with FineWine's.

## Test results (2026-12-07)

`scripts/test-finewine-runtime.sh` on the 12.0-rc1 runtime, after the fixes above, with FEX,
DXMT and DXVK installed into it: **141 checks pass**. Among them are ARM64, x64 and 32-bit
programs, the 78-check 32-bit suite (with and without MSync), silent code rewriting and
FlushProcessWriteBuffers on x64 and 32-bit, CJK text, and the reported GPU ids. Direct3D 9,
11 and 12, Vulkan and OpenGL draw and present. DXMT presents through winemac's
`macdrv_functions`. The Lucida Console check (0129) was run on its own and passes.

The 10 shader-overlay checks fail on this Mac, with the overlay switched off. The overlay
follows the Darwin notification state `finewine.shaderoverlay`, which the running FineWine app
had set to 1 (off). With the state unset for one run, the overlay showed over the window and
went again (MoltenVK, 41 compiles), and the state was put back to 1. They are not a Wine 12
fault. Run the suite with the app's overlay setting on, or with the state unset.

The FEX in this build is the old pin (ea43314f). Nothing in the runtime patches names a FEX
commit. Runtime patch 0043 needs FEX's 32-bit window patch (fex 0011), which FEX-2612 keeps.
Wine 12 has not yet been run with FEX-2612.

## Risks

- 12.0-rc1 is a release candidate. Moving to 12.0 final should be offsets only.
- Merged-by-hand patches touch winemac's window and event code most. Full-screen Spaces, menus
  and raw mouse need trying with games.
- Upstream's own macOS ARM64 path is kept but compiled out. If Apple's entitlement ever becomes
  available, it would be the thing to evaluate against patch 0002.
