# KosmicKrisp and vkd3d-proton: a second Vulkan driver and Direct3D 12 backend

**Status (2026-11-30): phases 1 to 4 and 6 done, phase 8 built and checked off screen and in a
test window, rendering fixes for phase 5 and device generated commands built. The packaged
runtime and `finewine-app/build/FineWine.app` ship KosmicKrisp with patches 0001-0024 (review
fixes included) and vkd3d-proton; the full suite passes (109 checks, 12 of them for KosmicKrisp
and vkd3d-proton). Next: Control Resonant again, to see whether the grey world is gone.** This page records why, what was decided, what was measured and the phased
plan. It was written when work stopped for the day, so the next session can start from it.

> [!NOTE]
> **Status (2026-12-10):** a work log; everything in it is committed. Today the repo has
> `patches/kosmickrisp` 0001–0048 and `patches/vkd3d-proton` 0001–0014, Mesa is pinned at
> 8212596 and vkd3d-proton at 91320c7 (`finewine-sources.lock`; see
> [51-kosmickrisp-mesa-update-2026-12.md](51-kosmickrisp-mesa-update-2026-12.md)). KosmicKrisp is
> the default for new prefixes on macOS 26 and later. "Where to pick up" is from 2026-11-29 and
> was done; `FINEWINE_STEAM_OVERLAY` now exists in the Steam bridge source. Phase 7 (ray tracing on
> KosmicKrisp) is not built.

**Contents:** [Why](#why) · [Decisions](#decisions-user-2026-11-29) ·
[What has been done](#what-has-been-done) · [Phase 1](#phase-1-result-2026-11-29-passed) ·
[Phases 2 and 3](#phase-2-and-3-results-2026-11-29) · [Phase 4](#phase-4-results-2026-11-29) ·
[The plan](#the-plan) · [Phase 6 packaging](#phase-6-packaging-and-suite-2026-11-29) ·
[Rendering fixes and phase 8](#rendering-fixes-and-phase-8-2026-11-30) ·
[Device generated commands](#device-generated-commands-and-review-fixes-2026-11-30-release-build) ·
[KosmicKrisp default, debug logging](#kosmickrisp-the-default-for-new-prefixes-and-debug-logging-2026-11-30) ·
[Patches 0026–0029](#patches-0026-0029-logging-atomics-workaround-geometry-heap-hang-diagnostics-2026-11-30) ·
[Patch 0031](#patch-0031-generated-commands-through-metal-indirect-command-buffers-2026-11-30) ·
[Patch 0033](#patch-0033-preprocessed-generated-draws-run-inside-the-render-pass-2026-11-30) ·
[Patch 0034](#patch-0034-generated-commands-sized-by-what-their-calls-used-2026-11-30) ·
[vkd3d-proton 0010](#controls-vertex-cost-and-vkd3d-proton-patch-0010-2026-12-01) ·
[CI](#ci-kosmickrisp-required-in-release-builds-2026-11-30) ·
[Open questions decided](#decisions-on-the-plans-open-questions-user-2026-11-29) ·
[Risks](#risks) · [Where to pick up](#where-to-pick-up) ·
[Infinite Warfare leftovers](#also-unfinished-from-the-night-before-call-of-duty-infinite-warfare) ·
[Streamline DLSS](#streamline-dlss-the-let-streamline-load-finewines-dlss-prefix-setting-2026-11-30)

## Why

Control Resonant refuses to start: "Your GPU does not support all the required features:
Resource binding tier 3, Shader Model 6.5". Measured with a test program on an Apple M3
(macOS 27.3) with today's runtime (Wine's vkd3d 2.1 on FineWine's MoltenVK 1.4.2):

| Checked | Reported | Cause |
|---|---|---|
| Resource binding tier | 1 | vkd3d reads MoltenVK's classic sampler limit (16 per stage), not the descriptor-indexing limits (500,000 / 1,000,000) it actually uses |
| Highest shader model | 6.0 | Hard cap in vkd3d (`libs/vkd3d/libs/vkd3d/device.c:3691`); its DXIL compiler stops at opcode 140 (Shader Model 6.2) |
| Feature level | 11_0 | MoltenVK has no geometry shaders, transform feedback, pipeline statistics, cull distance or depth clip enable |
| Ray tracing, mesh shaders, 16-bit ops | none | Not in the game's message |

Extending Wine's vkd3d to Shader Model 6.5 is months of compiler work as a private fork;
upstream vkd3d only reaches 6.2. vkd3d-proton already has Shader Model 6.8, tier 3 and DXR, but
on MoltenVK its device creation fails four checks and its shaders take an untested SPIRV-Cross
path. Khronos deprecated MoltenVK on 2026-10-13 in favour of KosmicKrisp (Mesa's Vulkan driver
on Metal, Vulkan 1.4 conformant), and every other Mac project found running vkd3d-proton uses it
(Mach9/Hadron, MacProton, MacLauncher, mproton, Cosmopolitan; all self-reported).

## Decisions (user, 2026-11-29)

- KosmicKrisp becomes a **second Vulkan driver beside MoltenVK**, chosen per prefix, for
  macOS 26 and later. MoltenVK stays the default and is not changed (macOS 15, Arknights:
  Endfield). *Changed 2026-11-30 for new prefixes, see "KosmicKrisp the default for new
  prefixes" below.*
- The **runtime floor stays macOS 15**; only the KosmicKrisp library requires 26.
- **vkd3d-proton** is ported as a Direct3D 12 backend to use with KosmicKrisp.
- FineWine's **ray tracing and MetalFX** work in MoltenVK is to be ported to KosmicKrisp.
- **Every new source gets a lock-file entry.** Added so far: `MESA_*` (681b4df, 27.0.0-devel)
  and `VKD3D_PROTON_*` (71cae09) in `finewine-sources.lock`.

## What has been done

- Sources fetched: `build/mesa-kosmickrisp-src` (Mesa 681b4df), `build/vkd3d-proton-eval`
  (71cae09 with submodules).
- **KosmicKrisp built** from unpatched Mesa for arm64, minimum macOS 26.0:
  `build/kosmickrisp-out/lib/libvulkan_kosmickrisp.dylib` (8.9 MB), build tree
  `build/kosmickrisp-build`, Python venv `build/kosmickrisp-venv`, logs in
  `build/kosmickrisp-out`.
- **Probe** `build/kosmickrisp-probe/kkprobe` loads the driver without the Vulkan loader (through
  `vk_icdGetInstanceProcAddr`, the way Wine would), creates an instance and a device with all
  145 extensions, and prints its features: `build/kosmickrisp-probe/probe-output.txt`.

What the probe showed on the M3 (driver "KosmicKrisp", Vulkan 1.4.368):

| Has | Lacks |
|---|---|
| robustBufferAccess2, robustImageAccess2, nullDescriptor | VK_EXT_transform_feedback (and its queries) |
| geometryShader, shaderCullDistance, logicOp, depthClipEnable, drawIndirectCount | single-texel texel-buffer alignment (16 bytes) |
| VK_EXT_mutable_descriptor_type | denorm float controls |
| shaderInt16, shaderInt64, shaderFloat16 | pipelineStatisticsQuery, sparseBinding |
| timeline semaphores, synchronization2, dynamic rendering | VK_EXT_mesh_shader, all ray tracing extensions |
| VK_EXT_metal_surface | VK_EXT_descriptor_buffer, pipeline libraries |

So two of vkd3d-proton's four device-creation requirements are met (robustness, null
descriptors) and two are not (transform feedback queries, single-texel alignment); the Shader
Model 6.2+ gate needs the denorm controls. Mach9's Mesa fork has commits for all three.

**The spike build is not shippable:** it links Homebrew's SPIRV-Tools dylib (built for
macOS 27) and uses a SPIRV-LLVM-Translator copy borrowed from another project on this Mac
(`/Users/stoicswe/Github/Seemless/build/s8/clc-prefix`). Phase 2 builds both from pinned sources.
The driver exports only the `vk_icd*` entry points, and its install name is an absolute build
path.

Reference material (other projects' patch sets, apply logs, the full plan and design reports,
the earlier evaluation): `build/kosmickrisp-reference/` (not in git).

## Phase 1 result (2026-11-29): passed

Runtime patch 0095 (`patches/runtime/0095-win32u-winemac-a-second-vulkan-driver-chosen-per-process.patch`):
`FINEWINE_VULKAN_DRIVER=kosmickrisp` loads the driver through its ICD entry points, without the
Vulkan loader; `FINEWINE_VULKAN_DRIVER_PATH` names the library for tests. Tested in the trial
runtime `build/finewine-runtime-kk` (a copy of the app's runtime with the rebuilt `win32u.so`
and `winemac.so`; it needs `install_name_tool -add_rpath @loader_path/../..` on both, as
packaging does) with the spike's unpatched driver:

| Test | MoltenVK (default) | KosmicKrisp |
|---|---|---|
| Vulkan device, ARM64 and x64 | ok | ok, "Apple M3 (Vulkan 1.4.368)" |
| Window present (`vulkan-upscale.c`, 2 s) | not rerun | ok, 223 frames, about 126 a second |
| Direct3D 12 on Wine's vkd3d (`d3d12-clear.c`), ARM64 and x64 | not rerun | ok, pixel read back and swap chain presented |
| Driver path that does not exist | - | one error line, then MoltenVK, ok |
| `FINEWINE_VULKAN_DRIVER=moltenvk` | ok | - |

Not tested yet: a reduced render size (present scaling), DXVK's Direct3D 9, full screen, the
suite section for it.

## Phase 2 and 3 results (2026-11-29)

**KosmicKrisp, FineWine's own build.** `scripts/build-kosmickrisp.sh` (deps, fetch, apply,
configure, build, install) builds the driver from the locked Mesa commit with
`patches/kosmickrisp`, and its three build dependencies (SPIRV-Headers, SPIRV-Tools,
SPIRV-LLVM-Translator, pinned in the lock file) as static libraries. The result links only
system libraries, has minimum macOS 26.0, loads from any folder, and is staged in
`lib/kosmickrisp` with `runtime.json`'s `vulkan-kosmickrisp` entry. A full run takes about
3.5 minutes. Homebrew's LLVM 23 is still needed at build time.

`patches/kosmickrisp`:

| Patch | From | What |
|---|---|---|
| 0001 | Mach9 441644ace (MIT) | VK_EXT_transform_feedback |
| 0002 | Mach9 b5b1758ff | single-texel alignment for texel buffer views |
| 0003 | Mach9 6be324baa | denormal preserve and flush-to-zero for 32-bit floats |
| 0004 | FineWine | transform feedback's counter copies run in order (the ported code got stop/resume and byte-count draws wrong; found by a native test, `build/kosmickrisp-work-build/xfbtest`) |

**vkd3d-proton.** `scripts/build-vkd3d-proton.sh` builds 71cae09 with `patches/vkd3d-proton` as
ARM64X using upstream's `build-arm64x.txt` unchanged, and installs `d3d12.dll` and
`d3d12core.dll` (marked builtin) in `lib/vkd3d-proton/aarch64-windows`. It is selected by
putting `<runtime>/lib/vkd3d-proton` first in `WINEDLLPATH`; no DLL overrides. Patches 0001-0008
are Mach9's eight commits (LGPL-2.1); 0009 is FineWine's, working around a winevulkan crash
(uninitialised `VkPhysicalDeviceLayeredApiVulkanPropertiesKHR`; the real fix is runtime patch
0097).

**Measured** with `tests/runtime/d3d12-caps.c` in the trial runtime, x64 and ARM64 alike:

| | Wine vkd3d on MoltenVK | Wine vkd3d on KosmicKrisp | vkd3d-proton on KosmicKrisp |
|---|---|---|---|
| Device | ok | ok | ok (refused on unpatched Mesa: "Lacking support for transform feedback") |
| Feature level | 11_0 | 11_0 | 11_1 |
| Shader model | 6.0 | 6.0 | **6.5** |
| Resource binding tier | 1 | 3 | **3** |
| Native 16-bit ops, enhanced barriers | no | no | yes |
| Ray tracing, mesh shaders, sampler feedback, VRS | none | none | none |

Open after these phases: feature level 12_0 needs tiled resources (sparse), which KosmicKrisp
lacks; device creation takes about 3.5 s per process (cause not looked at); a review of patch
0095 found that DLSS requests (`FINEWINE_DLSS=1`) would be misread by KosmicKrisp (the app must
not set it there until phase 8) and that GPU ids cached by a prefix's server under one driver
confuse a process on the other (the driver must be the same for every process of a prefix).

## Phase 4 results (2026-11-29)

- **Runtime patch 0096, DXGI swap chains for vkd3d-proton queues.** Wine's dxgi (also built as
  `winedxgi.dll`, which DXMT's dxgi forwards Direct3D 12 queues to) asks the queue for
  vkd3d-proton's `IDXGIVkSwapChainFactory` and wraps its presenter in an `IDXGISwapChain4`
  (`dlls/dxgi/vkd3d_proton_swapchain.c`, about 1,150 lines). `tests/runtime/d3d12-clear.c`, now
  with presents, back buffers, resize and a waitable swap chain, passes as ARM64 and x64 in four
  modes: Wine's vkd3d on MoltenVK, Wine's vkd3d on KosmicKrisp, vkd3d-proton on KosmicKrisp with
  Wine's dxgi, and with DXMT's dxgi in front. Present rate with sync interval 1 on the 120 Hz
  display: about 120 a second in every mode, waitable or not. A review found one defect, fixed:
  a present to a destroyed window never released the frame latency handle.
  **Not run:** full screen with this swap chain (the code follows Wine's own Direct3D 12 swap
  chain), HDR output, sync intervals above 1.
- **Runtime patch 0097, winevulkan.** The Vulkan properties inside a layered-API entry
  (`VK_KHR_maintenance7`) were left uninitialised on the way to the driver and crashed
  `vkGetPhysicalDeviceProperties2` on both drivers; fixed in `make_vulkan` and the generated
  thunks. Test: `tests/runtime/vulkan-layered-api.c`. vkd3d-proton patch 0009 worked around the
  same crash and is kept for runtimes without 0097.
- **DXIL draw test,** `tests/runtime/d3d12-dxil-draw.c` with shaders from vkd3d-proton's own
  tests (`dxil-shaders.h`, LGPL-2.1): texture load, null view, root constant buffer, 64-bit
  integers, Shader Model 6.4 dot products, 6.5 WaveMatch, 6.2 16-bit floats. All seven checks
  pass on vkd3d-proton with KosmicKrisp as ARM64 and x64, with no shader conversion warnings.
- **Mesa patch 0005 (FineWine's),** a swap chain that is not the size of its layer is stretched
  without reporting "suboptimal" on every present: at a 75% render size 712 of 712 presents were
  suboptimal before and 0 of 713 after; the picture fills the window.

## The plan

Plan for adding KosmicKrisp as a second, per-prefix Vulkan driver beside MoltenVK, with vkd3d-proton as its Direct3D 12 backend, in eight phases that each end in a go/no-go test. MoltenVK stays the default and is not modified; the runtime floor stays macOS 15, and the KosmicKrisp dylib alone carries a macOS 26 minimum.

**Spike result:** KosmicKrisp built from unpatched Mesa 681b4df and passed a native probe, so phase 1 starts on the Wine loader, not on the build. The spike build is not shippable: it links Homebrew's SPIRV-Tools dylib (built for macOS 27) and borrows a SPIRV-LLVM-Translator copy from the Seemless project. Phase 2 fixes both.

**What I checked in source and decided where the reports disagreed:**
- **Device-creation gates:** fix them in Mesa, not in vkd3d-proton. `kk_physical_device.c:772,774` still has single-texel alignment false and `:707` has denorm independence NONE; vkd3d-proton refuses at `device.c:2517-2536`. Porting the Mach9 Mesa commits gives real features rather than claimed ones.
- **Mesa base:** stay on the locked 681b4df and port a subset of Mach9's commits. The earlier apply test shows rejects in `kk_shader.c`, `kk_cmd_draw.c`, `kk_cmd_buffer.c` and `kk_query_pool.c`, so expect hand-rebasing.
- **Swap-chain scaling:** the driver-selection report was wrong that KosmicKrisp lacks `KHR_swapchain_maintenance1`; it is listed at `kk_physical_device.c:165`. win32u will therefore chain present-scaling info (`win32u/vulkan.c:1956`) while Mesa's Metal WSI supports no scaling. This needs a Mesa WSI patch and is tested in phase 1.
- **Patch numbers:** both reports claimed runtime patch 0095. The loader patch gets 0095 and the DXGI client 0096. `patches/runtime` holds leftover `0094-*.patch.head` and `.new` files, which I left alone.
- **DXGI front end:** put it in Wine's dxgi sources (dxgi.dll and winedxgi.dll), so it works with DXMT or WineD3D selected. Mach9's DXMT commit is the behavioural reference only.
- **DLSS under vkd3d-proton:** use `ID3D12DXVKInteropDevice1::BeginVkCommandBufferInterop` (`vkd3d_device_vkd3d_ext.idl:77`), which ends the render pass itself, so no vkd3d-proton patch is needed.
- **MetalFX carrier:** Mesa's `vk_common_CmdPushConstants` (`vk_command_buffer.c:253-265`) only forwards the layout, so the existing null-layout request can be intercepted in the driver.
- **Loader:** load the ICD directly from win32u, with no Khronos loader.

Nothing in this plan was built or run beyond the spike. Statements about what vkd3d-proton will report on a patched KosmicKrisp are derived from reading its gates.

### Phase 1. KosmicKrisp loads in Wine and draws

**Effort:** 3-5 days  
**Depends on:** Spike build (done).

**Goal:** A Wine process (ARM64 and x64 under FEX) uses the spike's KosmicKrisp dylib when asked, presents to a window, and falls back to MoltenVK on any failure. MoltenVK path byte-for-byte unchanged when the variable is unset.

- Runtime patch 0095, win32u (build/finewine-runtime-src/dlls/win32u/vulkan.c:3171-3193): read FINEWINE_VULKAN_DRIVER (unset|moltenvk|kosmickrisp) and FINEWINE_VULKAN_DRIVER_PATH (tests only). For kosmickrisp, dlopen the ICD; if vkGetInstanceProcAddr is not exported use vk_icdGetInstanceProcAddr, after calling vk_icdNegotiateLoaderICDInterfaceVersion(7).
- Same patch: KosmicKrisp returns no vkGetDeviceProcAddr for a NULL instance (kk_instance.c:198-246), so p_vkGetDeviceProcAddr becomes a small wrapper resolved right after the first host vkCreateInstance (near vulkan.c:643).
- Same patch: on any failure in the KosmicKrisp branch, dlclose, print one ERR line, and run the unchanged MoltenVK branch. Print the live driver once with MESSAGE so logs and tests can see it.
- Same patch, winemac (dlls/winemac.drv/vulkan.c:115): treat a library exporting vk_icdGetInstanceProcAddr as having VK_EXT_metal_surface; KosmicKrisp has no VK_MVK_macos_surface.
- tests/runtime/vulkan-device.c: print driverName/driverID. Add a KosmicKrisp section to scripts/test-finewine-runtime.sh, skipped when the dylib is absent or macOS < 26: device test arm64 and x64, fallback test with a nonexistent path, window present test (vulkan-upscale.c or a cut-down copy) at native size and with FINEWINE_RENDER_SCALE=50.
- Run the existing d3d12-clear / d3d12-guards (Wine's vkd3d) and d3d9-clear with DXVK under KosmicKrisp, to learn whether those pairs survive. Record results only; no fixes in this phase.
- Build and test in a trial runtime copy (for example build/finewine-runtime-kk via an overridable RUNTIME_DIR), never build/finewine-runtime, with the suite's own throwaway prefix (unverified how the suite creates it).

**Files:** patches/runtime/0095-win32u-winemac-a-second-vulkan-driver-chosen-per-process.patch (new), `tests/runtime/vulkan-device.c`, `scripts/test-finewine-runtime.sh`, build/kosmickrisp-out/lib/libvulkan_kosmickrisp.dylib (spike output, used as-is through FINEWINE_VULKAN_DRIVER_PATH)

**Done when:** GO: vulkan-device reports 'KosmicKrisp' as ARM64 and as x64; 60 presents reach a window; unset variable and bad path both report MoltenVK; the existing MoltenVK suite sections still pass. NO-GO: the ICD cannot be driven without the Khronos loader, or the driver crashes inside a Wine/FEX process (x18, low-4GB layout) - then stop and reassess before any vkd3d-proton work. A SUBOPTIMAL-every-frame or failed swap-chain creation at reduced render size is expected and is fixed in phase 2, not a no-go.

### Phase 2. FineWine-owned KosmicKrisp build with the vkd3d-proton gates closed

**Effort:** 1.5-2.5 weeks (dependency builds 3-5 days, patch porting 1-1.5 weeks)  
**Depends on:** Phase 1 for the tests; user decision on carrying Mach9-derived patches.

**Goal:** A reproducible, relocatable KosmicKrisp built by a FineWine script from the locked Mesa commit plus patches/kosmickrisp, advertising transform feedback, single-texel alignment and FP32 denorm modes.

- scripts/build-kosmickrisp.sh (fetch | apply | build | install), modelled on build-moltenvk.sh, from the spike's configure.sh/build.sh: venv with mako/pyyaml/packaging, MACOSX_DEPLOYMENT_TARGET=26.0, Apple clang, Homebrew LLVM 23 for the build-time tools only.
- Own dependencies instead of the borrowed ones: build SPIRV-LLVM-Translator (branch llvm_release_230) and a static SPIRV-Tools for macOS 26.0 from pinned sources into build/kosmickrisp-build/deps; add both pins to finewine-sources.lock. The script fails if otool -L shows anything outside /usr/lib and /System, and runs the kkprobe load test before install.
- install step: copy to <runtime>/lib/kosmickrisp/, install_name_tool -id @rpath/kosmickrisp/libvulkan_kosmickrisp.dylib, strip, ad-hoc re-sign, licence text, and write the graphics key 'vulkan-kosmickrisp' into runtime.json. Check whether the drirc files are needed when relocated (unverified).
- patches/kosmickrisp, first set, ported from Mach9's Mesa branch (athei/mesa macos-patched, MIT, local copies in the session scratchpad under kkgap/mach9-mesa-patches - copy them somewhere durable first): transform feedback (441644ace), single-texel alignment (b5b1758ff), denorm lowering (6be324baa). Rebase by hand where they reject on 681b4df.
- patches/kosmickrisp, FineWine's own: Metal WSI stretches a swap chain smaller than its layer (wsi_common_metal.c:133-139 and :719-722), so emulated display modes and render size work.
- Second set, ported only as phase 5 shows need: pipeline statistics, fillModeNonSolid, custom border colour, 64-bit atomics, compute derivatives, sparse, device-generated commands, large indirect-count draws, WSI pacing fixes.
- Re-run kkprobe and the phase 1 suite section against the new dylib.

**Files:** scripts/build-kosmickrisp.sh (new), patches/kosmickrisp/ (new folder: 0001 WSI stretch, 0002-0004 ported gates), finewine-sources.lock (translator and SPIRV-Tools pins; remove 'not written yet'), build/kosmickrisp-probe/kkprobe.c (reused as the load test), patches/README.md, scripts/README.md

**Done when:** GO: the script builds from a clean checkout; otool -L lists only system libraries; minos is 26.0; kkprobe shows VK_EXT_transform_feedback with transformFeedbackQueries, both SingleTexelAlignment flags YES, and denorm independence not NONE with FP32 preserve and flush; phase 1 tests pass, including the reduced render size present test with no SUBOPTIMAL. NO-GO: the three ported commits cannot be made to work on 681b4df within about a week - then fall back to building Mach9's branch as it is and re-pin the lock.

### Phase 3. vkd3d-proton device creation and off-screen DXIL draw

**Effort:** 1-1.5 weeks  
**Depends on:** Phase 2.

**Goal:** vkd3d-proton built as ARM64X creates a device on KosmicKrisp inside Wine and draws with DXIL shaders off-screen, reporting binding tier 3 and shader model 6.5 or higher.

- scripts/build-vkd3d-proton.sh (fetch | apply | build | install), modelled on build-dxvk.sh: fresh checkout build/vkd3d-proton-src at the locked 71cae09 with submodules, upstream's build-arm64x.txt cross file unchanged, build/llvm-mingw/bin at the end of PATH, -Denable_tests=false -Denable_extras=false. Check both DLLs are ARM64X with llvm-readobj.
- install: lib/vkd3d-proton/aarch64-windows/{d3d12,d3d12core}.dll marked builtin with winebuild, licences, runtime.json graphics key 'vkd3d-proton-d3d12'. Selection is by WINEDLLPATH, not DLL overrides. 64-bit only at first.
- patches/vkd3d-proton: Mach9's eight commits in order (driver ID from layered implementation, Win32 external extension check, maxTexelBufferElements clamp, null descriptor types per mutable set, back buffer index restart, minimized pacing, bounded latency wait, latency handle release). Seven passed an individual apply check on our pin; apply the series in order and fix the eighth.
- No gate-relaxing vkd3d-proton patches: phase 2 closes the gates in Mesa. Keep VKD3D_SHADER_MODEL / VKD3D_FEATURE_LEVEL as test-only overrides.
- tests/runtime/d3d12-caps.c (new): max feature level, highest shader model, binding/tiled/conservative tiers, ray tracing tier, mesh shader tier, adapter ids.
- tests/runtime/d3d12-dxil-draw.c (new, no swap chain): DXIL vertex and pixel shader from byte arrays taken from vkd3d-proton's tests/shaders headers (LGPL-2.1; no dxc on this Mac), a heap with a real texture and a null SRV, triangle, readback of one pixel from each. Run as ARM64 and x64.
- Add a third mode (vkd3d-proton on KosmicKrisp) to the suite's D3D12 matrix for the off-screen parts.

**Files:** scripts/build-vkd3d-proton.sh (new), patches/vkd3d-proton/ (new folder, 0001-0008), tests/runtime/d3d12-caps.c, tests/runtime/d3d12-dxil-draw.c, tests/runtime/dxil-shaders.h (new), `scripts/test-finewine-runtime.sh`, finewine-sources.lock (VKD3D_PROTON block wording)

**Done when:** GO: D3D12CreateDevice succeeds with no override variables; d3d12-caps prints resource binding tier 3 and shader model >= 6.5; d3d12-dxil-draw reads back the right pixels as ARM64 and as x64. NO-GO: the tree does not link as ARM64X with our llvm-mingw, or device creation still fails after phase 2 - the vkd3d log names the failing gate, which goes back to phase 2 as one more Mesa patch.

### Phase 4. DXGI front end and a windowed Direct3D 12 test

**Effort:** 1.5-2.5 weeks (step A about 1 week)  
**Depends on:** Phase 3.

**Goal:** Wine's dxgi (and so winedxgi, which DXMT forwards D3D12 queues to) can create and present a swap chain on a vkd3d-proton command queue.

- Runtime patch 0096 in dlls/dxgi: private header dxgi_vk_interfaces.h (IDXGIVkSurfaceFactory, IDXGIVkSwapChain/1/2, IDXGIVkSwapChainFactory with the IIDs from vkd3d-proton's vkd3d_swapchain_factory.idl); new vkd3d_proton_swapchain.c; in factory.c CreateSwapChainForHwnd, QueryInterface IDXGIVkSwapChainFactory before the ID3D12CommandQueue branch (factory.c:317), which today would call Wine-vkd3d functions on a foreign object.
- Step A (the checkpoint): surface factory through winevulkan's vkCreateWin32SurfaceKHR, creation checks, GetBuffer, GetCurrentBackBufferIndex, GetDesc, Present/Present1 windowed, ResizeBuffers.
- Step B (same patch, needed by games): full-screen state on wined3d_swapchain_state (keeps FineWine's display-mode emulation), frame latency and waitable handle, colour space and HDR pass-through, frame statistics, remaining IDXGISwapChain1-4 answers as Wine's d3d12 swap chain gives them. Mach9's DXMT commit 3c64fb47a8 and DXVK's dxgi_swapchain.cpp are the references.
- Extend tests/runtime/d3d12-clear.c for the new mode: hidden-window swap chain and present, waitable swap chain (three frames, handle signalled within 1 s each), ResizeBuffers then index 0, SetFullscreenState on and off. Run with DXMT's dxgi and with Wine's dxgi.

**Files:** patches/runtime/0096-dxgi-swap-chains-for-vkd3d-proton-queues.patch (new; touches dlls/dxgi/factory.c, dxgi_private.h, Makefile.in, dlls/winedxgi/Makefile.in, plus the two new files), `tests/runtime/d3d12-clear.c`, `scripts/test-finewine-runtime.sh`

**Done when:** GO: the windowed D3D12 test presents visibly correct frames through vkd3d-proton on KosmicKrisp with both DXGI front ends, as ARM64 and x64, and waitable presents run at refresh rate, not a fraction of it. The Wine-vkd3d and DXMT D3D12 paths on MoltenVK still pass unchanged. NO-GO: presents stall or pace at half rate even with Mach9's latency commits - then port Mach9's Mesa WSI pacing commits before going on.

### Phase 5. Control Resonant bring-up

**Effort:** 2-6 weeks, open-ended  
**Depends on:** Phase 4; the user providing the game and a prefix to test in.

**Goal:** The game starts, reaches gameplay and renders correctly on KosmicKrisp + vkd3d-proton; its real requirements (feature level, mesh shaders, DXR) are known.

- Launch from the trial runtime with FINEWINE_VULKAN_DRIVER=kosmickrisp and lib/vkd3d-proton first on WINEDLLPATH, set by hand as environment variables; the app setting comes in phase 6.
- First run with VKD3D_DEBUG on and d3d12-caps output saved: record which feature level, shader model and optional features the game asks for.
- Fix what the logs show, in this order of preference: port the matching Mach9 Mesa commit from the phase 2 second set; a FineWine Mesa or vkd3d-proton patch; an override variable only as a temporary diagnostic.
- Set VKD3D_SHADER_CACHE_PATH to a per-prefix folder and give Mesa's cache a stable location; measure cold and warm start.
- Measure whether tile-based barrier workarounds help (add VK_DRIVER_ID_MESA_KOSMICKRISP beside MESA_HONEYKRISP in device_workarounds.c:766-779) and keep the patch only if it does.
- Confirm Arknights: Endfield still runs unchanged on MoltenVK from the same trial runtime.
- If the game needs feature level 12_2, mesh shaders or DXR to start, stop and re-plan: phase 7 (ray tracing) and new mesh shader work (6-10 weeks, no usable patches) move ahead of phase 6.

**Files:** patches/kosmickrisp/ (further ported commits as needed), patches/vkd3d-proton/ (0009 onwards as needed), patches/runtime/0096 (step B fixes)

**Done when:** GO: main menu and several minutes of gameplay with correct picture and acceptable frame pacing, no override variables that claim missing features. NO-GO or re-plan: the game demands mesh shaders, DXR or feature level 12_2 at start, or an anti-cheat component refuses the environment (no circumvention; report and stop).

### Phase 6. App setting and packaging

**Effort:** 1.5-2 weeks  
**Depends on:** Phase 5 (settings can be started in parallel after phase 3).

**Goal:** Users choose the Vulkan driver and Direct3D 12 backend per prefix in FineWine.app; the runtime ships KosmicKrisp and vkd3d-proton while still passing the macOS 15 check.

- PrefixSettings.swift: VulkanDriver enum (moltenvk default, kosmickrisp) and direct3D12Backend (vkd3d default, vkd3dProton), both decoding unknown or missing values to the defaults. With KosmicKrisp effective: emit FINEWINE_VULKAN_DRIVER=kosmickrisp and do not emit FINEWINE_DLSS (keep DXMT_ENABLE_NVEXT for D3D11).
- Runtime.swift: graphics keys 'vulkan-kosmickrisp' and 'vkd3d-proton-d3d12', offers() requiring key + file + macOS >= 26. No new RuntimeCapability (a runtime.json without a capabilities list claims all of them, Runtime.swift:216-218).
- LaunchPlan.swift: one effectiveVulkanDriver decides both the variable and whether lib/vkd3d-proton is prepended to WINEDLLPATH, so vkd3d-proton is never paired with MoltenVK; launch-log notes; a program's own variable can pin it to MoltenVK. GameFixes.swift: pin Endfield to MoltenVK.
- ConfigurationTab.swift pickers and notes (DLSS and Vulkan/D3D12 upscaling unavailable under KosmicKrisp until phase 8); new strings in all six Localizable.strings; ShaderCaches.swift vkd3d cache folder.
- Packaging: scripts/build-finewine-runtime.sh calls the two install steps when their outputs exist; scripts/lib/check-macos-compat.sh gains --skip so the runtime is checked against 15.0 without lib/kosmickrisp and the driver separately against 26.0; assert nothing in bin/lib links the KosmicKrisp dylib.
- Reported GPU ids: patches/kosmickrisp patch reading FINEWINE_GPU_VENDOR_ID/DEVICE_ID, skipped when the application's engine name is 'vkd3d' so vkd3d-proton keeps Apple's ids and does not switch to its NVIDIA code paths (device.c:10147, state.c:7808-7817).
- Decide from phase 1 results whether DXVK D3D9 and Wine's vkd3d are allowed with KosmicKrisp or greyed out.
- Swift tests (PrefixSettingsTests, RuntimeTests, LaunchPlanTests), docs/finewine-runtime-format.md, docs/technical.md, build-all.sh/build-local.sh, CI workflow step.

**Files:** finewine-app/Sources/FineWineCore/Prefixes/PrefixSettings.swift, Runtime.swift, LaunchPlan.swift, GameFixes.swift, ShaderCaches.swift, `finewine-app/Sources/FineWine/Prefix/ConfigurationTab.swift`, finewine-app/Sources/FineWineCore/Resources/*.lproj/Localizable.strings (six languages), `finewine-app/Tests/FineWineCoreTests/`, scripts/build-finewine-runtime.sh, scripts/lib/check-macos-compat.sh, scripts/build-all.sh, scripts/build-local.sh, patches/kosmickrisp/ (GPU ids patch), docs/finewine-runtime-format.md, docs/technical.md, .github/workflows/build-finewine-full.yml

**Done when:** GO: a packaged trial runtime passes the full suite and the macOS 15 compat check; Swift tests pass; a prefix switched to KosmicKrisp + vkd3d-proton in the app starts Control Resonant; a default prefix and Endfield behave exactly as before; on a runtime without the keys the option is disabled with a reason. Behaviour on a real macOS 15 Mac (dyld refuses the dylib, win32u falls back) can only be confirmed on such a machine.

### Phase 7. Ray tracing on KosmicKrisp

**Effort:** 3-5 months (acceleration structures and ray queries about 4-6 weeks each, pipelines 6-10 weeks); the figures are estimates from reading, not measured  
**Depends on:** Phase 2. Independent of phases 4-6; moves ahead of phase 6 if phase 5 shows the game needs DXR.

**Goal:** VK_KHR_acceleration_structure, ray_query and ray_tracing_pipeline on KosmicKrisp using Metal 4 acceleration structures, so vkd3d-proton reports DXR. This is new work: the MoltenVK code (Metal 3, SPIRV-Cross) carries over as design only.

- Feasibility checks first, as small native programs: can MSL under Metal 4 turn a resource id read from a buffer into an instance_acceleration_structure; does a structure placed in a heap leave the application's bytes usable; do Metal's build sizes fit Vulkan's contract; how does vkd3d-proton hand structures to shaders (descriptor or address).
- Acceleration structures: new bridge/mtl_acceleration_structure, vulkan/kk_acceleration_structure, GPU-side instance conversion kernel in libkk, descriptor type, residency, compaction queries.
- Ray queries: NIR lowering pass plus emission of Metal intersection_query in compiler/nir_to_msl.c (no precedent in Mesa; other drivers lower to a software walk).
- Ray tracing pipelines: lower all stages to one compute shader per pipeline with nir_lower_shader_calls, modelled on lavapipe; 32-byte group handles (vkd3d-proton requires it, device.c:9091); VK_KHR_pipeline_library for vkd3d-proton.
- Last: host commands, serialization, indirect builds, ray_tracing_maintenance1.
- Port scripts/test-moltenvk-raytracing.sh to a KosmicKrisp run; then a Vulkan CTS ray_query / ray_tracing_pipeline subset; then a DXR check in d3d12-caps.

**Files:** patches/kosmickrisp/ (ray tracing series; touches src/kosmickrisp/bridge, compiler/nir_to_msl.c, vulkan/kk_*, libkk/*.cl), scripts/test-kosmickrisp-raytracing.sh (new, from test-moltenvk-raytracing.sh), `tests/runtime/d3d12-caps.c`

**Done when:** Checkpoint A (go/no-go for the whole design): the feasibility programs pass. Checkpoint B: the existing raytracing.c test passes on KosmicKrisp with ray queries. Checkpoint C: rtpipeline.c passes and d3d12-caps reports ray tracing tier 1.1 through vkd3d-proton.

### Phase 8. MetalFX upscaling and DLSS on KosmicKrisp

**Effort:** 3-5 weeks  
**Depends on:** Phases 4 and 6. Independent of phase 7.

**Goal:** FineWine's automatic MetalFX upscaling, live switch, and DLSS-as-MetalFX work for Vulkan and Direct3D 12 programs on KosmicKrisp, with nvngx.dll and the app's environment contract unchanged.

- Automatic spatial upscale in Mesa's Metal WSI: when the swap chain is smaller than the layer and the switch is on, size the drawable to the layer and replace the present blit (wsi_common_metal.c:541-563) with an MTL4FXSpatialScaler pass through a new bridge/mtl_metalfx. Same notify state (finewine.metalfx.<pid>) and FINEWINE_METALFX_* variables as MoltenVK patch 0006. MacProton's Mesa patch 0007 is the nearest existing code.
- vkd3d-proton sizes its swap chain to the surface and scales in its own blit (swapchain.c:2142-2244), so the WSI trigger never fires there; add a vkd3d-proton patch that hooks that blit or creates the Vulkan chain at back-buffer size.
- MetalFX as a command: intercept the null-layout vkCmdPushConstants with the FineWine magic stage mask in kk_CmdPushConstants2 (kk_cmd_buffer.c:871) before the layout is used; new vulkan/kk_cmd_metalfx.c encoding MTL4FXTemporalScaler / MTL4FXFrameInterpolator with the unchanged request struct.
- nvngx (patches/dxmt/0015): for D3D12, try ID3D12DXVKInteropDevice1 first (GetVulkanResourceInfo, BeginVkCommandBufferInterop / End) and fall back to the two FineWine GUIDs for Wine's vkd3d. Add a driver check so a hand-set FINEWINE_DLSS=1 cannot send the request to a driver that does not understand it.
- App: lift the phase 6 notes and re-enable FINEWINE_DLSS under KosmicKrisp.
- Frame generation presentation depends on the phase 4 swap chain; the Streamline route stays blocked on the existing open decision about NVIDIA's signature check, which this plan does not change.

**Files:** patches/kosmickrisp/ (WSI upscale, MetalFX command, bridge/mtl_metalfx), patches/vkd3d-proton/ (present-blit hook), patches/dxmt/0015-nvngx-nvapi-dlss-for-direct3d-12-on-vkd3d-proton.patch (new), finewine-app/Sources/FineWineCore/Prefixes/PrefixSettings.swift, ConfigurationTab.swift, tests/runtime/vulkan-upscale.c, tests/runtime/dlss-d3d12.c

**Done when:** Checkpoint A: vulkan-upscale.c passes on KosmicKrisp with the live switch. Checkpoint B: the NGX-level Vulkan test and dlss-d3d12.c pass in the vkd3d-proton mode. Checkpoint C: upscaling visibly active in Control Resonant.

## Phase 6, packaging and suite (2026-11-29)

The app settings are a separate part of this phase; this is the build and test side.

**Packaging.** `scripts/build-finewine-runtime.sh package` starts from an empty folder, so, as
for FEX and DXMT, it puts the two parts back when their builds exist:
`scripts/build-kosmickrisp.sh runtime` (a new step: only the copy of the staged driver into
`lib/kosmickrisp` and the `vulkan-kosmickrisp` entry, with no need for the sources or
Homebrew's LLVM) and `scripts/build-vkd3d-proton.sh install`. vkd3d-proton goes in only
together with KosmicKrisp. `KOSMICKRISP=0` leaves both out. `scripts/build-finewine.sh` builds
both after GLDirect when the Mac can (`scripts/build-kosmickrisp.sh host`: macOS 26 or later
and Homebrew's LLVM at the locked major version); otherwise it prints a note and the runtime
is packaged without the two entries, which the app shows as the choices greyed out.
`KOSMICKRISP=1` makes that an error, `KOSMICKRISP=try` (used by the CI workflow) also turns a
failed build into a note.

**The macOS check.** `scripts/lib/check-runtime-compat.sh <runtime>` is now what `package` and
`build-finewine.sh` run: everything in `bin` and `lib` against macOS 15.0 except
`lib/kosmickrisp` (`check-macos-compat.sh` gained `--skip`), `lib/kosmickrisp` against 26.0,
and no Mach-O file outside that folder linked to `libvulkan_kosmickrisp.dylib` (load commands,
weak ones included; win32u.so only has the file name as text, to open it when asked). Mesa's
three weak `pthread_mutexattr_*` imports are listed in `scripts/lib/macos-gated-apis.txt` with
the reason, and `build-kosmickrisp.sh` uses the same check instead of a list of its own.

**Suite.** `scripts/test-finewine-runtime.sh` has a KosmicKrisp section (skipped with a line
when the runtime has no `lib/kosmickrisp` or macOS is older than 26; the vkd3d-proton part
skipped when the runtime has no `lib/vkd3d-proton`). The checks on KosmicKrisp run in a prefix
of their own, `pfxkk`, whose every process has `FINEWINE_VULKAN_DRIVER=kosmickrisp`; the
fall-back check and the MoltenVK half of the layered-API check run in the first prefix.
Result in the trial runtime `build/finewine-runtime-kk` (Apple M3, macOS 27.3), each as ARM64
and x64:

| Check | Result |
|---|---|
| A driver path that does not exist: MoltenVK, with the error line and "finewine: Vulkan driver: MoltenVK" | ok |
| `vulkan-layered-api.c` on MoltenVK and on KosmicKrisp | ok |
| Vulkan device on KosmicKrisp ("finewine: Vulkan driver: KosmicKrisp") | ok, Apple M3 (Vulkan 1.4.368) |
| Window present for 2 s (x64 only, as the upscaling check), normal and at render size 75% | ok: 199 and 233 frames, picture 480x300, screen 1134x736 of 1512x982 |
| `d3d12-clear.c` on Wine's vkd3d + KosmicKrisp | ok |
| `d3d12-caps.c` on vkd3d-proton | ok: feature level 11_1, shader model 6.5, resource binding tier 3 |
| `d3d12-clear.c` on vkd3d-proton behind Wine's DXGI and behind DXMT's | ok, vkd3d-proton's log names its build in each run |
| `d3d12-dxil-draw.c` on vkd3d-proton | ok: 7 checks, none skipped |

The window check cannot see whether a present was called suboptimal (the test program accepts
it); it requires at least 20 frames a second and the 75% screen. The whole suite has not been
run with this section in it: only the section, cut out of the script into a scratch runner.

**Second run of the section (same day, later).** Run four more times from the scratch runner
against the trial runtime. Two runs with the runtime's full path passed every check, with the
same results as above (221 to 244 frames in the window check). The other two showed:

- A runtime folder given as a path from the current folder (`scripts/test-finewine-runtime.sh
  build/finewine-runtime-kk`) made the three vkd3d-proton checks fail: the folder goes on
  `WINEDLLPATH`, and Wine found no vkd3d-proton there. The script now turns the folder into a
  full path first, and with that the three checks pass for such a path. The section's
  programs also write to a file instead of a pipe, so a check does not wait for the prefix's
  background programs to let go of the pipe.
- **An x64 test program sometimes spins for minutes, not fixed.** All four runs stood still
  for 6 to 16 minutes at one program. In the two runs where the place is known it was an x64
  program: the fall-back device check (344 seconds, then it passed), and `d3d12-clear` on
  Wine's vkd3d with KosmicKrisp. That one was looked at
  (`build/kk-phase6-pkg/spin-sample.txt`): the program had not finished its work; its Windows
  thread waited in `macdrv_destroy_cocoa_window` → `OnMainThread`, and the main thread used a
  whole core inside a signal handler (`_sigtramp` → ntdll) reached from the release of that
  request's block (`cocoa_event.m`). It was ended by hand after 9 minutes, so that run shows
  the check as failed; the checks after it passed. The same programs take 1 to 11 seconds
  when run by themselves. Whether this is the rare window-destroy hang seen before, something
  in the hand-rebuilt `winemac.so` and `win32u.so` of the trial runtime, or the Mac being busy
  (load 6 to 7 during these runs) is not known. The suite has no time limit for a program,
  so such a spin holds the whole suite up.

**Found while checking.** In the trial runtime `win32u.so`, `winemac.so` and `winevulkan.so`
are built for macOS 27.3, not 15.0: they were rebuilt by hand with `make` in
`build/finewine-runtime-build` without `MACOSX_DEPLOYMENT_TARGET=15.0`, which the build script
exports. The same files sit in the build tree, newer than their sources, so the script's
`build` step will not make them again by itself and `package` then stops at the macOS check
(as it should). Before the next real package: remove those three modules' object files and
`.so` files in the build tree (or touch their sources) and run
`scripts/build-finewine-runtime.sh build`.

**Not done or not checked.** A real `package` run and a full `build-finewine.sh` run with the
new steps (only their code paths, on a scratch copy of the trial runtime); the CI workflow
(a virtual machine may not be able to run the driver's load test, hence `KOSMICKRISP=try`
there; it also needs network access to Mesa's GitLab and to PyPI); macOS 15 itself.

## Rendering fixes and phase 8 (2026-11-30)

**Why.** Control Resonant started on KosmicKrisp + vkd3d-proton (Shader Model 6.5, binding
tier 3, feature level 11_1) and drew its UI, but the 3D world was a uniform grey haze. The
probe had shown the gaps: no samplerFilterMinmax (vkd3d-proton then quietly makes Direct3D 12
MINIMUM/MAXIMUM samplers averaging ones, `libs/vkd3d/resource.c`; engines build depth pyramids
and occlusion culling on them), custom border colours only behind an experimental flag, no
VK_EXT_dynamic_rendering_unused_attachments (vkd3d-proton warns it is needed "for correct
operation"), no fillModeNonSolid, compute derivatives or 64-bit atomics.

**What was added** (`patches/kosmickrisp`, details in `patches/README.md`):

| Patch | From | What it fixes |
|---|---|---|
| 0006 | Mach9 31852efe, a30df858 | min/max reduction emulated before Apple family 10 |
| 0007 | Mach9 c4667264 | custom border colours and border colour swizzle by default |
| 0008 | Mach9 87d726df + FineWine fix | compute shader derivatives (global id in quad groups) |
| 0009 | Mach9 a8a4de11 | 64-bit atomics (with 0008: Shader Model 6.6) |
| 0010 | part of Mach9 e9f4bc19 | wireframe polygons |
| 0011 | Mach9 11053cf4, acd5376e | Vulkan CTS fixes for shaders, images, limits |
| 0012-0016 | Mach9 0349fadc, 073a4f86, 4bf71394, 5fcb98bc, 9a6dbc6e | barrier, FIFO pacing, layer references, held presents, drawable residency |
| 0017 | FineWine | render pipelines follow the pass's colour attachments (unused attachments extension) |
| 0018 | FineWine | stand-in attachment where a pipeline blends into a slot the pass leaves out |
| 0019 | FineWine | MetalFX as a command (DLSS SR and FG), "FineWine MetalFX" in driverInfo |
| 0020 | FineWine | swap chain smaller than its window upscaled with MTL4FXSpatialScaler |
| 0021 | FineWine | reported GPU ids, except to engine "vkd3d" |

0017 is the strongest suspect for the grey world: before it, on Apple's tile memory a pipeline
whose colour attachments were not the pass's wrote each G-buffer target with the next one's
colour and the last one with zeros (22 of 76 native checks failed; vkd3d-proton's
unknown-RTV-format test showed the same). Min/max (0006) is the other: without it every
MINIMUM/MAXIMUM result was an average.

DXMT patch 0015: nvngx.dll sends DLSS requests for Direct3D 12 on vkd3d-proton through
`ID3D12DXVKInteropDevice1` (`BeginVkCommandBufferInterop` / `End`), and only to a driver that
takes them (MoltenVK, or "FineWine MetalFX" in `driverInfo`); NVAPI gained
`SetCreatePipelineStateOptions`, the one call Control Resonant asked for that was missing, and
the other Direct3D 12 answers dxvk-nvapi gives. `scripts/build-kosmickrisp.sh` writes
`"metalfx": true` into the `vulkan-kosmickrisp` entry of `runtime.json` when the driver carries
that marker, and the app then keeps `FINEWINE_DLSS` for prefixes on KosmicKrisp
(`WineRuntime.kosmicKrispTakesMetalFXRequests`); a runtime without the flag behaves as before.

**Integration.** The three MetalFX patches were made on 0001-0005 and rebased here as
0019-0021. 0019 only met 0009 and 0018 in `kk_device.h`. 0020 met 0013-0016 in the Metal window
code: since 0015 drawables are fetched on a queue of the swap chain's own, so the drawable size
is now set before a fetch starts and the size of the drawable an acquire gets decides between
blit and upscale; the layer is the swap chain's own reference (0014); the
`get_mtl4_command_queue` hook that 0016 removed is not added back. The whole series 0001-0021
applies with `git apply` to a fresh 681b4df and gives the tree that was built.

**Measured** (Apple M3, macOS 27.3, packaged runtime `build/finewine-runtime`, full suite
`scripts/test-finewine-runtime.sh`: 108 passed, 0 failed, in 6.5 minutes; the native tests are
in `build/kk-render-build` and `build/kk-metalfx-build`):

| Check | Result |
|---|---|
| `d3d12-caps.c` on vkd3d-proton | feature level 11_1, **shader model 6.6** (was 6.5), binding tier 3 |
| `d3d12-minmax.c` on vkd3d-proton (new suite check) | minimum and maximum results reduce, no averages, ARM64 and x64 |
| `d3d12-dxil-draw.c`, `d3d12-clear.c` on vkd3d-proton, both DXGIs | ok, ARM64 and x64 |
| Window present on KosmicKrisp (now also with upscaling off) | 235 frames in 2 s, 480x300 upscaled by MetalFX to 960x600, not with `FINEWINE_METALFX_AUTO=0`; 237 frames at render size 75% (screen 1134x736 of 1512x982) |
| DLSS on KosmicKrisp (new suite checks, `FINEWINE_DLSS=1`) | Vulkan through nvngx, Direct3D 12 on Wine's vkd3d, Direct3D 12 on vkd3d-proton (through vkd3d-proton's own device): super resolution and frame generation, ARM64 and x64 |
| MoltenVK sections (DLSS, upscaling, ray tracing, ...) | unchanged, pass |
| Native, per patch | min/max 15472 checks, border colours 13, derivatives 384, 64-bit atomics 9, fill mode 3, attachments 90 of 90 under Metal validation |
| Builds | `otool` minos 15.0 on all 29 `lib/wine/aarch64-unix/*.so`, 26.0 on `lib/kosmickrisp`; app Swift tests 404, 0 failures |

**Not checked:** Control Resonant itself with these patches (the game was running from
/Applications during this work and was not touched; `/Applications/FineWine.app` does not have
them yet: the new app is `finewine-app/build/FineWine.app`); HDR swap chains with the upscale; a
window resized while upscaled; two swap chains of different sizes in turn; multisampled and
multiview passes with a stand-in attachment; the cost of the per-pipeline render pipeline
variants and of the 64-bit atomic locks in a real game. Device generated commands
(`build/kk-dgc-patches`, `tests/runtime/d3d12-execute-indirect.c`) were from a separate track;
they are now 0022-0024 (below).

**Review fixes (2026-11-30, later).** A review of the integrated series 0001-0024 (with the
device generated commands of `build/kk-dgc-patches` rebased as 0022-0024) found five faults;
each is fixed in the patch that brought it, and the series still applies with `git apply` to a
fresh 681b4df and gives the tree that was built (working copy `build/kk-final/mesa`):

| Patch | Fault | Fix |
|---|---|---|
| 0006 | the custom border lowering ran before the min/max emulation: a MIN/MAX sampler with a custom border got a blend of two reductions | min/max runs first; clamp-to-border case in `kkminmax` (old driver: 4 groups wrong, new: 16336 exact) |
| 0019 | MetalFX effects were made again whenever the render subrect changed (dynamic resolution reset history every frame, freed objects in use) | made for the whole input texture, subrect per frame (`inputContentWidth`, dynamic resolution on); `kkdynres`: 24 frames of changing sizes, one effect |
| 0019 | autoreleased texture views and replaced effects could be freed before the GPU ran them | the command buffer keeps every Metal object it recorded with until reset (`kk_cmd_buffer::metal_objects`) |
| 0019 | "FineWine MetalFX" was reported on any device; without MetalFX only the corner of the colour was copied | marker only where MTL4FXTemporalScaler runs; fallback scales with a filtered blit |
| 0020 | one spatial scaler per device, made again and freed under GPU work when swap chains of different sizes presented in turn; drawableSize set while a timed-out fetch could be in nextDrawable | one scaler per swap chain (`destroy_upscale_state` hook); drawableSize set on the fetch queue just before nextDrawable |

Found on the way: MetalFX writes only into private storage (Metal's validation layer stopped
every MetalFX test at "outputTexture must have private storage mode"; KosmicKrisp's images are
in shared heaps), so 0019 sends such outputs through a texture of its own; the MetalFX tests
now also pass under `MTL_DEBUG_LAYER=1`. FineWine's MoltenVK patch 0004 has the same dynamic
resolution fault (the request's input size is in its rebuild key and becomes
`desc.inputWidth`); it was not changed here. Checked: native kkminmax, kkdgc,
kkxfb, kkmetalfx, kkextra, kkdynres; in Wine, ARM64 and x64 on the packaged runtime with the
new driver: d3d12-execute-indirect, d3d12-unused-rtv, d3d12-minmax, d3d12-dxil-draw,
d3d12-clear, dlss-d3d12 on vkd3d-proton and on Wine's vkd3d, DLSS for Vulkan through nvngx.dll,
vulkan-upscale.c with upscaling on, off and at render size 75%. Not checked: two swap chains
of different sizes presenting in turn, a device without MetalFX (the marker and the blit
fallback are only reached there through a request without depth and motion), a game.

## Device generated commands and review fixes (2026-11-30, release build)

**Why.** vkd3d-proton builds Direct3D 12 command signatures that change root constants or
vertex and index buffer views per command (ExecuteIndirect, GPU-driven drawing) on
VK_EXT_device_generated_commands. Without it each command draws with the state bound before,
another way to get a wrong world.

**What.** `patches/kosmickrisp/0022` and `0023` (Mach9 e1c0fdbf and a86f1cbe: the extension,
then the geometry stage, without which vkd3d-proton turns the feature off) and `0024`
(FineWine: barriers between the generation kernels and the draws that read what they wrote).
They were made on 0001-0005 and rebased onto 0006-0021; one hunk, the extension list, was placed
by hand. The review fixes above went into 0006, 0019 and 0020 themselves; 0024's description
was rewrapped. `scripts/build-kosmickrisp.sh all` applies all 24 to a fresh 681b4df and gives
the tree of the working copy `build/kk-final/mesa` (2136cc8b). `scripts/test-finewine-runtime.sh`
gained `d3d12-execute-indirect.c` in the KosmicKrisp section (vkd3d-proton, ARM64 and x64, fails
on vkd3d-proton's "Device generated commands is not supported" line too).

**Measured** (Apple M3, macOS 27.3; runtime from the full chain `build-kosmickrisp.sh all`,
`build-finewine-runtime.sh package`, the fex, dxmt, dxvk, mtld3d and gldirect installs,
`build-app.sh`):

| Check | Result |
|---|---|
| `build-kosmickrisp.sh all` | "applied 24 patches"; load test "KosmicKrisp Mesa 27.0.0-devel (git-681b4df9a5), FineWine MetalFX on Apple M3, Vulkan 1.4.368, device created" |
| `runtime.json` | `vulkan-kosmickrisp`: `dllPath` lib/kosmickrisp, `metalfx` true |
| Full suite | 109 passed, 0 failed, in about 6 minutes; KosmicKrisp section 12 checks, among them ExecuteIndirect (6 checks), min/max (9), SM6 shaders (7, none skipped), DLSS through vkd3d-proton, window 226 frames in 2 s |
| Native `kkdgc` on the staged driver | 12 of 12 cases, 10 runs of 10, and with `MTL_DEBUG_LAYER=1` |
| Builds | minos 15.0 on all 29 `lib/wine/aarch64-unix/*.so`, 26.0 on `lib/kosmickrisp`; `diff -rq` of the app's `Contents/Resources/Runtime` and `build/finewine-runtime`: no differences; app Swift tests 404, 6 skipped, 0 failures |

**Not checked:** a game (Control Resonant) with 0022-0024; indirect execution sets, mesh and ray
tracing tokens (not supported, as in Mach9); what per-sequence draws cost with many thousands of
sequences. `/Applications/FineWine.app` was not touched and does not have this build.

## KosmicKrisp the default for new prefixes, and debug logging (2026-11-30)

**Decision (user, 2026-11-30):** KosmicKrisp is the default on macOS 26 and later, for new
prefixes only.

- **New prefixes** made by FineWine (the new-prefix sheet, the installer path, Steam Play's
  prefix) on macOS 26 or later, with a runtime that has KosmicKrisp, are created with
  Vulkan driver = KosmicKrisp and, when the runtime has it, Direct3D 12 = vkd3d-proton. Both
  are stored in the prefix's `finewine.json` before Wine's first start, so `wineboot --init`
  already runs on KosmicKrisp. The one place is `PrefixService.createPrefix`.
- **Existing prefixes keep exactly what they have.** A prefix whose `finewine.json` has no
  driver keys is MoltenVK with Wine's vkd3d, as before; there is no migration. Imported
  CrossOver bottles, copies, moves, snapshot copies and restores keep their stored values too.
- **macOS 15**, or a runtime without KosmicKrisp: nothing changes.
- **Arknights: Endfield** stays on MoltenVK: `Endfield.exe` is pinned to MoltenVK at launch in
  any prefix that lists it. (Until 2026-12-04 a built-in Endfield profile also kept a new
  installer prefix on MoltenVK from the start; profiles are now the user's own, and a prefix
  made for the installer follows its setting until the game is installed.)
- A prefix made from one of the user's profiles takes the profile's settings as they are.

**Debug logging (per prefix setting).** One box turns on the logging needed to find out why a
game fails, in every layer. Each start gets its own folder beside its launch log,
`~/Library/Application Support/FineWine/Logs/<prefix>/<yyyy-MM-dd HH.mm.ss> <name> debug/`, so
logs that open their file with "w" cannot wipe the previous start's:

| File in the debug folder | Written by |
|---|---|
| `kosmickrisp-<exe>-<pid>.log` | KosmicKrisp (`MESA_LOG_FILE` with `%n-%p`, only with a driver that has patch 0026) |
| `kosmickrisp-failed-msl/<pid>-<n>.metal` | KosmicKrisp: shaders Metal refused to compile |
| `vkd3d-proton.log` | vkd3d-proton (`VKD3D_LOG_FILE`) |
| `<exe>_d3d11.log`, `_dxgi`, `_d3d12`, `_nvngx`, `_nvapi` | DXMT |
| `<exe>_d3d9.log` | DXVK |

Wine, Wine's vkd3d, MoltenVK and FEX write to stderr, which stays in the launch log
(`<stamp> <name>.log`). Collect Logs adds the debug folders, any other `*.log` the prefix's
own variables wrote into its log folder, and the macOS unified-log lines for the GPU and the
prefix's processes over the last session (`macos-unified.log`; macOS hides some details as
`<private>`). The prefix's own variables still win over the box.

**KosmicKrisp patch 0026** (made as `build/kk-logging/0026-kk-log-gpu-failures-and-vulkan-errors-when-asked.patch`,
now in `patches/kosmickrisp`; see "Patches 0026-0029" below). With
`FINEWINE_KK_LOG=1` or `MESA_LOG_FILE` set, KosmicKrisp prints Vulkan error and device-lost
reasons (a release Mesa drops them otherwise), every failed command buffer with the whole
Metal error (the userInfo says which fault, for example
`kIOGPUCommandBufferCallbackErrorTimeout`) and command buffers slower than
`FINEWINE_KK_SLOW_MS` (default 250 ms, 0 = off). `MESA_LOG_FILE` takes `%p` and `%n` and is
then opened for appending, so steam.exe from the Steam stand-in no longer truncates the game's
file. The driver carries the text `FineWine log files %n %p`; the app looks for it before it
uses `%n-%p`.

Checked natively on the M3 (build `build/kk-logging`, test `build/kk-logging/test/kkfault.c`):
one file per process, appending, Vulkan errors printed only when asked, slow command buffers
logged, kkprobe unchanged. Not forced here: a failed command buffer (the GPU drops writes to
unmapped addresses, and neither 21 s of work nor an endless compute loop was stopped by a
watchdog); that line is the diagnostic build's, which logged a real GPU timeout from Control
Resonant.

**Why the Control Resonant launch log went quiet after start-up:** not a capture fault. The
launch log is the process's stdout and stderr, inherited by steam.exe and the game. During
play nothing wrote there any more: the prefix has `WINEDEBUG=-all`, its own `VKD3D_LOG_FILE`
sends vkd3d-proton to `vkd3d-proton.log` (which holds the device loss: "Failed to wait for
present semaphore", then `VK_ERROR_DEVICE_LOST`), and the release KosmicKrisp printed nothing.
Once the box is there, that prefix's own `VKD3D_LOG_FILE`, `MESA_LOG_FILE` and
`FINEWINE_VULKAN_DRIVER_PATH` (the diagnostic driver) should be removed, because they win over
it.

## Patches 0026-0029: logging, atomics workaround, geometry heap, hang diagnostics (2026-11-30)

**What.** Four FineWine patches on top of 0001-0025, made as commits in a fresh clone
`build/kk-release/mesa` (681b4df plus 0001-0025 applied as commits) and exported into
`patches/kosmickrisp` in house style; `build/kk-release/configure.sh` and `build.sh` build it
with `scripts/build-kosmickrisp.sh`'s flags. Not yet in a runtime: `build-kosmickrisp.sh` was
not run into `build/finewine-runtime`, and `/Applications/FineWine.app` does not have them.

| Patch | From | What it does |
|---|---|---|
| 0026 log GPU failures | `build/kk-logging` (reviewed), rebased with no conflict | `FINEWINE_KK_LOG=1` or `MESA_LOG_FILE`: Vulkan errors, device-lost reasons, failed and slow command buffers; `%n`/`%p` log names (above) |
| 0027 per-lane atomic operands | `build/kk-atomicwa` (reviewed), rebased with no conflict | `KK_WORKAROUND_21`; `FW_KK_ATOMIC_WA=0` or `MESA_KK_DISABLE_WORKAROUNDS=21` turns it off |
| 0028 geometry heap | part of `build/kk-diag`'s tree, plus the two review leftovers | allocations that can fail without wrapping, draws that do not fit come out empty, the heap grows (128 MB up to 2 GB) |
| 0029 hang diagnostics | the rest of `build/kk-diag`'s tree, made opt-in | per-encoder records, watchdog timestamps, generated-command copies and reports, only with the debug-logging box or `FW_KK_*` set; `FW_KK_SKIP_PIPELINES` bisect switch |

**0028 in more detail.** Upstream's GPU allocator added every request to the heap's bottom,
failed ones too, and on overflow returned from the allocating thread only (KosmicKrisp has no
GPU abort): thread 0 of an unrolling work group then left the other 1023 threads at a barrier
until the GPU watchdog ended the command buffer. Now `poly_heap_try_alloc_offs` fails cleanly:
requests up to 32 KB use one atomic add but only while the bottom is inside the heap, larger
ones compare-and-swap, and the bottom cannot wrap. Restart, adjacency (`libkk_unroll_adjacency`,
a review leftover) and generated-draw unrolling make the draw empty with all threads leaving
after the barrier; GS setup, tessellation setup and the tessellation prefix sum make their draw
empty too. The aborting allocator (a review leftover) uses the same reservation and demand
record; its one remaining caller, the tessellator's per-patch point allocation, runs one thread
per patch with no barrier, so nothing waits on it, but such a patch is left without its points.
A failed request records the bottom (at most the heap's size) plus that request, never a sum;
requests of 128 MB or more record nothing. The driver reads the record when a submission
completes and when a recording starts using the heap, and gives later command buffers a heap
25% larger than asked for, rounded to a power of two. If that allocation is refused, the
current heap stays and the refused size is never asked for again (at most half of it from then
on), so later command buffers do not retry it; the growth is logged only once the new heap
exists. Reserving every request with
compare-and-swap cost about 10% of the frame time in the benchmark, so small requests take the
atomic-add path.

**0029 in more detail.** On only with `FINEWINE_KK_LOG=1` (the debug-logging box sets it) or
when `FW_KK_HANG_TS`, `FW_KK_HANG_MS`, `FW_KK_DGC_SNAP` or `FW_KK_DGC_CLAMP` is set (the names
the user was given for the diagnostic build). With the box: records, watchdog timestamps, a
copy of the first 128 sequences of each generated-commands call, reports for failed buffers
and buffers over 1000 ms, and MSL dumps in `kk-shaders/` inside the app's debug folder (next to
`kosmickrisp-<exe>-<pid>.log`). `FW_KK_DGC_CLAMP` changes what is drawn and is only on when
set. Off, each hook is one inline check of a global and the generated-commands kernels take
their old path behind a uniform branch. The ad hoc counters and "FineWine diag:" lines of
`build/kk-diag` are not carried; 0026 logs failed and slow buffers.

**First Control Resonant run with 0029 (2026-11-30, fresh prefix `CONTROL-Resonant-63234b5a`,
box on).** The KosmicKrisp log had 5300 "Failed to create timestamp counter heap: Cannot create
heap; there are too many heaps already allocated in this process or on the system" from the
start, so no buffer had timestamps. One command buffer then ran 41,579 ms (48 encoders, 114
draws, 83 generated sequences, 50 pipelines); its 3 generated-commands calls were sane (largest
indexCount 1440, instanceCount 1), so garbage ExecuteIndirect arguments are ruled out. The next
buffer (one `write_u32` kernel) failed with `kIOGPUCommandBufferCallbackErrorTimeout`. The
per-lane atomic workaround (0027) was on. So the long work is ordinary draws or dispatches,
most likely a shader that loops very long or forever on some data. The report named neither
the slow buffer's encoders nor its pipelines' MSL (only the failed buffer's `write_u32`).

**Why the heaps ran out, and the fix.** A native test (`newCounterHeapWithDescriptor` in a
loop) shows Metal allows **32 counter heaps per process**, whatever their size (1, 64 or 4096
entries), at most 4096 entries each, and a released heap's place can be used again. The app's
timestamp query pools are counter heaps too. The first 0029 gave every command buffer its own
4096-entry heap from the moment it recorded its first encoder until its completion handler ran,
with a pool of up to 256: a game with more than about 30 command buffers recorded or in flight
used them all, and every later buffer tried (and logged) a new one. Not a leak: Metal's limit is
far lower than the pool's. Now each device makes at most 4 heaps, only when needed, cut into
blocks of 64 timestamps; a command buffer takes blocks as its encoders need timestamps (at most
32) and gives them back after its report or when it is reset or freed unsubmitted. A refused
heap is logged once and the diagnostics carry on with the heaps they have; when every block is
taken, that is logged once, those encoders are untimed, and the report counts the timestamps not
written. The app keeps at least 28 of the 32 heaps for its query pools (31 with the watchdog's
usual one heap).

**Reports now** list, after where the GPU was slow (watchdog spans, slowest encoders, or what a
failed buffer never finished), **every encoder** of the buffer in order (kind, timing, draws,
dispatches, generated sequences, libkk kernels, and each pipeline as `P<n> '<debug name>'
[vert=<hash> frag=<hash>]`; at most 4096 lines), then **every pipeline** of the buffer with its
hashes, its MSL written to `kk-shaders/` (once per hash, at most 64 MB per process), and every
libkk kernel used.

**Bisecting: `FW_KK_SKIP_PIPELINES=<hash>[,<hash>...]`**, the 16-digit hashes the reports print
(any stage; `0x` optional). Draws and dispatches whose bound shaders have MSL with a listed hash
are not recorded: plain, indexed, indirect, GS/tess-emulated, and generated-commands calls
(judged by the pipeline bound when the call is recorded, so a call that switches pipelines
through an indirect execution set is judged by the one bound before it). Each hash is logged
when it is first skipped (with the pipeline's debug name); the counts are logged with every
report and when the device is destroyed. It works with or without the box, changes what is
drawn, and is never on by default. To use it on Control: take the slow buffer's pipelines from
the report, skip half of them, and see whether the timeout goes away. No marker inside encoders
was added: with timestamps working, `FW_KK_HANG_TS=cmdbuf` times every encoder, and the skip
list narrows an encoder down to a pipeline.

Test driver: `build/kk-release/libvulkan_kosmickrisp-hunt.dylib` (0001-0029 as now, signed ad
hoc), for `FINEWINE_VULKAN_DRIVER_PATH` in a test prefix.

**Checked** (Apple M3, macOS 27.3, drivers loaded directly; GPU work kept short, no hang or
stress cases):

| Check | Result |
|---|---|
| Series | 0001-0029 apply with `git apply` to a fresh 681b4df clone (`build/kk-release/verify`); the tree equals `build/kk-release/mesa`; both build |
| `kkprobe`, `kkheap`, `kkdgc`, `fwcount` (0025's counters) | pass, logging off and on |
| `kkheap heap` | frame 1 skips what did not fit and logs "the geometry heap (128 MB) was too small (144 MB asked for) ... asking for a 256 MB heap", then "the geometry heap grew from 128 MB to 256 MB"; frames 2 and 3 draw all |
| Refused growth (temporary build whose heap allocation fails from 256 or 512 MB; not shipped) | each refused size is tried once and logged as "could not allocate a ... geometry heap; staying at ..."; later overflows say a bigger heap could not be allocated; `kkadj` passes |
| `build/kk-release/adjtest/kkadj` (new) | adjacency draws of 72M indices and a 60M-index line strip with adjacency (480 MB) come out empty in milliseconds; an indirect GS draw of 24M vertices too; small draws work before and after; 4300 indirect adjacency draws of 139 MB (fast path) and 279 MB (compare-and-swap path) grow the heap to 256 and 512 MB, the next frame fits; clean under `MTL_DEBUG_LAYER=1` |
| `kkwf`, `kkcull` | with 0027 on: kkwf only T7 and T10 fail (by design), kkcull 0 failing; `FW_KK_ATOMIC_WA=0`: T4 and T12 wrong, C0 and C5 fail |
| `kkdgc_dgcdiag` | off: no `MESA` or `FineWine` line; box on: start and "on" lines only; with `FW_KK_HANG_MS=0.001`: 22 "FineWine dgc:" lines, right counts and maxima, 10 shaders dumped |
| `kkdgc_dgcreset reset 200` (box on, `FW_KK_HANG_MS=0.001`) | 200 call reports, 0 "never wrote" |
| `hangtest_short` (0.4 s spin) | cmdbuf timestamps name the spin encoder and pipeline and dump its MSL; watchdog shows the 340 ms span (the test's own check expects cmdbuf's line) |
| `kkdgc_dgcstress bench 1024 10 40` | 0001-0025 7.15 ms per frame, 0001-0029 off 7.22 (10 runs each, spread about 0.4 ms); box on the same |
| Counter-heap limit (native test, after the Control run) | 32 heaps per process at 1, 64 or 4096 entries; 4097 entries refused ("max is 4096"); 32 again after releasing |
| 2000 short command buffers (`hangtest_short` variant, `FW_KK_HANG_MS=0.001`, every buffer reported up to the 1000-report cap) | watchdog, 40 in flight: no heap error, 998 of 998 reports with all timestamps, 1 heap, 31 query pools left for the app; cmdbuf, 250 in flight: the same, 4 heaps, 28 query pools left; 300 at once (more than the 256 blocks): the "all 256 timestamp blocks ... are taken" line once, 88 reports count untimed encoders, no heap error |
| `hangtest_short` after the fix | cmdbuf names encoder #2 (277 ms) and passes; watchdog has the 299 ms span; both list all 3 encoders with their pipelines and hashes and dump all 3 shaders |
| `FW_KK_SKIP_PIPELINES` | the spin pipeline's hash: the 0.4 s buffer takes 7.5 ms (0.8 ms with the box off), 9 dispatches counted, first-skip line names 'hangtest spin pipeline'; the triangle's fragment hash: 42 draws counted |
| `kkprobe`, `kkheap`, `kkheap heap`, `kkdgc`, `kkdgc_dgcdiag` after the fix | pass off and on; `kkdgc_dgcdiag` with `FW_KK_HANG_MS=0.001`: 11 reports and 11 call lines, no "never wrote", no heap error |
| Benchmark after the fix (box off) | 6.22 ms per frame against 6.04 for the first 0029, medians of 8 interleaved runs (spread about 0.7 ms) |

**Not checked:** the fixed 0029 in Control Resonant (the hunt driver is built, the game was
not run); a real failed command buffer through 0029 (none could be forced natively); a GPU hang
test (it stalls WindowServer); tessellation heap overflow.

## Patch 0031: generated commands through Metal indirect command buffers (2026-11-30)

**Why.** Measured in Control Resonant with 0029's diagnostics: KosmicKrisp recorded one Metal
indirect draw (and a root-table bind) for every sequence up to `maxSequenceCount`, not for the
count the game's count buffer gives. vkd3d-proton passes the command signature's
MaxCommandCount as `maxSequenceCount`. One frame's command buffer had 247 generated-command
calls, 3,437,860 draws (almost all empty) and 9.4 s of GPU time; one call had maxSequenceCount
44,931, used 367 and took 729 ms. Indexed calls also ran `libkk_dgc_unroll` with 1024 threads
per sequence up to the maximum. The game ran at about 5 fps in the world. Control's generated
draws are indexed with an index-buffer token and no GS, tessellation or restart, so they take
the new path.

**What** (`patches/kosmickrisp/0031-kk-generated-draws-run-only-the-sequences-the-count-gives.patch`):

- `libkk_dgc_process` writes the count it read into a 32-byte state buffer: the Metal ICB
  execution range {0, count}, the unroll grid and the grid of the fill kernel. It no longer
  reads index-buffer tokens past the count.
- A hand-written MSL kernel (`vulkan/kk_dgc_icb.c`, built on first use) encodes one command per
  sequence used into a Metal indirect command buffer: buffers 0 (root table), 1 (sampler
  table), 2 (per-draw data, one upload per call) for vertex and fragment, then the draw, or
  `reset()` when it is empty. The render encoder runs it with
  `executeCommandsInBuffer:indirectBuffer:` and the range from the state buffer. Pipeline and
  encoder state are inherited. Indexed draws always read 32-bit indices `libkk_dgc_unroll` wrote
  into the geometry heap first (ICB draws have no index buffer length); without an index-buffer
  token it reads the bound one, and the unrolled draws go to a region of the preprocess buffer
  (`kk_dgc_layout_buffers` reserves `maxSequenceCount` x 20 bytes for DRAW_INDEXED layouts
  without the token), not to a new allocation per call.
- Dispatches: a compute ICB of concurrent dispatches, the same way.
- `libkk_dgc_unroll` runs one threadgroup per sequence used on both paths.
- Every render and compute pipeline of a device with `deviceGeneratedCommands` is made with
  `supportIndirectCommandBuffers` (an ICB must never run a pipeline made without it: a probe
  that did, earlier the same day, made the GPU fault and reset for every app).
- Two ICBs per kind per command buffer, used in turn, from a device pool, returned at reset or
  free; size `maxSequenceCount` rounded up to a multiple of 4096, about 720 bytes per command
  whether used or not (44,931 sequences: 45,056 commands, about 31 MB). Memory is bounded: all
  ICBs together within `FW_KK_DGC_ICB_BUDGET_MB` (default 768; idle ones are dropped first,
  largest first, then a call that would go over takes the per-sequence path with one
  warning); idle ones within `FW_KK_DGC_ICB_POOL_MB` (default 256) and 8 per kind, the largest
  dropped first; an idle ICB more than twice the size needed is not taken. Reusing one in the
  same command buffer waits on a fence the encoder that ran it updated.
- Per-sequence path kept for: tessellation, geometry shaders and transform feedback, adjacency,
  triangle fans and last-vertex flat shading without indices, multiview, compute shaders with
  per-draw data, more than `FW_KK_DGC_ICB_MAX` sequences (131072), calls over the memory budget,
  and `FW_KK_DGC_ICB=0` (which also leaves pipelines as before). `FW_KK_DGC_ICB_LOG=1` logs each
  call's path with the ICB memory in use and idle.
- 0029's reports count an ICB call as one draw or dispatch, encoder marked "(indirect command
  buffer)"; the sequences used are in the "FineWine dgc:" lines.

Test driver: `build/kk-release/libvulkan_kosmickrisp-hunt-run3.dylib` (0001-0031, signed ad hoc),
for `FINEWINE_VULKAN_DRIVER_PATH`. `hunt-run2` was left as it was.

**Checked** (Apple M3, macOS 27.3, drivers loaded directly; each new GPU program ran first under
`MTL_DEBUG_LAYER=1` without an error; no GPU work longer than about 0.3 s):

| Check | Result |
|---|---|
| Series | 0001-0031 apply to a fresh 681b4df (`git archive` of `build/mesa-kosmickrisp-src`), the tree equals `build/kk-release/mesa`, and it builds; 0032 still applies on top |
| `build/kk-final/dgctest/kkdgc` (24 new cases; the old version is `kkdgc-before-0031.c`) | all pass with `FW_KK_DGC_ICB=1` (3 runs) and `0` (3 runs) and under `MTL_DEBUG_LAYER=1`; GS cases log "one by one (geometry shader or transform feedback)"; `FW_KK_DGC_ICB_MAX=100` sends the 4096-sequence cases one by one, also passing |
| New cases | 4096 sequences with count 3 (draw, Vulkan and DXGI index buffers; copies past the count are white and would show), count 0, count 4096, no count buffer, conditional rendering false/true, DRAW_INDEXED without index-buffer token (firstIndex 6, vertexOffset -2), restart strips, 8-bit indices, occlusion query (48 samples, both paths), two and three calls in one render pass, dispatches (4096, count 2, a zero-group sequence, four calls across a render pass) |
| `MTL_SHADER_VALIDATION=1`, `FW_KK_DGC_ICB=0` | every case passes, run in groups (`KKDGC_ONLY`): in one process Metal's validation crashes in its heap tracking at a commit, with the pre-0031 driver too. With validation, GPU-encoded render ICB draws draw nothing, so ICB runs are checked without it |
| `kkprobe`, `kkheap`, `kkheap heap`, `kkdgc_dgcdiag` | pass, logging off and on, switch on and off; `kkheap heap` logs the heap growth as before; `kkdgc_dgcdiag` with `FW_KK_HANG_MS=0.001`: 22 "FineWine dgc:" lines, 11 reports, no "never wrote"; with ICBs the reports say "1 draws" per call where they said 4 |
| Memory bounds (after review) | `kkdgc` passes with `FW_KK_DGC_ICB_BUDGET_MB=4` (8 calls go one by one, one warning), `FW_KK_DGC_ICB_POOL_MB=1` (nothing stays idle) and `FW_KK_DGC_ICB_MAX=100`; the benchmark's two 40,960-command ICBs: 57 MB |
| `hangtest_short` (`FW_KK_HANG_MS=200`) | cmdbuf names the spin encoder and passes; watchdog shows the 314 ms span (the test's own check expects cmdbuf's line), as before |
| Pipeline cost of `supportIndirectCommandBuffers` (native, 60 render + 60 compute pipelines from new sources) | compile 8.6 / 4.0 ms with, 9.3 / 4.2 ms without; 4000 small draws: no difference beyond the run-to-run noise (0.23-2 ms) |

Benchmark (`kkdgc <driver> bench <A|B|C|D> 40000 300 <calls>`, per call, CPU record + submit and
wait; submits kept under about 250 ms, 300 ms pauses):

| Layout | before 0031 | 0031, `FW_KK_DGC_ICB=0` | 0031 |
|---|---|---|---|
| A: DRAW only, no root tables (200 calls) | 1.6 + 0.6 ms | 1.55 + 0.6 ms | 0.13 + 0.33 ms |
| B: push constants + vertex buffer (8 calls) | 9.8 + 2.4 ms | 9.7 + 1.9 ms | 0.2-0.4 + 0.9-1.1 ms |
| C: B indexed with an index-buffer token (4-8 calls) | 11.9 + 6.5 ms | 9.7 + 2.5 ms | 0.3 + 0.5 ms |
| D: B indexed with the bound index buffer (4-8 calls) | 10.1 + 2.5 ms | 10.1 + 3.5 ms | 0.06-0.2 + 0.35-0.6 ms |

Making a 65,536-command ICB costs about 25 ms of CPU once (pooled after). What remains per call
is processing over all `maxSequenceCount` threads (cheap, most return at once), the render pass
split every generated-commands call has, and the root-table uploads.

**Not checked:** Control Resonant with run3 (draw counts in its 0029 report should now be one
per call, sequences used in the dgc lines); ICB memory in the game (bounded by
`FW_KK_DGC_ICB_BUDGET_MB`; if the game logs the budget warning, generated commands go one by one
again and the budget or the two-per-kind slots need another look);
multiview and pipeline-statistics queries with ICBs (they take or would need the old path);
GS and tessellation stay per sequence (about 180 us each natively) - if Control's slow
encoders show "GS/tess emulation" in the report, that needs a GPU-driven emulation pass next.

## Patch 0033: preprocessed generated draws run inside the render pass (2026-11-30)

**Why.** With 0031 in place, Control Resonant's slow frames (3024x1898, M3, 110-120 ms of GPU
time, per-encoder timestamps over 30 frames) still spent 48.9 ms in 222 render passes with
generated draws, 34.4 ms in 222 compute passes between them ("DGC-prep": `libkk_dgc_process`,
`libkk_dgc_unroll`, `write_u32`) and 18.4 ms in gaps between encoders. Every
`vkCmdExecuteGeneratedCommandsEXT` did compute work where the render pass was, so the pass
ended and began again per call, and on Apple's tile-based GPUs that stores and reloads every
attachment. vkd3d-proton (`libs/vkd3d/command.c`) already calls
`vkCmdPreprocessGeneratedCommandsEXT` for nearly every ExecuteIndirect on KosmicKrisp, which is
not on its list of tilers (`device_workarounds.c`): hoisted into the init command buffer when
the list is outside a render pass, otherwise batched (the render pass ends once, all calls of
the run are preprocessed, one barrier COMMAND_PREPROCESS -> DRAW_INDIRECT, then all executed
with `isPreprocessed`). KosmicKrisp's preprocess was empty, so execution did everything.

**Options looked at** (native Metal model and probes in `build/kk-release/dgc-perf-bench/`):
tile shaders encoding the ICB (`dispatchThreadsPerTile`) and an object stage both compile, but
later draws would need a barrier inside the pass, which on a tiler is a partial render (the
same cost as a split), and the object stage would turn every vertex shader into a mesh shader.
Encoding from the vertex stage with rasterization off was not run: the headers do not say
which stage `executeCommandsInBuffer` reads in, and a wrong guess runs half-written commands.
Real preprocessing needs nothing undefined, so that is what was built.

**What** (`patches/kosmickrisp/0033-kk-preprocessed-generated-draws-run-inside-the-render-pass.patch`):

- Preprocessing does the work for draws. With the state command buffer's state it uploads the
  root table as the next draw would bind it (a CPU-only copy of `kk_flush_dynamic_state`'s root
  fields; push descriptors are flushed) and the per-draw data into that command buffer's upload
  memory, takes commands from a render ICB that command buffer keeps until it is reset (calls
  share one of 16,384 commands; a bigger call gets its own and the next calls take what it
  leaves), and records one kernel into the preprocessing command buffer. Execution with
  `isPreprocessed` finds the call (same preprocess buffer, stream, count buffer, layout and
  maximum), flushes the render state and runs the ICB in the render pass. A barrier at the end
  of the preprocessing compute encoder (dispatch -> vertex, fragment, dispatch) makes the
  commands visible to later encoders, also in later command buffers.
- One kernel per call, `kk_dgc_icb_process_fill_draw` / `_dispatch` (MSL in `kk_dgc_icb.c`):
  each thread reads count and predicate, thread 0 writes the ICB range, threads past the count
  return, the rest build their root table and encode their command. It replaces
  `libkk_dgc_process`, the heap reset, `libkk_dgc_unroll` and the fill kernel (four dispatches
  and three barriers) whenever the call can use it, preprocessed or not. A direct grid of
  `maxSequenceCount` threads: the model showed no gain from an indirect grid. Root tables per
  sequence copy only what is in use (draw section, push constants, sets and dynamic buffers up
  to the pipeline layout's and never below the last one set, the tail; everything without a
  pipeline layout) in 16-byte units; root uploads are 16-byte aligned for that.
- Indexed draws read the application's index buffer, from the index-buffer token or the bound
  one, under the direct draws' rules: lists without list restart, strips only with restart at
  the default index, no last-vertex flat shading, no 8-bit indices (Vulkan-mode tokens when
  `indexTypeUint8` is on, a bound 8-bit buffer). The kernel clamps the index count to what the
  buffer holds past firstIndex (token size, or bound range), and resets the command for a null
  or misaligned address or an index type Metal cannot read: ICB draws have no index buffer
  length, so this is their only bound. vkd3d-proton's tokens are DXGI mode (16/32-bit), so
  Control's draws qualify. Everything else keeps the unroll kernel.
- Left to execution (done there as before, or with the one kernel): dispatches (they end no
  render pass), conditional rendering at preprocess or at execute, what needs the unroll,
  tessellation, geometry shaders and the other cases 0031 runs one by one, multiview at
  execution, `maxSequenceCount` above `FW_KK_DGC_PRE_MAX` (65,536), and a new ICB that would take
  all ICBs past 3/4 of `FW_KK_DGC_ICB_BUDGET_MB` (the last quarter stays for calls not
  preprocessed). A command buffer the queue re-records for another submission never
  preprocesses: its state command buffer is not recording, or is recording again (maybe on
  another thread) with state that has nothing to do with the call.
- Lifetimes, when the preprocessing command buffer is not the state command buffer (the spec
  only needs the state command buffer to be recording at the call, so either may be reset
  first): the state words (count and ICB range) are in the preprocess buffer (its size
  requirement grew by 32 bytes), the root table template is in the preprocessing command
  buffer's memory when only its kernel reads it (layouts with per-sequence root tables; without,
  the draws bind the template, so it stays with the state command buffer), and the ICB is
  shared with a reference count: it goes back to the device when the last of the two is reset
  (`FW_KK_DGC_ICB_LOG` says "shared, goes back to the device").
- Matching: a preprocess left to execution adds a marker for its preprocess buffer, so an
  execute after it does not find an older call preprocessed into the same buffer (same stream,
  count buffer, layout and maximum) and run that call's commands.
- Push constants in per-sequence root tables: up to the end of the commands layout's pipeline
  layout ranges and its tokens, and also up to the end of what `vkCmdPushConstants` set (a
  commands layout with a push constant token may name a pipeline layout with less than the
  bound pipeline's; without push constant or sequence index tokens the runtime keeps no
  pipeline layout and the whole table is copied).
- Switches: `FW_KK_DGC_FUSED=0` (0031's kernels), `FW_KK_DGC_PRE=0` (nothing ahead),
  `FW_KK_DGC_PRE_MAX`; `FW_KK_DGC_ICB=0` as before. `FW_KK_DGC_ICB_LOG=1` also logs each
  preprocess ("commands a-b of an indirect command buffer of n", "(another command buffer)" when
  hoisted, or "left to execution (why)"), each preprocessed execute, and which kernels a call
  took.
- Hang diagnostics (0029): the new paths stay on with them, so encoder timestamps measure what
  runs. The "FineWine dgc:" copies of a call's sequences are made only for calls that take
  `libkk_dgc_process`; `FW_KK_DGC_DIAG=1` (with diagnostics on) and `FW_KK_DGC_CLAMP` send every
  call there, as before 0033.

Test driver: `build/kk-release/libvulkan_kosmickrisp-perf2.dylib` (0001-0033, signed ad hoc).
`libvulkan_kosmickrisp-combined.dylib`, which the Control prefix loads, was left as it was.

**Checked** (Apple M3, macOS 27.3, drivers loaded directly; each new GPU program ran first
under `MTL_DEBUG_LAYER=1` without an error; no GPU work longer than about 0.3 s;
`MTL_SHADER_VALIDATION` not used):

| Check | Result |
|---|---|
| Series | 0001-0033 apply to a fresh 681b4df (`git archive` of `build/mesa-kosmickrisp-src`) into `build/kk-release/verify33/mesa`, the tree equals `build/kk-release/mesa`, and it builds |
| `build/kk-final/dgctest/kkdgc` (29 new cases; the version before is `kkdgc-before-0033.c`) | all 70 checks pass with `FW_KK_DGC_ICB=1` and `0`, `FW_KK_DGC_FUSED=0`, `FW_KK_DGC_PRE=0`, `FW_KK_DGC_PRE_MAX=100`, `FW_KK_DGC_ICB_MAX=100`, `FW_KK_DGC_ICB_BUDGET_MB=4`, `FW_KK_DGC_ICB_POOL_MB=1`, `FINEWINE_KK_LOG=1` (with and without `FW_KK_DGC_DIAG=1`), and under `MTL_DEBUG_LAYER=1` (ICB on and off) |
| New cases | batched (`pre-*`) and hoisted into a second command buffer (`hoist-*`): draws, DXGI and Vulkan index-buffer tokens, bound index buffer, count 0, maximum, no count buffer, three calls sharing one ICB, occlusion (48 samples), conditional rendering begun after preprocessing (false and true: redone at execution), 8-bit indices and restart strips, both command buffers submitted twice (`-resub`: the re-recording leaves it to execution); review fixes: `pre-refused` (one preprocess buffer, count 1 then 3, second preprocess left to execution: draws 3; the driver before drew 1), `hoist-reset` (state command buffer reset before the preprocessing one runs), `hoist-rerecord` (preprocessing command buffer resubmitted while the state one records again), `push-range-0/1/2` (commands layout with 16 bytes of push constants, pipeline with 24; the driver before lost bytes 16-23). `KKDGC_OLD_DRIVER=1` skips the two that are unsafe on the driver before the fixes |
| `KKDGC_NO_U8=1` (indexTypeUint8 off) | Vulkan-mode tokens and restart strips take the application's indices, preprocessed and not; all pass, also under `MTL_DEBUG_LAYER=1` |
| `kkprobe`, `kkheap` (under `MTL_DEBUG_LAYER=1`), `kkheap heap`, `kkalloc` (50,000 draws, 3 frames, 2 pools) | pass |
| `kkdgc_dgcdiag` | passes with logging off and on; with `FW_KK_HANG_MS=0.001`: 6 "FineWine dgc:" lines (calls still on `libkk_dgc_process`), no "never wrote"; adding `FW_KK_DGC_DIAG=1` gives the same 22 lines as the 0001-0032 driver |

Benchmark (`kkdgc <driver> bench`, per call, CPU record + submit and wait, submits under about
250 ms, 300 ms pauses; raw output and the script in `build/kk-release/dgc-perf-bench/0033/`).
New options: `KKDGC_BENCH_DXGI=1` (DXGI index-buffer tokens), `KKDGC_BENCH_PRE=1|2` (batched or
hoisted preprocessing), `KKDGC_BENCH_RT=WxH` (an RGBA8 and an RGBA16F target filled with noise,
loaded and stored), `KKDGC_BENCH_MIX=n` (every n-th call has the full size, the others 1,000
sequences with 30 used). Quads are 4x4 pixels on the big targets.

| Case | 0001-0032 (combined) | 0033 |
|---|---|---|
| 3024x1898, C DXGI, 100 calls of 1,000 with 30 used, not preprocessed | 0.17 + 0.42 ms | 0.17 + 0.46 ms |
| same, batched / hoisted | 0.18 + 0.45 / 0.16 + 0.45 ms | 0.17 + **0.05** / 0.28 + **0.06** ms |
| 3024x1898, C DXGI, 120 calls, every 40th 13,000 with 10,000 used, not preprocessed | 0.16 + 0.41 ms | 0.18 + 0.39 ms |
| same, batched / hoisted | 0.17 + 0.48 / 0.18 + 0.51 ms | 0.42 + **0.07** / 0.40 + **0.11** ms |
| 3024x1898, B (push constants + vertex buffers), batched / hoisted | 0.08 + 0.43 / 0.15 + 0.39 ms | 0.24 + **0.08** / 0.13 + **0.05** ms |
| 16x16, B, 40,000 with 300 used, 8 calls | 0.12 + 0.71 ms | 0.06 + 0.26 ms |
| 16x16, C DXGI tokens | 0.20 + 0.88 ms | 0.06 + 0.19 ms |
| 16x16, C Vulkan tokens (8-bit indices on: unroll) | 0.30 + 0.87 ms | 0.08 + 0.50 ms |
| 16x16, D bound index buffer | 0.28 + 0.78 ms | 0.06 + 0.22 ms |
| 16x16, A (draw only), 200 calls | 0.12-0.13 + 0.30-0.36 ms | 0.07-0.12 + 0.28-0.38 ms (noise) |

Recording a preprocessed call costs more CPU (0.4 ms per call in the mixed case, which takes a
new ICB for each 13,000-sequence call); the 0.08-0.13 ms of the others is within the noise.
Not preprocessed, the split stays and dominates on big targets.

After the review fixes (`results-after-fix.txt`, same script): the big-target preprocessed
cases are unchanged (submit and wait 0.05 / 0.09 / 0.02 ms batched, 0.04 / 0.10 / 0.04 ms
hoisted). The 16x16 cases were noisy (load average 13-18 from other builds); run back to back,
the drivers before and after the fixes fell in the same ranges (B 0.27-0.80 ms, C 0.45-0.83 ms).

**Not checked:** Control Resonant. With `FW_KK_DGC_ICB_LOG=1` the log should show "preprocess,
... commands" and "execute, ... preprocessed, in the render pass" lines for the game's calls (if
it shows "left to execution", the reason is in brackets); then the per-encoder timestamps again
(`FW_KK_HANG_TS=encoder`), where the "DGC-prep" compute passes between the render passes should
be gone. A native Metal model of Control-like frames predicted about 61 -> 15 ms GPU time; the
estimate for the game was 110-120 -> 50-65 ms. ICB memory: a command buffer holds about 720
bytes per `maxSequenceCount` of its preprocessed calls (Control: about 210,000-285,000, so
150-210 MB per command buffer in flight); past 3/4 of the 768 MB budget calls are left to
execution, which still works. Vertex fetch through vertex pulling issues the load before its
bounds select (`kk_nir_lower_vbo.c`), and a vertex buffer token too small for an attribute
gives base 0: an out-of-range vertex index still reads past the buffer. Unchanged here (the
unroll copied index values as they were); the fix is to clamp the element and base before the
load.

## Patch 0034: generated commands sized by what their calls used (2026-11-30)

**Why.** Control Resonant (release build 22:23, KosmicKrisp 0001-0033, debug logging on) lost
the device a moment after DLSS was switched to Ultra Performance. Its KosmicKrisp log
(`Logs/CONTROL-Resonant-63234b5a/2026-11-30 22.38.34 CONTROL Resonant debug/kosmickrisp-*.log`):
- one command buffer of 5188 ms GPU time with 466 encoders, 1,709,919 draws and 16
  generated-command calls ("FineWine dgc:" lines) of maxSequenceCount 106,319 or 114,917 with
  0-4,833 sequences used; the slowest spans (180-190 ms, 1295 ms around encoder #96) held the
  encoders "draws 106319 ... generated commands" without "(indirect command buffer)";
- earlier, once: "generated commands would need another indirect command buffer of 118784
  commands (83 MB) beyond the 768 MB budget ... such calls run one by one";
- the failure: MTL4 command queue error 1 with `kIOGPUCommandBufferCallbackErrorOutOfMemory`
  underneath (KosmicKrisp names it `MTL_COMMAND_QUEUE_ERROR_TIMEOUT`), then
  `VK_ERROR_DEVICE_LOST`.

What happened, from the code: 0031 makes each ICB for maxSequenceCount (about 720 bytes a
command, 77 MB for 106,319); a command buffer keeps two per kind and the ones it outgrew, so a
few command buffers in flight fill the 768 MB budget. A call that finds no room runs one by
one: `libkk_dgc_process` + `libkk_dgc_unroll` (index buffer token) + `write_u32` (the
`[dgc_process,dgc_unroll,write_u32]` encoders), then one Metal draw per sequence up to the
maximum. The other calls ran through the one-kernel path at execution (a one-dispatch compute
encoder with no libkk kernel before each ICB encoder), not preprocessed: the 106,319/114,917
calls are above `FW_KK_DGC_PRE_MAX` (65,536), and the others ask for an arena of
maxSequenceCount commands each and run into the preprocessing budget (3/4 of 768 MB, counting
every live ICB). The token rule for 8-bit indices did not play a part: vkd3d-proton's tokens
are D3D12 mode (`index_mode_is_dx`), and those calls took the application's indices.
vkd3d-proton also preprocesses only batches of two or more calls, or calls it can hoist into an
earlier command buffer (`d3d12_command_list_execute_indirect_state_template_dgc`); a lone call
runs as `PREPROCESS_AND_EXECUTE` and KosmicKrisp never sees a preprocess for it. Ultra
Performance renders at a third of the size (1008x633 to 3024x1898 in the log); why the game
used more or larger calls then is not known.

**What** (`patches/kosmickrisp/0034-kk-generated-commands-are-sized-by-what-their-calls-used.patch`,
`kk_dgc_icb.c` "sizing by demand", `kk_dgc.cl`, the fused MSL):
- Demand record: a 16 KB shared buffer per device, made on first use. Words 0-3 are the
  overflow record (calls over their limit, the last one's count and limit); every call key
  (layout id + the power of two of maxSequenceCount, a CPU hash table, one word each, shared
  when all 4092 are taken) has a high-water word that thread 0 of the processing kernel raises
  with an atomic max to the count it read before any limit. A key seen for the first time starts
  from the highest word of its layout's other keys (vkd3d-proton passes ExecuteIndirect's
  MaxCommandCount as maxSequenceCount, and an application may change it on every call).
- ICB size: next power of two of 2 x the high water, at least `FW_KK_DGC_CAP_MIN` (4096), at
  most maxSequenceCount and `FW_KK_DGC_ICB_MAX` (131,072, now the ICB limit). No count buffer:
  maxSequenceCount. The slot's real capacity (sizes are multiples of 4096) is the limit the
  GPU gets. Preprocessing reserves the same number of commands; `FW_KK_DGC_PRE_MAX` compares
  against it.
- GPU limit: the fused kernel runs one thread per command it may write and clamps the count;
  `libkk_dgc_process` clamps its count (`seq_cap`) so the ICB range, unroll grid and fill grid
  follow. Over the limit: first sequences only, one overflow counted. The CPU reads the
  overflow record when a call is recorded and when a submission completes; the first overflow
  is logged as a warning, later ones with debug logging or `FW_KK_DGC_ICB_LOG=1` (50 lines).
- One by one (GS, tessellation, transform feedback, adjacency, fans/flat shading without
  indices, multiview, ICB off or no budget): 1.5 x the high water rounded to 1024, at least
  1024, at most `FW_KK_DGC_SEQ_MAX` (16,384), and `FW_KK_DGC_SEQ_BUDGET` (65,536) such draws
  per command buffer (later calls get what is left, at least 64; one warning). About 2.7 us of
  GPU time per mostly empty draw on the M3, so about 0.2 s at most per command buffer. A
  sequence with a geometry shader, tessellation or transform feedback runs its own compute work
  and restarts the render pass: 0.18-0.25 ms each on the M3 (`kkdgc` bench with
  `KKDGC_BENCH_GEOM=1`, 16x16 and two 2560x1440 targets), so it counts as 128 draws (512 per
  command buffer), its size is 1.5 x the high water in steps of 16 (at least 16), and later
  calls get at least 4.
- `FW_KK_DGC_DEMAND=0`: everything by maxSequenceCount, as 0031-0033.

**Checked** (Apple M3, macOS 27.3, drivers loaded directly; each new GPU program first under
`MTL_DEBUG_LAYER=1` without an error; no GPU work longer than about 0.2 s, pauses between
frames; Control was not running):

| Check | Result |
|---|---|
| Series | 0001-0034 apply to a fresh 681b4df (`git archive` of `build/kk-release/mesa`) in `build/kk-release/verify34/mesa`, the tree equals `build/kk-release/mesa`, it builds, and its driver passes the new cases |
| `kkdgc` new cases (`demand-grow`, `-pre`, `-hoist`: 16 calls per command buffer, D3D12 index buffer token + DRAW_INDEXED, maxSequenceCount 120,000, count 50 -> 5000 over 9 frames; `demand-jump`, `-pre`: 50, then 20,000 twice) | an occlusion query per call: every frame draws every sequence, except the first 20,000 frame (16 x 4096, overflow logged once), and the next draws all; slowest frame 50 ms (164 ms with `FW_KK_DGC_FUSED=0` under the debug layer) |
| Review cases (`demand-vary`, `-pre`: count 5000, another maxSequenceCount every frame, the last two below 65,536; `demand-geom`: 16 geometry-shader calls of count 50, one by one) | `demand-vary`: only the first frame draws fewer (16 x 4096), the others all (the first version of 0034 gave every new maxSequenceCount a fresh 4096 and dropped sequences every frame); `demand-geom`: image right, about 100 ms a frame (the first version sized such calls at least 1024 per call: 16 x 1024 render pass restarts, about 3 s at 0.18 ms each; not run) |
| All 78 `kkdgc` checks (versions before: `kkdgc-before-0034.c`, `kkdgc-before-review.c`) | pass by default, under `MTL_DEBUG_LAYER=1`, with `FW_KK_DGC_FUSED=0` (also under the debug layer), `FW_KK_DGC_PRE=0`, `FW_KK_DGC_PRE_MAX=100`, `FW_KK_DGC_ICB_POOL_MB=1`, `FINEWINE_KK_LOG=1`, hang diagnostics on (`FW_KK_HANG_TS=watchdog`, also with `FW_KK_DGC_DIAG=1`); `KKDGC_NO_U8=1`: 76 pass; `FW_KK_DGC_DEMAND=0`: 77 (`demand-geom` skips itself there and with `KKDGC_OLD_DRIVER`: 16 x 120,000 render pass restarts) |
| `FW_KK_DGC_ICB=0`, `FW_KK_DGC_ICB_MAX=100`, `FW_KK_DGC_ICB_BUDGET_MB=4` or `8` | the 70 older checks pass (`KKDGC_NO_DEMAND=1` skips the new ones); the new ones drop sequences as designed (16 x 5000 one-by-one draws are above the command-buffer limit), frames under 260 ms |
| `kkprobe`, `kkheap`, `kkheap heap`, `kkalloc` (20,000 draws, 6 frames, 2 pools), `kkdgc_dgcdiag` | pass; `FW_KK_DGC_DIAG=1 FW_KK_HANG_MS=0.001`: the same 22 "FineWine dgc:" lines |

Measured (`KKDGC_ONLY=demand-steady`, 16 calls of maxSequenceCount 120,000 per command buffer,
submit and wait, medians of 20 frames, two runs each; noisy, the GPU clocks down in the pauses):

| Case | 0001-0033 (`libvulkan_kosmickrisp-perf2.dylib`) | 0034 |
|---|---|---|
| ICB memory in use (`FW_KK_DGC_ICB_LOG`) | 173 MB (two slots of 86 MB) | 5-23 MB |
| 300 used per call, batched preprocessing | 5.7-7.9 ms (left to execution: above `FW_KK_DGC_PRE_MAX`) | 2.3-2.8 ms (preprocessed) |
| 300 used, not preprocessed | 6.1-6.9 ms | 5.8-7.4 ms |
| 5000 used | 11-43 ms | 11-32 ms (drawing 80,000 quads dominates) |

The 0001-0033 driver's one-by-one case was not run natively: 16 x 120,000 draws in one command
buffer is several seconds of GPU work.

Driver for the game: `build/kk-release/libvulkan_kosmickrisp-demand.dylib` (0001-0034, signed ad
hoc). The Control prefix was not changed.

**Found on the way, not fixed:**
- An occlusion query that spans a render pass that compute work splits (any call not
  preprocessed, unroll, GS) counts only the last Metal render encoder, before and after 0034
  (`kkdgc` with one query around 16 calls counted one call). Games that read such queries get
  low counts.
- The preprocess buffer size still grows with maxSequenceCount: root tables of about 2.2 KB per
  sequence for layouts with push constants or vertex buffers, so about 230 MB per call at
  Control's maximum, which vkd3d-proton allocates from its scratch memory per call. It may have
  added to the out-of-memory error. Moving the root tables out of the preprocess buffer (sized
  by the demand, in the preprocessing command buffer's memory) would make the requirement small.
- Lone ExecuteIndirect calls are not preprocessed by vkd3d-proton (see above), so they still
  split the render pass.

**Not checked:** Control Resonant. With `FW_KK_DGC_ICB_LOG=1`, "preprocess ... (N used
before): commands" lines show calls that are now preprocessed; "asked for more sequences" warnings
should stop after the first frames; there should be no "one by one" lines.

## Control's vertex cost and vkd3d-proton patch 0010 (2026-12-01)

After 0034 the profile of Control Resonant (debug run of 2026-11-30 23.32) had about 83% of
each slow command buffer in render passes of generated draws, mostly four vertex shaders that
fetch their own vertices from SSBOs (`4c761a411bbd2853` and others: 52 device loads, each in its
own `if (in bounds)`, 53 branches, 26 constant loads; KosmicKrisp scalarizes bounded loads and
vkd3d-proton adds its SSBO offset buffer because `minStorageBufferOffsetAlignment` is 16).

**Measured before changing the compiler.** A Metal-only benchmark compiled the dumped MSL of
`4c761a411bbd2853` and variants of it (MSL 4.0, fast math, the empty fragment shader), with
synthetic in-bounds data, 512k vertices per pass, all variants interleaved in one command
buffer with stage timestamps (M3, macOS 27.3). Vertex-stage time against today's code:

| Variant | Large draws | Small draws |
|---|---|---|
| branch-free loads from a zero address when out of bounds (K1) | +14% | +8% |
| K1 plus vector loads, one check per vector (K2) | +4% | +9% |
| no SSBO offset buffer (K3: alignment 16 -> 4) | +18% | +33% |
| K2 + K3, or `constant` for draw-uniform loads (K4) | +7% to +12% | +15% to +20% |
| no bounds checks at all (upper bound) | -5% | -1% |
| trivial vertex shader | -59% | -69% |

Today's code is the fastest robust form; Apple's compiler handles `if (ok) load else 0` well,
and removing every check gains at most 8%. K1 to K4, K6 (no fragment function: noise) were not
built. The existing `load_global_constant_bounded` (`offset < bound`) is right for the scalar
loads it gets, within the 64-byte uniform-buffer robustness granularity, so it was left too.
Most of the time is fixed per vertex and per draw; fewer vertices and sequences (game settings)
is the lever there. Harness and results: the session's scratchpad `vbench/` (not kept).

**What was built: vkd3d-proton 0010.** vkd3d-proton took each ExecuteIndirect's preprocess buffer
(several MB on KosmicKrisp) from a pool of 1 MB blocks, so nearly every call allocated and
freed memory of its own (63,216 "larger than limit" lines in the run). On KosmicKrisp the pool
now has 32 MB blocks (at most 32 kept, so up to 1 GB can sit idle in the pool, against 128 MB
before). `FW_VKD3D_KK_PREPROCESS_POOL=0` turns it off. A native
measurement of what KosmicKrisp does per such allocation (Metal heap, residency set add, commit,
request, remove, commit, free): 105 us of CPU at 4 MB, 750 us at 32 MB.

**Looked at and dropped: committing the residency set only when it changed.** Metal already
makes `commit` + `requestResidency` on an unchanged set nearly free: 0.2-0.3 us with 200 to
10,000 heaps in the set, against about 100 us after a change. A dirty flag in
`kk_device_make_resources_resident` saved nothing measurable (`kkresid`: submit to idle
119-165 us with it, 161-181 us without, within the noise), so no KosmicKrisp patch was made.

| Test | Result |
|---|---|
| `kkrobust` (new: bounded loads read past each buffer's bound inside a 64 KB allocation: scalar, vec2, scalar-layout vec3, vec4, 64-bit, uniform buffers incl. 64-bit and one component, null descriptor, dynamic SSBO, a loop with subgroup adds, atomics) | 0 unexpected words; identical results with the driver before and after, also under `MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1` |
| `kkresid` (new: memory made and freed between submits, host-visible and device-local, checked word by word; submit timing) | pass, before and after |
| `kkprobe`, `kkheap`, `kkheap heap`, `kkdgc` (`FW_KK_DGC_ICB=1`; `=0` with `KKDGC_NO_DEMAND=1`), `kkalloc` | pass under `MTL_DEBUG_LAYER=1` and without; output the same as before |
| `d3d12-execute-indirect` copy with 20 calls of MaxCommandCount 8192 (18.9 MB preprocess buffers), vkd3d-proton on KosmicKrisp | 20 "larger than limit" lines before, 0 after, 20 with the switch at 0; all checks pass |
| Suite section 6d with a trial runtime holding the new vkd3d-proton | all 14 KosmicKrisp and vkd3d-proton checks pass |

`kkrobust`, `kkresid` and the two Metal cost probes (`rscost.m`, `heapcost.m`) are in
`build/kk-robust/` (`build.sh`).

**Not checked:** Control itself (count of "larger than limit" lines, encoder gaps, fps).

## CI: KosmicKrisp required in release builds (2026-11-30)

**Why.** `build-finewine-full.yml` ran with `KOSMICKRISP=try`, because a virtual machine may not
pass the driver's load test (it creates a Vulkan device, and the driver needs a GPU with Metal 4).
So a runner that could not build or load the driver quietly shipped a build without it.

**What changed.**

- `build-finewine-full.yml` has a `kosmickrisp` input, default `"1"` (required). Release, beta
  and nightly pass nothing, so they get `"1"`. `"try"` and `"0"` are still there for experiments
  (Run workflow by hand). `build-finewine.yml` (app only) is not affected.
- `scripts/build-kosmickrisp.sh` has `KK_LOADTEST=full|light|auto` (default `auto`). `auto` asks
  Metal (a small Objective-C program, queries only) whether any GPU supports
  `MTLGPUFamilyMetal4` and `MTLGPUFamilyApple7`: yes means `full` (the old test, a device is
  created), no means `light`: the driver loads from another folder, exports
  `vk_icdNegotiateLoaderICDInterfaceVersion`, `vk_icdGetInstanceProcAddr` and
  `vk_icdGetPhysicalDeviceProcAddr`, and creates a `VkInstance`; then it lists GPUs and only
  reports when there is none (0 devices with VK_SUCCESS). A load, export or instance failure,
  or an error code from listing the GPUs, still stops the build. The
  mode and the test's output go to `build/kosmickrisp-script-build/loadtest-result`; the
  runtime.json entry is written as before in either mode. `KK_LOADTEST_PRETEND_INCAPABLE=1`
  tries the light path on a Mac that has Metal 4, without touching the GPU. New step:
  `build-kosmickrisp.sh loadtest <dylib>` runs only the load test (`KK_VULKAN_INCLUDE` names the
  Vulkan headers when there is no Mesa source).
- `build/kosmickrisp-deps` (about 50 MB) is cached (restore before the build, save right after
  it, also when later steps fail), keyed on the runner's arch, the toolchain hash, Homebrew's
  LLVM version and Python, and `finewine-sources.lock` + `scripts/build-kosmickrisp.sh`. A
  restored copy is used when its stamp matches; if its links into Homebrew (libzstd, the venv's
  python) lead nowhere, only those are made again. Homebrew's LLVM is not cached (a bottle).
- "Verify the bundle" also checks: the shader overlay (`win32u.so` exports
  `finewine_shader_activity`; `winemac.so` has `FWShaderOverlayPanel` and
  `FWShaderOverlayProgressBar`; winemetal.so, mtld3d.so and MoltenVK name
  `finewine_shader_activity`); with `KOSMICKRISP=1` both runtime.json entries; the
  `vulkan-kosmickrisp` entry has `metalfx: true`; every `patches/kosmickrisp/*.patch` is listed
  in the driver's `SOURCES`; marker strings for 0019, 0025-0029, 0031-0033 (0030 has none);
  and the load test result. The job summary says whether the load test was full or light.
  When a new patch leaves a string in the driver, add it to the MARKERS list in the workflow.

**Checked locally** (on the M3): `full`, `light`, `auto` (chose full) and the pretended
no-Metal-4 path on a copy of the runtime's driver, each under half a second; a non-Vulkan
dylib and a garbage file fail the light test; the Verify step's script against
build/finewine-runtime (it correctly reports that runtime as built without 0030-0032; with
those left out it passes, and fails for a missing runtime.json entry, missing `metalfx` or a
missing result file); actionlint. **Not checked:** a real CI run, the cache round trip, and
the light path on a real VM GPU.

## Decisions on the plan's open questions (user, 2026-11-29)

- **Mesa patches ported from Mach9's fork may be carried** (MIT; LLM-generated upstream of Mach9).
- **Control Resonant is tested in the user's existing prefix**, installed through Steam
  (`CONTROL-Resonant-50748879`).
- **Two app settings:** Vulkan driver, and Direct3D 12 backend (vkd3d-proton only with
  KosmicKrisp).
- **Order:** if the game needs ray tracing or mesh shaders to start, that work comes **after**
  the app settings and packaging.

## Risks

- Direct ICD loading from win32u is designed from reading kk_instance.c; the spike only proved it from a normal shell process. Behaviour inside a Wine/FEX process is unverified until phase 1.
- The three Mach9 commits needed first may be among those that reject on 681b4df (the apply log shows rejects in kk_shader.c, kk_cmd_draw.c, kk_cmd_buffer.c, kk_query_pool.c). Mach9 enables transform feedback and sparse by default while Hadron keeps them experimental; correctness on M1/M2 is the least tested case.
- Mesa main moves fast and the patch set will need rebasing at every pin change. Patches under src/vulkan/wsi are shared Mesa code and add to that cost.
- win32u chains present-scaling info because KosmicKrisp lists KHR_swapchain_maintenance1, while Mesa's Metal WSI reports no scaling support and returns SUBOPTIMAL when sizes differ. With FineWine's emulated display modes this may fail swap-chain creation or cause recreation every frame until the WSI patch lands.
- KosmicKrisp's WSI writes properties on winemac's CAMetalLayer; interaction with FineWine's winemac patches (rounded windows, full-screen Space, HUD, upscaling switch) is untested.
- The DXGI client is about 1,200 lines of new code on every D3D12 frame's path; full-screen transitions, resize with queued presents and release in full-screen are the usual bug sources.
- Present pacing: Mach9 measured 30 fps at frame latency 1 before its latency commits. If those do not carry over cleanly to our pin, waitable-swap-chain games run at a fraction of refresh rate.
- Control Resonant's requirements beyond binding tier 3 and shader model 6.5 are unknown. Mesh shaders, DXR or feature level 12_1/12_2 are missing upstream and in Mach9; only MacLauncher's fork claims them, as 657 script modules on another pin with software ray tracing (self-reported, not checked).
- vkd3d-proton as ARM64X with our llvm-mingw has not been compiled here; Mach9 ships that build with the same toolchain family.
- WINEDLLPATH is prefix-wide: every 64-bit process in the prefix, launchers included, gets vkd3d-proton. 32-bit processes keep Wine's vkd3d on KosmicKrisp, a pair nobody has exercised.
- Silent fallback to MoltenVK is wrong when vkd3d-proton is also on the path (device creation would fail there). The app decides both from one condition, but hand-set variables outside the app can still produce that pair.
- First-run shader compilation may be very slow (MacProton reports about 27 minutes for 24,000 pipelines in one game); caches are invalidated by every Mesa or vkd3d-proton update.
- 64-bit atomics in the Mach9 patches are lock-based emulation with recorded stalls; performance in heavy workloads is unmeasured.
- Ray tracing on KosmicKrisp hinges on unverified Metal 4 / MSL behaviour (structure from a resource id read out of a buffer). If that fails, the design of acceleration structures and ray queries changes. The 3-5 month figure is an estimate.
- DLSS and MetalFX upscaling do nothing for Vulkan/D3D12 under KosmicKrisp until phase 8; a hand-set FINEWINE_DLSS=1 before then likely crashes the driver on the null pipeline layout (unverified).
- The macOS 15 fallback cannot be tested on this Mac (macOS 27.3); it rests on the dylib really carrying minos 26.0.
- Third-party patch files and apply logs sit in the session scratchpad, which a reboot can clear; copy what is needed before phase 2.
- patches/runtime contains leftover 0094-*.patch.head and .patch.new files from other work, and finewine-sources.lock is already modified in the working tree; nothing here commits either.

## Where to pick up

- The reference patch files are already copied to `build/kosmickrisp-reference/`.
- Write runtime patch 0095 against /Users/stoicswe/Github/Endfield_FineWine/build/finewine-runtime-src/dlls/win32u/vulkan.c (lines 3171-3193 and the instance-creation path near 643) and dlls/winemac.drv/vulkan.c:115.
- Add the driverName line to /Users/stoicswe/Github/Endfield_FineWine/tests/runtime/vulkan-device.c and the KosmicKrisp section to /Users/stoicswe/Github/Endfield_FineWine/scripts/test-finewine-runtime.sh.
- Build into a trial runtime directory (not build/finewine-runtime) and run the device, fallback and window tests with FINEWINE_VULKAN_DRIVER=kosmickrisp and FINEWINE_VULKAN_DRIVER_PATH=/Users/stoicswe/Github/Endfield_FineWine/build/kosmickrisp-out/lib/libvulkan_kosmickrisp.dylib, as ARM64 and x64.
- Record the phase 1 go/no-go, plus whether Wine's vkd3d and DXVK D3D9 survive on KosmicKrisp.
- The plan was not given its final critique pass (the run was stopped); review phase 1 against the source before starting.

## Also unfinished from the night before (Call of Duty: Infinite Warfare)

- `build/finewine-runtime` was half-installed then; the full chain was run again on 2026-11-30
  (release build above), so it is complete now. `/Applications/FineWine.app` is the build with patch 0094.
- Not yet built: the `FINEWINE_STEAM_OVERLAY=0` switch in the Steam bridge and the context
  trace in ntdll (both edited in source, see page 36). The Infinite Warfare prefix already has
  the variable set.

## Streamline DLSS: the "Let Streamline load FineWine's DLSS" prefix setting (2026-11-30)

Games that reach DLSS through NVIDIA's Streamline (Control Resonant; also Arknights: Endfield)
pass every adapter / NvAPI / LUID / HWS gate on FineWine (`tests/runtime/streamline-gates.c`).
What stopped them is the NGX loader inside `sl.common`: for `C:\windows\system32\nvngx.dll` it
calls `CryptQueryObject(CERT_QUERY_OBJECT_FILE, CERT_QUERY_CONTENT_FLAG_PKCS7_SIGNED_EMBED,
CERT_QUERY_FORMAT_FLAG_BINARY)` and, only if that finds an embedded signature,
`WinVerifyTrust(WINTRUST_ACTION_GENERIC_VERIFY_V2, WTD_STATEACTION_VERIFY then CLOSE)`. No signer
name is read between or after the two calls (traced with `+wintrust,+crypt`). FineWine's
`nvngx.dll` (DXMT's DLSS-to-MetalFX shim) was unsigned, so `CryptQueryObject` failed with
`CRYPT_E_NO_MATCH` ("failed to load NGXCore: -2146885623") before `WinVerifyTrust` was ever called,
and Streamline dropped `sl.dlss` / `sl.dlss_g`.

A first version turned `WinVerifyTrust`'s no-signature result into success; it had no effect,
because the loader stops at `CryptQueryObject`. The working design:

- `scripts/build-dxmt.sh install` signs `nvngx.dll` with osslsigncode and a key made for that one
  build and deleted straight after (no key is kept or committed; `BREW_OSSLSIGNCODE_MAJOR` in
  `finewine-sources.lock`; CI installs osslsigncode).
- Wine does not check who signed a file, only the signature and the digest of the file's bytes,
  so a signed shim alone would load in every prefix. Runtime patch `0099` (wintrust,
  `WINTRUST_GetSignedMsgFromPEFile`, which both `CryptQueryObject` and `WinVerifyTrust` go
  through) treats a Wine built-in's signature as absent unless `FINEWINE_TRUST_FINEWINE_NVNGX=1`
  and the file actually opened (judged by its handle) is `C:\windows\system32\nvngx.dll`. A Wine
  built-in is judged by the loader's own rule ("Wine builtin DLL" and its NUL at offset 0x40); for
  such a file Wine runs the runtime's own built-in rather than the file's code. Files that are
  not Wine built-ins are not touched in any prefix. Nothing is forced to success: the signature
  is checked as usual, so a changed file fails its digest.
- App setting `PrefixSettings.trustFineWineNVNGX` ("Let Streamline load FineWine's DLSS"), off by
  default, shown under "Report an NVIDIA GPU", greyed out unless the runtime has the
  `trustFineWineNVNGX` capability and DLSS. When on (and DLSS-through-MetalFX is on) the launch
  environment gets `FINEWINE_TRUST_FINEWINE_NVNGX=1`.
- DXMT patch `0017` (nvngx shim) also reports `FrameInterpolation.Available` beside
  `FrameGeneration.Available`. Not required in the end: DLSS-G was reported supported with the
  shim from before it too; it is kept so both names agree.

Existing prefixes get the signed `nvngx.dll` in system32 when Wine updates them for the new
runtime (`wineboot --update`, which Wine runs on its own when the runtime's `wine.inf` changes,
or "Update prefix" in the app).

Verified without the game, in a trial runtime (an APFS copy) with the new `wintrust.dll` and the
signed shim from `build-dxmt.sh install`:

- `tests/runtime/wintrust-finewine-nvngx.c` (Streamline's two calls): variable unset -> the system
  `nvngx.dll` shows no signature (`0x800b0100`); variable `1` -> found and trusted (`0`). In both
  runs the same bytes at another path, and a handle to that copy passed with the system path,
  show no signature; a changed shim at the system path fails its digest (`0x80096010`) when opted
  in; a signed non-built-in file is untouched. With an unpatched `wintrust.dll` the same test
  fails (the signed shim is trusted everywhere), so the gate is what makes the checkbox real.
- The `slhost` harness (Control Resonant's own Streamline 2.12 DLLs, copied read-only into a
  throwaway prefix; D3D12 on KosmicKrisp): variable unset -> "failed to load NGXCore", DLSS and
  DLSS-G `loaded=0 supported=32`, as before; variable `1` -> "NGX loaded", `slIsFeatureSupported`
  returns `eOk` for DLSS and DLSS-G (Reflex and PCL `eOk` as before). DLSS-RR stays unsupported
  (the shim has no ray reconstruction). No DLSS evaluate was run, and nothing was tried with the
  game itself.

## Mesa's shader cache per prefix (2026-12-16)

KosmicKrisp patch 0044 keeps each shader's NIR and MSL work in Mesa's disk cache. The app set
no location, so every prefix shared `~/.cache/mesa_shader_cache` at Mesa's default 1 GB limit.
Silver Palace (Unreal Engine, Direct3D 12 through vkd3d-proton) filled it alone: 36,174 of its
36,283 entries had been written that day, so each start lost shaders to Mesa's eviction and the
next start compiled them again.

The launch planner now sets, for every program on KosmicKrisp:

- `MESA_SHADER_CACHE_DIR` = `<prefix>/.finewine-mesa-cache` (`ShaderCaches.mesaDirectory`). Mesa
  makes the folder and its own `mesa_shader_cache` folder in it.
- `MESA_SHADER_CACHE_MAX_SIZE` = `8G` (`LaunchPlanner.mesaCacheSize`). Mesa only takes the space
  it uses.

Both are set before the settings and the program's variables, so the user's own win.
`MESA_SHADER_CACHE_MAX_SIZE` is listed in Known Variables (Sound and Other) for games that need
more. The folder shows in the prefix's shader caches as "KosmicKrisp shader cache"
(`ShaderCaches.Kind.kosmicKrispShaders`) and is cleared with them. The old shared folder is left
alone: nothing uses it any more for FineWine's programs, and it can be deleted by hand.
Tests: VulkanDriverTests (KosmicKrisp environment), UnrealEngineConfigTests (cache kinds).
