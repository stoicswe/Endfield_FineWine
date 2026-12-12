# 51 — KosmicKrisp moved to Mesa main of 2026-12-07

**Built and installed in `build/finewine-runtime` (2026-12-07); runtime tests: see "Tests". Not
yet in `/Applications/FineWine.app` (its runtime copy is refreshed by the app build). Untried with
games.**

> [!NOTE]
> **Status (2026-12-10):** the move to `71b1ea6` was committed in `c95ff15` (2026-12-07). Later
> the same day the dependency bump `3bc19e6` moved `MESA_COMMIT` on again, to `8212596`; this doc
> does not cover that step. `patches/kosmickrisp` still holds 48 patches (0001-0048; 0048 came
> from [doc 50](50-re-engine.md)). The x64 test failures explained below came from the
> concurrent FEX-2612 swap ([doc 53](53-fex-2612-update.md)).

Contents: [Build dependencies](#build-dependencies) · [Patches](#patches) ·
[VK_KHR_portability_subset removal](#vk_khr_portability_subset-removal) · [Tests](#tests) ·
[Where things are](#where-things-are)

| | Before | After |
|---|---|---|
| `MESA_COMMIT` | `681b4df9a55dd94315f87011ea9a6ec27d3a96bb` (2026-11-29) | `71b1ea636178819bbe21d5915e9cdd21c06452e7` (main head, 2026-12-07) |
| `MESA_VERSION` | 27.0.0-devel | 27.0.0-devel (unchanged) |
| Mesa commits in between | | 674, of which 4 touch `src/kosmickrisp` |
| Driver as loaded | Vulkan 1.4.368 (git-681b4df9a5) | Vulkan 1.4.370 (git-71b1ea6361), "FineWine MetalFX on Apple M3, device created" |

## Build dependencies

No lock line besides `MESA_COMMIT` changed. Mesa's `meson.build` only gained Windows/clang-cl
fixes and a `PACKAGE_VERSION_NUMERIC` define; no new or raised minimum for LLVM,
SPIRV-Tools, SPIRV-LLVM-Translator, SPIRV-Headers or the Python packages (Mako, PyYAML,
packaging, MarkupSafe), and no meson option the script uses was renamed. `build-kosmickrisp.sh
all` therefore reused `build/kosmickrisp-deps` as it was (stamp matched): llvmspirvlib 23.1.0.0,
spirv-tools 2026.4.1.

## Patches

All 48 patches in `patches/kosmickrisp` apply unchanged to the new commit with `git apply`
(23 of them with line offsets only, no fuzz, no rejects). As a check, the stack was also
replayed with a 3-way rebase (`build/mesa-kk-rebase`, branches `old-stack` and `rebase`): the
tree it gives is identical to applying the files, so **no patch was dropped or reworked and the
patch files are not modified.** Nothing upstream covers any of them.

The upstream KosmicKrisp commits in the range and how they meet the patches:

- `8a48e5fa` *kk: Fix assert when ending the command buffer* — `end_recording()` now puts the
  end-of-buffer barrier on an open render encoder instead of asserting when it tries to open a
  compute encoder. Patches 0029 (hang diagnostics) and 0032 (command allocator release) touch
  the same function; they merge cleanly and the new branch only runs where the old code asserted
  (a render encoder still open at the end, e.g. secondaries inside a render pass), which patch
  0033's in-render-pass generated draws can also reach. Good for FineWine.
- `f8069bb2` *kk: convert the topology before testing for Bresenham lines* — fixes
  `u_reduced_prim()` being given a `VkPrimitiveTopology` instead of a Mesa primitive. No patch
  touches it.
- `23b21b74` *nir: Remove nir_split_var_copies()* — removed from `kk_clc.c` and `nir_to_msl.c`.
  No FineWine patch calls it (checked), so nothing breaks.
- `a3828c34` *vulkan,zink,kosmickrisp: drop support for VK_KHR_portability_subset* — below.

## VK_KHR_portability_subset removal

**Finding: no effect on FineWine.** KosmicKrisp never advertised `VK_KHR_portability_subset`.
In KK the commit only deletes the extension from `src/kosmickrisp/util/vk_extensions.py`'s
Android-version allow-list table; `kk_physical_device.c` had no entry for it at 681b4df either
(the rest of the commit is zink and Mesa's common extension table). Checked directly: the
device extension list of the old driver and of the new one (`vkEnumerateDeviceExtensionProperties`
through `vk_icdGetInstanceProcAddr`, no device created) are identical, 167 extensions with the
same spec versions, and neither contains `VK_KHR_portability_subset` or
`VK_KHR_portability_enumeration`.

What in FineWine could have depended on it:

| Component | Uses portability? | Result |
|---|---|---|
| Wine's winevulkan / win32u / winemac (runtime patch 0095) | No. KK is `dlopen`ed by full path and driven through `vk_icdNegotiateLoaderICDInterfaceVersion` / `vk_icdGetInstanceProcAddr`; no Khronos loader, so `VK_KHR_portability_enumeration` and `VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR` are never involved. winevulkan's `make_vulkan` has no special case for either. | Unaffected |
| ICD JSON / `is_portability_driver` | None exists for KK (no loader). | Unaffected |
| vkd3d-proton (source and `patches/vkd3d-proton`) | No reference. | Unaffected |
| Wine's own vkd3d (MoltenVK path) | Lists `VK_KHR_portability_subset` as an *optional* extension, taken only to silence validation on MoltenVK; no feature is read from it. On KK it was already absent. | Unaffected |
| DXVK | No reference. | Unaffected |
| MoltenVK | Still advertises it; its ray-query patch fills `VkPhysicalDevicePortabilitySubsetPropertiesKHR`. Not part of this change. | Unaffected |
| `finewine-app` Vulkan probing | No reference. | Unaffected |
| `tests/moltenvk/shader-activity.c` | Enables `VK_KHR_portability_subset` only when *not* on KK (`if (!kk)`). | Unaffected |

If a Windows program asks KK for `VK_KHR_portability_subset` it gets
`VK_ERROR_EXTENSION_NOT_PRESENT` — exactly as before the update.

## Tests

- `build-kosmickrisp.sh all`: applied 48 patches, macOS 26.0 check OK, full load test passed
  (device created on Apple M3), installed, `runtime.json` entry `vulkan-kosmickrisp` with
  `"metalfx": true`.
- `test-finewine-runtime.sh build/finewine-runtime` (one full run, 2026-12-07 10:05–10:23):
  126 passed, 26 failed. **Every ARM64 KosmicKrisp and vkd3d-proton check passed**, including
  HDR10/scRGB through vkd3d-proton on KK, the stress test of swap chains and windows, KK's
  shader-compile counter and the MoltenVK fallback. The KK failures were all x64 entries, and
  non-KK checks failed in the same run (join deadlock on ARM64 too, builtin import search, every
  shader overlay check including DXMT and MoltenVK, the bundle name check). Another session was
  replacing files in the same shared runtime during the run: FEX's `xtajit64.dll` and
  `xtajit.dll` (10:23, the FEX-2612 update, doc 53) and `wine.inf` (10:07). So the x64 failures are not taken as KK results.
- Re-run by hand afterwards, x64 programs built from the same test sources, in a prefix on KK from
  its first program, with the suite's own commands and environment: all pass.

  | Check (x64) | Result |
  |---|---|
  | `vulkan-device` (new and, via `FINEWINE_VULKAN_DRIVER_PATH`, the old driver) | ok, Vulkan 1.4.370 / 1.4.368 |
  | `vulkan-layered-api` on KK | ok |
  | `d3d12-clear` through Wine's vkd3d on KK | ok |
  | `d3d12-caps` through vkd3d-proton | ok: SM 6.6, binding tier 3, FL 12_0 (no tiled resources) |
  | `d3d12-clear`, `d3d12-dxil-draw`, `d3d12-minmax`, `d3d12-execute-indirect` through vkd3d-proton | ok |
  | DLSS as MetalFX: Vulkan via nvngx (driver takes FineWine's MetalFX request), D3D12 on Wine's vkd3d and on vkd3d-proton | ok |
  | `vulkan-upscale` window present: normal / upscaling off / 75 % render size | ok: 208 frames, MetalFX 480×300→960×600 / 171 frames / 1134×736 of 1512×982 |

- Not re-run: Streamline's DLSS gate checks (x64) and the shader overlay checks. Neither depends
  on what changed in KK (the overlay checks failed for DXMT and MoltenVK as well); a full suite
  run once the other sessions stop changing the runtime should settle them.

## Where things are

- Rebase check tree: `build/mesa-kk-rebase` (`old-stack` = patches on 681b4df, `rebase` = on
  71b1ea6).
- Build log of this run: `build/kosmickrisp-script-build/mesa-build.log`; staged driver
  `build/kosmickrisp-script-out/lib/kosmickrisp`.
- To put it in the app: the app build's normal runtime copy (not done here).
