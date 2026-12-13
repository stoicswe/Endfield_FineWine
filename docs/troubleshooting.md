# Troubleshooting

Common failures when running Arknights: Endfield through the **patched CrossOver** (the FineWine Patcher path), and what to do about them. Each entry starts with the symptom; the links lead into the engineering notes for the detail.

> [!NOTE]
> This page does not cover the standalone **FineWine** app, which has its own runtime and settings.

To capture logs for a bug report, see [Debug logging](installation.md#debug-logging). For anything not listed here, capture a failure log with [`scripts/01-capture-failure.sh`](../scripts/01-capture-failure.sh) and open an issue.

## Setup & deployment

### "CrossOver.app is version X, expected 26.3"

The swap needs a matching Wine ABI. Install CrossOver 26.3.

### "CrossOver_Endfield_Patch is damaged and can't be opened" (over and over), or binaries killed with exit 137

The patched bundle's signature seal is missing or broken.

1. Click **Cancel** (not *Move to Trash*).
2. Re-run `./scripts/swap-into-crossover.sh`, which re-seals it. An old copy macOS won't let it delete is moved to the Trash.
3. If you edited files inside the patched app by hand, re-seal it yourself:

   ```bash
   codesign --force --sign - --preserve-metadata=entitlements /Applications/CrossOver_Endfield_Patch.app
   ```

Details: [05-swapping-into-crossover.md → Verified recipe](project-information/05-swapping-into-crossover.md#verified-recipe-2026-09-crossover-2630--macos-270--m4).

### ACE "driver error 13" comes back

The patched `ntdll.so` / `ntoskrnl.exe` aren't loading. Check the swap paths, and that you launched the *patched* app.

### Clicking a bottle's program (or an old `Arknights Endfield.app`) opens the *stock* CrossOver

CrossOver bakes the creating app's bundle identifier into every program stub it generates, so anything created before patching stays bound to the stock app.

1. Quit both apps.
2. Delete the stubs under `~/Applications/CrossOver/…`.
3. Create the bottle and install the launcher **from `CrossOver_Endfield_Patch.app`**. The Patcher's **Automated Setup…** does this.

### Program stubs reported as damaged

Start programs from the CrossOver window, not from the per-program app stubs CrossOver creates in `~/Applications/CrossOver/` (also what Spotlight and Launchpad find). Those stubs' signatures don't verify (`codesign`: "code has no resources but signature indicates they must be present"), so macOS can report them as damaged.

### A Windows program in the patched CrossOver returns `11`, with only two `msync:` lines in the error dialog

Those two lines are normal wineserver startup output (they appear on successful runs too); the dialog has cut off the useful part. Status `11` is what macOS reports for a process killed by `SIGSEGV`, so this is a Wine-side crash, not an installer error.

Run the same program through the patched app's `wine` from Terminal to see the real error:

```bash
CXR="/Applications/CrossOver_Endfield_Patch.app/Contents/SharedSupport/CrossOver"
"$CXR/bin/wine" --bottle "Arknights Endfield" --wait-children --debugmsg err+all -- ~/Downloads/GRYPHLINK_*.exe
```

In a report, include:

- your macOS version;
- the exact CrossOver build: `defaults read /Applications/CrossOver.app/Contents/Info.plist CFBundleVersion` (point builds that all say `26.3` can ship different Wine modules);
- whether the previous FineWine Patcher release worked.

### GRYPHLINK isn't listed in the bottle (CrossOver shows only "Uninstall GRYPHLINK")

The launcher's shortcuts weren't registered with CrossOver's menus (seen after installing the launcher from the command line). Re-register them, then reopen the bottle's page:

```bash
/Applications/CrossOver_Endfield_Patch.app/Contents/SharedSupport/CrossOver/bin/cxmenu --bottle "Arknights Endfield" --install
```

## Launcher and start-up

### The Gryphline launcher opens and immediately closes when started with the bottle's *Start* button

The launcher's Chromium/QtWebEngine renderer (`QtWebEngineProcess.exe`) crashes on that GUI path. It's unrelated to the ACE fixes, and **no bottle setting fixes it**: MSync off, High Resolution off, other graphics backends, GPU flags and `--single-process` were all tested and still crash.

It **does** stay up when started through `wine --cx-app`: run `Launcher.exe` that way instead (command in [installation.md §5](installation.md#5-run-the-game); details in [15-launcher-qtwebengine-crash.md](project-information/15-launcher-qtwebengine-crash.md)). Starting the game directly with `scripts/launch-endfield.sh`, bypassing the launcher, is not supported and can stop at a black window on recent game builds.

### The launcher opens inconsistently, then crashes and leaves `winedevice` / `.exe` processes behind

On Apple Silicon this can be the Rosetta/ACE timing path interacting with MSync, especially with D3DMetal.

1. Force-quit the leftover Wine processes.
2. Re-apply the bottle with MSync off and retry:

   ```bash
   MSYNC=0 BACKEND=d3dmetal UPDATE=1 ./scripts/create-bottle.sh
   ```

3. If it started after switching to DXMT, also try the known-stable fallback: bottle backend D3DMetal, the game in Vulkan, and no XXMI DirectX 11 path.
4. If none of that helps, capture the failure with [`scripts/01-capture-failure.sh`](../scripts/01-capture-failure.sh) before reopening the issue. Repeated `c0000005` nested exceptions ending in a stack overflow point to the Wine/ACE timing path rather than graphics settings.

### The launcher never shows a window with D3DMetal, but works with DXMT (seen with the CN Hypergryph launcher)

The patched app mixes D3DMetal 4.0b3's framework with CrossOver's D3DMetal 3.0 DLLs, so every DirectX 11 program crashes as `d3d11.dll` loads and then hangs.

- The FineWine Patcher shows a **Repair D3DMetal** button for such a copy, and Automated Setup repairs it on its own.
- Otherwise re-patch with the GPTK DMG mounted, or without the GPTK step.

Details: [18-d3dmetal-glue-mismatch.md](project-information/18-d3dmetal-glue-mismatch.md). For a single Terminal command that runs the launcher with debug channels and leaves a zip on the Desktop, see [18 → Collecting launcher logs](project-information/18-d3dmetal-glue-mismatch.md#collecting-launcher-logs).

### Game stopped launching after a late-2026 update; the log ends in `err:ntoskrnl:KeBugCheckEx 65636157 0 0 0 0`

The game replaced `ACE-BASE.sys` with a new `ACE-CORE*.sys` driver that aborts during `DriverEntry` (not a missing-export crash).

**Fixed** by the `ace-core` patches (`patches/x64/stage2-dwproton/ace-core/`; 0001–0014 at the time, the series now runs to 0020). The game launches and is playable. See [14-ace-core-regression.md](project-information/14-ace-core-regression.md) and issue [#43](https://github.com/stoicswe/Endfield_FineWine/issues/43).

To capture a failure log: `WINEDEBUG=+ntoskrnl,+module,+loaddll scripts/01-capture-failure.sh` (the script passes `WINEDEBUG` on with `--debugmsg`).

### The game runs, but the log shows `err:ntoskrnl:KeBugCheckEx 65636154 0 0 0 0` and both ACE-CORE services report `STOPPED`, exit code `1067`

**Harmless for gameplay.**

- `65636154` decodes to `"Tace"`. ACE-CORE arms its process, thread and image callbacks, and a background watchdog waits 1 s for the event, then bug-checks and `ExitProcess()`es its `winedevice` host.
- The service manager sees the aborted host as `STOPPED` / `1067` (`ERROR_PROCESS_ABORTED`).
- The user-mode ACE process is separate and stays connected, so the game plays normally, but the kernel component is *not* actually running.

Analysis and an experimental fix (`ace-core/0015`): [14-ace-core-regression.md §13.9](project-information/14-ace-core-regression.md#139-runtime-tace-is-a-timed-notify-routine-handshake-new-2026-10-15).

## In-game graphics

### White or blank screen (very common after a game update)

The update reset the game's renderer to **DirectX 12**, which does not work under CrossOver 26.3: `vkd3d` can't compile the game's DXIL/SM6 shaders (`Cannot load DXIL conversion library`).

**Fix: run the game in DirectX 11.**

- Start it with the launcher's **Launch with DirectX 11** (the dropdown next to Start; the plain Start button uses the default renderer), or launch Unity with `-force-d3d11`. DirectX 11 uses the mature D3DMetal/DXMT path.
- **Vulkan also works**, through the patched MoltenVK the Patcher bundles ([graphics-performance.md](graphics-performance.md#the-vulkan-renderer)).

> [!WARNING]
> Do **not** try to fix this by overwriting CrossOver's `d3d11/d3d12/dxgi.dll` with the `apple_gptk` copies. That breaks `unityplayer.dll` init (Windows error **1114**); those D3DMetal DLLs are only meant to be loaded through CrossOver's own backend mechanism. Background: [graphics-performance.md](graphics-performance.md).

### DXMT turns white after changing resolution, display mode or V-Sync, or after returning from focus loss

CrossOver 26.3's Wine 11.0 can leave an older macOS client surface behind when Endfield recreates its Vulkan/DXGI swapchain. The Wine backport `patches/x64/stage1-macos/0011-win32u-reuse-client-surfaces-on-swapchain-recreation.patch` keeps and reuses that surface; rebuild and reapply the patched Wine modules (or re-patch with a current Patcher) to get the fix.

Until then, use **Fullscreen Window** and avoid changing V-Sync. If V-Sync was saved in the broken state, restore it:

- **Patcher:** **Tools → Bottle Settings…** → **Reset V-Sync to On**.
- **Terminal:**

  ```bash
  wine reg add "HKCU\\Software\\Hypergryph\\Endfield" /v video_quality_vsync_v2_2_h1194426206 /t REG_DWORD /d 1 /f
  ```

### DXMT: enabling DLSS turns the scene black, with `NGX: missing evaluation parameter Color`

CrossOver 26.3's bundled DXMT 0.80 can't read textures stored through NGX's `SetVoidPointer` as D3D resource pointers. Use **TAAU** or **AMD FSR3** with that build.

A DXMT build with the fix proposed in [3Shain/dxmt#235](https://github.com/3Shain/dxmt/pull/235) can run DLSS upscaling through MetalFX; see [stock and patched DXMT builds](technical.md#dlss-under-dxmt-stock-and-patched-builds). The FineWine Patcher keeps the source CrossOver's DXMT, so patching alone does not install a fixed DXMT.

### Vulkan: logged out with every app closed after teleporting to Snowy Forest

A GPU hang that makes macOS kill WindowServer ([#22](https://github.com/stoicswe/Endfield_FineWine/issues/22)). The patched MoltenVK bundled by the Patcher fixes this; with an older or stock MoltenVK, play that area in DirectX 11.

### Vulkan: bushes and grass render as odd, stretched polygons (or blocky lines) after updating MoltenVK

The game's Vulkan pipeline cache is stale. `…/LocalLow/Gryphline/Endfield/vulkan_pso_cache.bin` holds the pipelines MoltenVK compiled under the *previous* module build. Once the modules change (or `MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS` changes), the game can reuse entries that no longer match and draw meshes with wrong shader or descriptor data.

**Fix:** quit the game, delete the cache, and let it rebuild:

```bash
rm "$HOME/Library/Application Support/CrossOver/Bottles/Arknights Endfield/drive_c/users/crossover/AppData/LocalLow/Gryphline/Endfield/vulkan_pso_cache.bin"
```

The next launch is slower while pipelines recompile. Only the Vulkan renderer is affected. This project deliberately does **not** delete the cache automatically.

### Vulkan: a few pipelines fail to compile (`VkShaderModule … 'sampler' attribute parameter is out of bounds: must be between 0 and 15`)

MoltenVK binds descriptors for **push-descriptor** sets individually (Metal argument buffers are off for them), so a shader using more than 16 combined image samplers exceeds Metal's 16-slot limit and its pipeline isn't created. These are usually unused material permutations; if a visible object is missing or black, this is the cause. It's an upstream MoltenVK limitation, visible with `MVK_CONFIG_LOG_LEVEL=3` in a `scripts/diagnose-vulkan.sh` capture.

### `unityplayer.dll` "missing or corrupt" (error 1114)

A DLL-init failure, usually from swapping graphics DLLs (see above) or from launching `Endfield.exe` directly without the launcher's working directory. Restore CrossOver's default `d3d11/d3d12/dxgi.dll`, and launch through the Gryphline launcher.

### White screen with High Resolution Mode on

High Resolution Mode (the bottle's Advanced Settings) renders a white screen. Leave it off ([#2](https://github.com/stoicswe/Endfield_FineWine/issues/2)).

### Black screen on later launches

Reported in [#2](https://github.com/stoicswe/Endfield_FineWine/issues/2). The reporter's workaround was to delete the game's registry data (`HKCU\Software\Gryphline\Endfield` and `…\Gryphline\sdk_data\…`, i.e. settings and login cache; for example through CrossOver → *Run Command* → `regedit`) and log in again. This resets the in-game settings.

## General

### Black window when starting `Endfield.exe` directly

Direct launches (including `scripts/launch-endfield.sh`) are not a supported way to use FineWine, and on recent game builds they can stop here. Start the game from the Gryphline launcher.

### Two copies of the game running

For example an unsupported `launch-endfield.sh` start plus one from the launcher. They fight over the same files ("The process cannot access the file…" in `Player.log`). Quit both and start one.

### Freeze with sound still playing on a 16 GB Mac

The memory-pressure freeze described in [14-performance-on-16gb-macs.md](14-performance-on-16gb-macs.md#the-memory-pressure-freeze). Force-quit, free memory, relaunch.

### A game freezes for good (FineWine)

While it is frozen, open the prefix's settings → **Diagnostics** and press **Take Hang Snapshot** (or choose it from the prefix's right-click menu); then use Collect Logs, which includes it. Without the app, run [`scripts/capture-hang.sh`](../scripts/capture-hang.sh). It saves a report on the Desktop that names the code each of the game's threads is in, which macOS's own sample cannot do for x64 games. Attach it to the issue together with the log bundle. Details: [58-hang-snapshot.md](project-information/58-hang-snapshot.md).

### Something else?

Capture a failure log with [`scripts/01-capture-failure.sh`](../scripts/01-capture-failure.sh) and open an issue. How the capture loop was used to find the original failure: [10-milestone-1-results.md](project-information/10-milestone-1-results.md).

## See also

- [installation.md](installation.md): setup steps and debug logging.
- [graphics-performance.md](graphics-performance.md): backends, the Vulkan renderer, GPTK4.
- [14-performance-on-16gb-macs.md](14-performance-on-16gb-macs.md): memory limits and the memory-pressure freeze.
- [notproton.md](notproton.md#7-troubleshooting): problems specific to launching through Steam.
- [scripts/README.md](../scripts/README.md): the failure-capture helper and other scripts.
