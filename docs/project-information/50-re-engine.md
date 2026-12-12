# 50 — RE Engine games on KosmicKrisp + vkd3d-proton

**Built 2026-12-07 and installed in /Applications/FineWine.app. Verified with PRAGMATA (Steam
3357650): it runs past the old crash point, and the user saw it running. Other RE Engine games
are untested (none installed here).**

> [!NOTE]
> **Status (2026-12-10):** committed: vkd3d-proton 0013/0014 in `00d2c46`, the emulated-TLS
> build in `f435d58`, KosmicKrisp 0048 in `c16f694` (all 2026-12-07). The vkd3d-proton pin named
> in the research section (71cae09) moved to `91320c7` in `3bc19e6` (2026-12-07); the 0013/0014
> patches are in `patches/vkd3d-proton` against that pin. No other RE Engine game is recorded as
> tried since.

Pieces:

| Piece | Where |
|---|---|
| Transient buffer aliasing kept off without tiled resources tier 2 | `patches/vkd3d-proton/0013-vkd3d-re-engine-keeps-transient-buffer-aliasing-off-without-tiled-resources.patch` |
| Pipelines Metal cannot build with indirect command buffer support are built without it | `patches/kosmickrisp/0048-kk-render-pipelines-metal-cannot-build-for-icbs-are-built-without.patch` (any game) |
| Shader translation without x18 traps (`-femulated-tls`) | `scripts/build-vkd3d-proton.sh` (any D3D12 game) |
| Reserved resources as committed ones without tiled resources (buffers, 3D and 2D) | `patches/vkd3d-proton/0014-vkd3d-without-tiled-resources-every-reserved-resource-is-a-committed-one.patch` (checked with a test program, `build/pragmata-fix/reserved.c`; no game with reserved resources tried) |

## The crash

PRAGMATA stopped about 20 s after start. What the player saw was Wine's crash dialog for
`CrashReport.exe` (0xe0434352, a CLR exception). That's RE Engine's crash reporter, a .NET WPF
program that itself fails under Wine; it is a symptom, not the cause. The cause was an access
violation on the render thread: a hash lookup reading through a NULL bucket array.

The table it reads is RE Engine's per-frame **transient buffer alias table** (renderer device
+8). Buffers created with the engine's transient flag (bit 29 of its own buffer flags) are
translated through it before `CopyBufferRegion`. On KosmicKrisp the table was enabled each
frame but never had an entry, so the first copy into a transient buffer crashed.

## Why only here

The engine's buffer-creation function decides like this (dev = the renderer device; "caps" =
its 64-bit capability mask):

- caps bit 32 off: the transient flag is stripped and the buffer is an ordinary one;
- caps bit 32 on and caps bit 11 on: transient buffers become **reserved (tiled) resources**
  and are registered for per-frame aliasing;
- caps bit 32 on and caps bit 11 off: the flag stays, but nothing registers the buffer.

Bit 32 comes from a setting alone, with no GPU check. Bit 11 is set only when
`TiledResourcesTier >= 2`. On Windows, feature level 12_0 guarantees tier 2, so the third case
never happens there; on Linux every GPU vkd3d-proton runs on has it too. KosmicKrisp has no
sparse binding, so vkd3d-proton reports tier 0, and our vkd3d-proton patch 0011 still reports
12_0, which RE Engine requires. That combination is the third case.

Faking tiled support is not an option: the engine would then create sparse Vulkan resources
KosmicKrisp cannot back.

## The fix

vkd3d-proton (patch 0013), right after it works out the device's capabilities, when
`TiledResourcesTier < 2` and the program is RE Engine (vkd3d-proton's own application
database, or `re_chunk_000.pak` next to the executable): it makes the engine take its own
"aliasing off" path. The conditional jump that skips `caps |= 1 << 32` becomes
unconditional, a one-byte change (`74` → `EB`).

The jump is found by its shape, not by an address, so other builds and other games with the
same engine code are covered:

```nasm
or  qword [reg+caps], 0x8000     ; up to 80 bytes before, same caps offset
je  past                         ; <- patched to jmp
mov reg, [...]
mov r64, 0x100000000
or  [reg+caps], r64              ; past = right after this
```

Only a single match is patched, and only once per process. With no match or with several,
nothing changes and vkd3d-proton logs a warning ("… places look like its aliasing switch;
nothing changed"). With a match it logs `RE Engine without tiled resources tier 2: transient
buffer aliasing kept off (<address>)`. `FW_VKD3D_RE_ENGINE_ALIASING_FIX=0` turns it off.

The game creates its D3D12 device before the engine reads the setting, so device creation is
early enough (checked: the log line comes before the first frame, and the game runs).

**The byte goes back at the first Present** (log: `RE Engine renderer set up; its code is as it
was again`). PRAGMATA is protected against changes to its code: with the byte left changed, it
called a corrupted function pointer about five minutes in, while compiling shaders (exit code
29 = 0xc000001d, an illegal instruction; the target was each time a different address inside a
`lea rax,[rip+…]; mov [rcx+…],rax` function-table setup sequence, landing exactly on a
`0f 0b` (ud2) byte pair: a tamper response, not a translation bug). The jump only matters while
the renderer device is set up, which is over by the first frame. If a game ever sets up its
renderer device again later in a session, the aliasing crash could come back; not seen.

## How it was found (techniques worth keeping)

- `winedbg` attach faults on this ARM64 setup. Instead: a small x64 ReadProcessMemory tool and
  an injected x64 DLL (VEH + `int3` on chosen instructions, emulating the replaced
  instruction), started with `CreateRemoteThread(LoadLibraryA)`. Sources are kept in
  `build/pragmata-fix/` (git-ignored): `probe.c`, `inject.c`, `fix2.c` (the first workaround,
  "empty table = disabled"), `caps.c` (dumps what a D3D12 implementation reports),
  `dumpmem.c` (dumps the game's decrypted memory).
- PRAGMATA's strings and vtables are encrypted in the file and decrypted at run time. Its
  settings keys are UTF-16 in the decrypted data; dump memory while it runs to read them.
- Comparing `caps.c` under CrossOver's D3DMetal and under FineWine (KosmicKrisp): D3DMetal
  reports an "AMD Compatibility Mode" adapter (1002:66af), TiledResourcesTier 2, feature
  level 12_2 and no tight-alignment feature. KosmicKrisp reports Apple (106b:0000), tier 0,
  12_0 and tight alignment. The tiled tier was the difference that mattered; reporting AMD's
  ids did not change anything.
- Wine's crash dialog: turn it off during test runs
  (`HKCU\Software\Wine\WineDbg` `ShowCrashDialog`=0) and remove the value afterwards.

## First-time shader compilation (2026-12-07)

A fresh prefix runs RE Engine's shader step on first start; earlier tests had skipped it with a
filled cache. Two problems showed there, both general:

- **Slow:** a 5 s `sample` showed the five pipeline-creating threads ~90% in `_sigtramp`, called
  from dxil-spirv's `allocate_in_thread`/`free_in_thread`. That's the thread_local-through-x18
  trap already measured with Death Stranding 2 (macOS zeroes x18, Wine emulates each read).
  The emulated-TLS build had stayed a test build; `build-vkd3d-proton.sh` now builds with it
  and refuses a d3d12core.dll with more than 8 x18 reads (56 before, 4 now, all in libc++abi's
  exception path). After it, those threads no longer trap at all. One thread in Denuvo's code
  still faults all the time (~130k faults/s for the process); that is the game's own.
- **"Fatal D3D error (6, E_OUTOFMEMORY, 0x8007000e)":** not memory. Metal's compiler failed
  twelve fragment shaders (~160 samples each) with "AGX: second-level indirections not handled
  in EI uniform ABI" / "Internal error during function compilation", but only because KosmicKrisp
  builds every render pipeline with indirect command buffer support (patch 0031, for
  ExecuteIndirect). Reproduced offline with MTL4Compiler on a recorded library
  (`.finewine-shader-recipes/libs/<hash>.msl.z`: a JSON line, then zlib; strip a trailing NUL):
  fails with the support on, builds with it off. KK patch 0048 builds such a pipeline again
  without the support and sends that shader's generated draws down the direct path.
  macOS's crash report after the dialog (libdispatch "Invalid workloop owner") is the
  process tearing down, not a separate bug.

## Reserved resources without tiled resources (patch 0014)

A general fix, not only for RE Engine. vkd3d-proton made a reserved 2D texture a committed one
when the format could not be sparse, but reserved **buffers and 3D textures always became
sparse Vulkan resources**. On KosmicKrisp (no sparse binding) that is invalid Vulkan use. Monster
Hunter Wilds creates reserved resources (vkd3d-proton issues #2181, #2333; Proton #8206). With
TiledResourcesTier 0, every reserved resource is now a committed, fully resident one. Tile
mapping calls on it are ignored (UpdateTileMappings already did this; CopyTileMappings now does
too), and the non-sparse tiling description also covers 3D textures (D3D12's standard 64 KB 3D
tile shapes). A game that reserves a huge virtual range gets that much real memory (see
vkd3d-proton #3425); if it does not fit, creation fails, as it would on a Windows tier-0 device.

## What else is known about RE Engine outside Windows (research, 2026-12-07)

Collected from vkd3d-proton master (16ff748), Proton, DXVK, REFramework and forums; items
marked *hearsay* are single user reports.

- **Start-up gate:** "RE ENGINE - Aborted: Unsupported graphics card … not supported
  AtomicInt64OnDescriptorHeapResourceSupported" (MH Wilds, RE Requiem, DD2, MH Stories 3). The
  feature is `D3D12_OPTIONS11`; vkd3d-proton reports it with `shaderBufferInt64Atomics` and
  `minStorageBufferOffsetAlignment <= 16`. **KosmicKrisp reports it (checked with `caps.c`).**
  PRAGMATA's dialog seen during this work came from Wine's own vkd3d (the MoltenVK choice), not
  from this gate.
- **Wine detection:** RE Engine looks for `wine_get_version` and then hides ray tracing, path
  tracing and ray reconstruction. `/WineDetectionEnabled:False` (after the exe) turns that off.
  FineWine leaves detection on: KosmicKrisp has no ray tracing anyway. *Hearsay:* PRAGMATA
  showed "GPU Unsupported" only with the switch set (Proton #9677).
- **vkd3d-proton's RE Engine profiles** (`vkd3d_proton_app_workarounds.json` upstream) are all
  shader quirks: `FORCE_TGSM_BARRIERS` on `CS_InstancingCompaction` (RE2/3/4/7/8, SF6, MH Rise),
  `FORCE_SUBGROUP_SIZE_1` on two FidelityFX CACAO hashes (RE2/4/7), `FORCE_MIN16_AS_32BIT` (RE4),
  `DESCRIPTOR_HEAP_ROBUSTNESS` (MH Wilds, DD2), `CLAMP_WAVE_SIZE_TO_THREAD_GROUP32` +
  `ENABLE_FAIR_SCHEDULING` on `PersistentClusterCulling` shaders (PRAGMATA, RE Requiem, MH
  Stories 3, default RE Engine). PRAGMATA's `ASSUMES_STRICT_BYTE_ADDRESS_WRAP` already takes the
  safe path on KosmicKrisp (unknown driver id). Our pin (71cae09) already logs "Detected RE
  Engine" and applies these.
- **If an RE Engine game hangs on a loading screen:** the persistent cluster-culling compute
  shaders spin-wait and assume workgroups make forward progress. Mesa MR 41562 fixed this for
  Adreno ("PRAGMATA hangs in the loading screen"). That's the first lead on Apple GPUs. vkd3d-proton marks these shaders
  for fair scheduling, but whether KosmicKrisp does anything with that hint is unknown.
- **HDR (and likely DLSS/RT menus) need AGS or NVAPI present:** Proton 8.0-5 made HDR available
  in RE2, RE3, RE7, Village and DMC5 by enabling dxvk-nvapi and amdags.
- **D3D11 path** for older titles: `config.ini` `[Render]` `Capability=DirectX11` and
  `TargetPlatform=DirectX11` (RE2, RE3, DMC5). DXVK gives `re2.exe`/`re3.exe`/`DevilMayCry5.exe`
  `d3d11.relaxedBarriers`.
- **Start-up hang unbrick** (*hearsay*): delete `config.ini`, `shader.cache2` or `_storage_`.
- **Apple:** CrossOver 25.0 (D3DMetal 2.1) named SF6 and DD2. MH Wilds runs on CrossOver 26.3
  (REFramework #1843). *Hearsay:* RE Requiem crashes on M1/M2 but runs on M3+ under CrossOver 26.
  Native Mac ports exist for RE Village, RE7, RE2 and RE4.
