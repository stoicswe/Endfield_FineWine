# 54 — FineWine's runtime on Wine 12.0-rc1

**Rebased and built (first in the `wine-12-rebase` worktree, then brought into the main checkout), uncommitted (2026-12-07). Test results:
see the end.** FineWine's own Wine moved from wine-11.21 to **wine-12.0-rc1**
(`42c95e676ec8d00245af5839d39ba330dc6576d0`, `finewine-sources.lock`). Every patch in
`patches/runtime` kept its number. Wine Mono stays 11.3.0: Wine 12.0-rc1's appwiz.cpl still
asks for it.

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

### Found by the runtime tests: Wine 12 memory changes

All patches applied and built, but the first test run had no x64 or 32-bit program working.
Two of Wine 12's memory changes hit FineWine patches that had applied cleanly:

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

### The Mac driver interface

Upstream Wine 12.0-rc1 is already at GDI driver version 111. Patch 0061 (driver-consulted
ProcessKey) takes it to 112 and patch 0107 (native menu bar) to 113. The patch texts and
doc 42 were updated. DXMT still finds winemac's `macdrv_functions` export from patch 0019.
The runtime tests check it (D3D11 presents through DXMT).

## Also in this change

The native Mac UI work (runtime patches 0130–0139) was built on this rebase: see
[55](55-native-mac-ui-by-default.md). The build script now also replaces Wine's wine-glass
icon with FineWine's.

## Risks

- 12.0-rc1 is a release candidate. Moving to 12.0 final should be offsets only.
- Merged-by-hand patches touch winemac's window and event code most. Full-screen Spaces, menus
  and raw mouse need trying with games.
- Upstream's own macOS ARM64 path is kept but compiled out. If Apple's entitlement ever becomes
  available, it would be the thing to evaluate against patch 0002.
