# Hardware specs & real-world performance

What frame rates, temperatures and memory use to expect from Arknights: Endfield on the **patched CrossOver** (x86_64 Wine under Rosetta 2), by Mac tier, and what to change when it stutters. The numbers are from the project's test machines; your results will vary.

> [!NOTE]
> These measurements are for the patched CrossOver, not the standalone **FineWine** app. For FineWine's own performance work see [22-performance.md](project-information/22-performance.md) and [29-performance-analysis.md](project-information/29-performance-analysis.md).

**Tested machines:**

| Machine | Chip | Memory | Software |
|---|---|---|---|
| MacBook Pro | M4 Pro, 12-core CPU (8P + 4E) | 24 GB | macOS 27.0, CrossOver 26.2.0 / 26.3.0 |
| M3 Mac | M3 | — | macOS 26.5 |
| MacBook Pro 14" (Mac15,3), [measured below](#base-m3--8-core-macs-measured) | M3, 8-core CPU (4P + 4E), 10-core GPU | 24 GB | macOS 27.2, CrossOver 26.3 + GPTK 4 |

## Frame rate & quality settings

> [!TIP]
> **Optimal DX11 setup:** **DXMT (`CX_GRAPHICS_BACKEND=dxmt`) + `-force-d3d11`**. DXMT doesn't use the D3DMetal/GPTK payload, so GPTK4 is not required for this path. TAAU is the recommended first upscaler on stock DXMT; DLSS upscaling works through MetalFX when DXMT includes the [NGX resource-parameter fix](technical.md#dlss-under-dxmt-stock-and-patched-builds).

| Mac tier | Configuration | Expected FPS |
|---|---|---|
| M4 Pro / M3 Pro / M4 Max (24 GB+) | **Max settings**, DXMT + `-force-d3d11` + TAAU | **~120 FPS** (occasional minor stutters) |
| M4 Pro / M3 Pro (D3DMetal fallback) | Medium, 100% render scale, D3DMetal | ~60 FPS |
| **M3 (base, 8-core)**, 14" MBP, 24 GB | Custom; D3DMetal or DXMT, **cap at 60 FPS**, 1080p-class | ~45–60 FPS (GPU-bound above ~1440p) |
| Base M1 / M2 / M3 / M4 (16 GB) | Medium / Low, DXMT + `-force-d3d11` + TAAU | ~45–60 FPS |
| MacBook Air (any chip) | **Not recommended** ([see below](#macbook-air-not-recommended)) | — |

> [!WARNING]
> **CrossOver 26.3's bundled DXMT 0.80 needs an NGX fix for DLSS.** Use **TAAU** or **AMD FSR3** on that build. With the fix proposed in [3Shain/dxmt#235](https://github.com/3Shain/dxmt/pull/235), Endfield can use DLSS upscaling via MetalFX. The FineWine Patcher keeps the source CrossOver's DXMT, so it does not install this fix.

> [!IMPORTANT]
> **GPTK4 upgrades the separate D3DMetal backend.** DXMT doesn't load it, so don't expect it to change DXMT frame rates or shader translation.

For tuning on 16 GB machines, see [14 — Performance on 16 GB Macs](14-performance-on-16gb-macs.md).

## Base M3 / 8-core Macs (measured)

> **Measured on:** MacBook Pro 14" (Mac15,3), Apple **M3**, **8-core CPU (4P + 4E)**, 10-core GPU, **24 GB** unified memory, macOS 27.2, patched CrossOver 26.3 with **GPTK 4 (D3DMetal backend)**, 2026-10-16. The game rendered at **2560×1600**, Custom quality, Volumetric Fog/Cloud high: the *harder* end of what this chip will be asked to do.

The base M3 behaves differently from the M4 Pro. On the M4 Pro the GPU has headroom and the Unity main thread is the bottleneck. On the 8-core M3 the **GPU becomes a co-bottleneck** above roughly 1440p, *on top of* the CPU and memory limits. Expect the brief freezes described below to be visible at high resolution even when the game is otherwise playable.

| Metric (observed in play) | Value |
|---|---|
| GPU utilisation (`ioreg` "Device Utilization %") | **67–99 %** |
| GPU memory in use | ~6.2 GB |
| `Endfield.exe` physical footprint | **~11.8 GB** |
| Free memory / compressor | **~32–151 MB free**, **~9.3 GB** compressed |
| Page-ins | ~1,300/s sustained |
| Load average | **13–16** on 8 cores |
| Game CPU (`ps`) | 265–352 % |
| `MTLCompilerService` | **126–218 % CPU, continuous** |

### What the brief freezes are

Two effects stack on the 8-core M3:

1. **Pipeline-compilation stutter.** A `sample` of the game during play is dominated by `MTLCompiler` and `AGXMetal`, and `MTLCompilerService` uses one to two cores for the whole session. Each first-seen shader or pipeline is compiled synchronously, so the frame stalls until it lands. The game's own PSO warm-up (`HGPsoRecordManager` … `enablePsoWarmup:1`) helps but doesn't eliminate it, and a compressed or paged-out shader cache under memory pressure brings it back.
2. **Memory-reclaim stalls.** With under ~150 MB free and ~9 GB in the compressor, macOS is continuously compressing, decompressing and paging in; that work lands as micro-stalls. This is the milder cousin of the permanent *memory-pressure freeze* in [14 — Performance on 16 GB Macs](14-performance-on-16gb-macs.md#the-memory-pressure-freeze).

### What helps, in order of impact

1. **Cap the frame rate.** Set **60 FPS** in game. With the D3DMetal backend you can also set **`D3DM_MAX_FPS=60`** (`UPDATE=1 MAX_FPS=60 ./scripts/create-bottle.sh`, or the Patcher's **Tools → Bottle Settings…** → *D3DMetal FPS Cap*). At 67–99 % GPU utilisation a capped frame loop paces far more evenly than an uncapped one, and it lowers sustained heat and memory-bandwidth contention.
2. **Lower the render load.** Drop to a **1080p-class resolution** (or ~70–80 % render scale) and lower **Texture Quality**: resolution and AA are GPU work, and textures are the main *memory* lever. **Volumetric Fog and Volumetric Cloud** are the most expensive GPU effects here; set them low or off.
3. **Prefer DXMT for memory headroom.** On DXMT the game uses roughly **half the RAM** of the D3DMetal path, which directly relieves the compressor and page-in pressure. Stock DXMT in CrossOver 26.3 still needs **TAAU** or **AMD FSR3** (DLSS is broken until the [NGX resource-parameter fix](technical.md#dlss-under-dxmt-stock-and-patched-builds)), so DXMT trades DLSS for memory. GPTK4 does not affect the DXMT path.
4. **Close background apps.** On this 24 GB machine the launcher's own `Games.exe` (~1 GB) and `PlatformProcess.exe` (~1.16 GB) stayed resident alongside Discord, Apple Music, LM Studio and Safari. Every gigabyte another app holds is a gigabyte the compressor has to juggle; quitting everything you aren't using is the most effective zero-risk step.
5. **Watch for the permanent freeze.** As in [14](14-performance-on-16gb-macs.md#the-memory-pressure-freeze): if swap climbs to several GB with free memory near zero and the picture freezes *while the sound keeps playing*, it won't recover. Force-quit `Endfield.exe` (progress is saved server-side) and relaunch.

### Diagnosing it live

These tell a shader-compile hitch from a memory-reclaim hitch on your own machine:

```bash
sysctl vm.swapusage                                   # swap used
memory_pressure | tail -1                             # system-wide free %
ioreg -r -d 1 -w 0 -c IOAccelerator \
  | grep -oE '"(Device Utilization %|In use system memory)"=[0-9]+'   # GPU busy / VRAM
ps -M -p "$(pgrep -f 'Endfield[.]exe' | head -1)"     # per-thread CPU of the game
sample "$(pgrep -f 'Endfield[.]exe' | head -1)" 5 1   # 5 s of call stacks (look for MTLCompiler / AGXMetal)
```

For real-time FPS, frame timing and Metal memory on screen, turn on Apple's **Metal Performance HUD**:

- **Patcher:** **Tools → Metal HUD…**
- **Script:** `UPDATE=1 METAL_HUD=1 ./scripts/create-bottle.sh` for an existing bottle (`METAL_HUD=1` alone only applies when the script creates the bottle).

Restart the bottle after toggling it.

## Thermal & CPU behaviour

- **CPU utilisation:** expect the CPU to be **maxed out**. Rosetta 2's x86_64 translation overhead plus the Unity IL2CPP main render thread keeps at least one core at ~100 % sustained.
- **Temperatures:** expect the chip to reach **~90 °C** under sustained play on actively cooled machines. That's normal for this workload; Apple Silicon chips are designed to run up to 100–105 °C before hard throttling.
- **Swap pressure:** gameplay performance is dictated mostly by **CPU single-core strength and RAM capacity / bandwidth**, not the GPU. Unified memory means GPU allocations (5–6 GB) and system RAM share one pool. Even an M4 Pro sees significant swap pressure under sustained play. **Quit background apps** (browsers, Discord, other heavy apps) before launching.

## MacBook Air: not recommended

MacBook Airs have **no fan**. Sustained CPU translation under Rosetta generates continuous heat, and the machine thermal-throttles into heavy stuttering, freezes and stalls very quickly. **Use an actively cooled Mac** (MacBook Pro, Mac Studio, Mac mini) for this workload.

## Bottleneck summary

Gameplay performance is overwhelmingly **CPU and RAM bound**, not GPU bound:

1. **Rosetta 2 translation overhead:** every x86_64 instruction block is translated to ARM64 at runtime, and tpshell's VMProtect obfuscation greatly increases the number of unique blocks that must be translated.
2. **Unity IL2CPP single-threaded render dispatch:** the game's main thread is extremely hot.
3. **Unified memory pressure:** 5–6 GB of GPU allocations compete directly with the OS and the game for the same physical RAM.

## Tips to improve performance

- Close browsers, Discord and other heavy background apps before launching.
- Run DirectX 11: choose **Launch with DirectX 11** in the Gryphline launcher (it passes `-force-d3d11`). Vulkan is also supported.
- Set the in-game resolution to **1080p**, or use the **70–80 % render scale** slider, to reduce GPU memory pressure if you see stutters.
- Keep **MSync** on in the bottle settings (`create-bottle.sh` and Automated Setup turn it on by default).

## See also

- [14-performance-on-16gb-macs.md](14-performance-on-16gb-macs.md): measured numbers and settings for 16 GB Macs.
- [graphics-performance.md](graphics-performance.md): choosing a backend and renderer, and GPTK4.
- [technical.md](technical.md): why DXMT + `-force-d3d11` is the recommended path.
- [troubleshooting.md](troubleshooting.md): white screens, freezes and other failures.
