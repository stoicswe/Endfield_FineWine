# NotProton integration

How to start **Arknights: Endfield** from Steam on macOS using **NotProton** and the **FineWine-patched CrossOver**. This is an optional extra on top of the normal patched-CrossOver setup in [installation.md](installation.md).

> [!NOTE]
> This page is about the **patched CrossOver**. The standalone **FineWine** app has its own Steam Play compatibility tool, which sits beside NotProton's and Bridgeplay's (see [finewine-app/README.md](../finewine-app/README.md)).

## Overview

[NotProton](https://github.com/NotProtonNot/NotProton) is an open-source project that enables Steam Play (Proton-style compatibility tools) on macOS by wrapping CodeWeavers CrossOver as a Steam compatibility tool. FineWine plugs into NotProton's runner system:

- **Steam Play compatibility:** the FineWine-patched CrossOver shows up as its own compatibility tool in Steam, `CrossOver 26.3 - Endfield FineWine - Rosetta`.
- **Isolation:** the regular workflow (`CrossOver_Endfield_Patch.app`, the Patcher's Automated Setup, and `scripts/launch-endfield.sh`) is unaffected. The runner is a separate copy.
- **Per-game selection:** only games you explicitly select in Steam use the FineWine runner; other Windows games can keep using stock NotProton CrossOver builds.

## Requirements

| Component | Requirement | Notes |
|---|---|---|
| **Mac** | Apple Silicon (M-series) | M1/M2/M3/M4; 16 GB+ recommended |
| **macOS** | 15 (Sequoia) or newer | Tested on macOS 26.5 and 27.0 |
| **Rosetta 2** | Installed | `softwareupdate --install-rosetta --agree-to-license` |
| **Patched CrossOver** | CrossOver 26.3 with the FineWine patches | Made by `scripts/swap-into-crossover.sh` or the FineWine Patcher |
| **Steam for macOS** | Installed | Default path `~/Library/Application Support/Steam` |
| **NotProton** | Installed | Default path `~/Library/Application Support/notproton` |

## 1. Register FineWine in NotProton

Pick one:

- **Patcher:** **Tools → Steam / NotProton…**, then **Re-register / Update**.
- **Script**, from the repository root:

  ```bash
  ./scripts/notproton-register.sh
  ```

The script:

1. Finds the patched CrossOver app by its bundle ID `com.codeweavers.CrossOvEF`, falling back to `/Applications/CrossOver_Endfield_Patch.app` and `~/Applications/CrossOver_Endfield_Patch.app`.
2. Checks that `ntdll.so`, `kernel32.dll` and `ntoskrnl.exe` are present in it. (It checks that the files exist, not that they are the patched builds.)
3. Copies the app's CrossOver tree into NotProton's runners folder:
   `~/Library/Application Support/notproton/runners/crossover-finewine-26.3/CrossOver`
4. Creates the Steam compatibility tool in
   `~/Library/Application Support/Steam/compatibilitytools.d/notproton-finewine-rosetta/`, with `toolmanifest.vdf`, `compatibilitytool.vdf` and a `run` script. The `run` script is copied from an existing NotProton tool; if there is none, a standalone bridge script is written instead.
5. Adds the runner to NotProton's `tools` manifest, if that file exists.
6. Tries NotProton's `ntdll-patch` on the runner's `ntdll.so` for the Steam overlay ([see below](#4-anti-cheat--steam-overlay--lsteamclient)).
7. Writes Endfield defaults to `~/Library/Application Support/notproton/defaults-override-finewine-26.3-rosetta` (only if that file doesn't exist yet):

   ```ini
   CX_GRAPHICS_BACKEND=d3dmetal
   D3DM_ENABLE_METALFX=1
   WINEMSYNC=1
   ROSETTA_ADVERTISE_AVX=1
   ```

Re-run the script (or **Re-register / Update**) after re-patching CrossOver, so the runner copy picks up the new modules.

### Registration options

| Flag | Env variable | Default |
|---|---|---|
| `--app PATH` | `APP` | auto-detect by bundle ID |
| `--display-name NAME` | `DISPLAY_NAME` | `CrossOver 26.3 - Endfield FineWine - Rosetta` |
| `--build-name NAME` | `BUILD_NAME` | `finewine-26.3` (runner folder `crossover-<name>`) |
| `--tool-name NAME` | `TOOL_NAME` | `notproton-finewine-rosetta` |
| `--flavor rosetta\|fex` | `FLAVOR` | `rosetta` (FineWine's CrossOver build is x86_64) |
| `--np-support PATH` | `NP_SUPPORT` | `~/Library/Application Support/notproton` |
| `--steam-root PATH` | `STEAM_ROOT` | `~/Library/Application Support/Steam` |
| `--unregister` | — | remove the tool and runner ([section 6](#6-unregistering--removing-the-integration)) |

Examples:

```bash
# Point to a specific patched CrossOver app
./scripts/notproton-register.sh --app /path/to/CrossOver_Endfield_Patch.app

# Custom Steam display name
./scripts/notproton-register.sh --display-name "Endfield FineWine (Custom)"

# Custom Steam or NotProton directories
./scripts/notproton-register.sh --steam-root "$HOME/Steam" --np-support "$HOME/notproton"

# All options
./scripts/notproton-register.sh --help
```

## 2. Configure Steam

1. **Restart Steam.** Quit it completely (`⌘Q`) and reopen it, so it re-scans `compatibilitytools.d`.
2. **Select the compatibility tool.**
   1. In your Steam Library, right-click **Arknights: Endfield** (or your Non-Steam Game shortcut).
   2. Click **Properties…** → **Compatibility**.
   3. Check **"Force the use of a specific Steam Play compatibility tool"**.
   4. Select **CrossOver 26.3 - Endfield FineWine - Rosetta**.
3. **Set the launch options.** In **Properties…** → **General**, under **Launch Options**, enter **only**:

   ```text
   -force-d3d11
   ```

   The game defaults to DirectX 12, which does not initialise under CrossOver's Wine (see [graphics-performance.md](graphics-performance.md#renderer-directx-11-recommended-or-vulkan)). `-force-d3d11` selects the DirectX 11 renderer, which D3DMetal translates to Metal.
4. **Launch:** click **Play** in Steam.

> [!IMPORTANT]
> **Do not add `%command%` or environment variables** (such as `CX_GRAPHICS_BACKEND=...` or `WINEMSYNC=1`) to Steam's Launch Options. Text after `%command%` reaches `Endfield.exe` as invalid command-line arguments, which breaks start-up. The graphics and sync settings come from NotProton's defaults file (step 7 above).

## 3. How it works

```text
Steam game launch
      │
      ▼
~/Library/Application Support/Steam/compatibilitytools.d/notproton-finewine-rosetta/run
      │
      ├─► CX_ROOT = ~/Library/Application Support/notproton/runners/crossover-finewine-26.3/CrossOver
      ├─► WINEPREFIX = ~/Library/Application Support/Steam/steamapps/compatdata/<AppID>/pfx
      ├─► Endfield graphics and sync settings (D3DMetal, MetalFX, MSync, Rosetta AVX)
      │
      ▼
FineWine-patched CrossOver Wine (x86_64 under Rosetta 2)
      │
      ├─► lib/wine/x86_64-unix/ntdll.so        (Rosetta signal fixes, NtDelayExecution QPC timing)
      ├─► lib/wine/x86_64-windows/kernel32.dll (KiUser*Dispatcher int3 spoof)
      ├─► lib/wine/x86_64-windows/ntoskrnl.exe (NT kernel backports, ACE-CORE support)
      ├─► … and the other swapped modules (lsass.exe, wineboot.exe, wineserver, …)
      │
      ▼
Arknights: Endfield (ACE anti-cheat and game engine start)
```

The full list of swapped modules is in [installation.md](installation.md#3-deploy-into-crossover-manual).

### Wine prefix location

Under Steam Play / NotProton, each game gets its own Wine prefix:

```text
~/Library/Application Support/Steam/steamapps/compatdata/<AppID>/pfx/
```

The game's save data, cache and Windows registry live inside it, under `drive_c/users/`.

### Logging & diagnostics

When the standalone bridge `run` script is in use (no NotProton tool was found at registration), each launch appends to:

```text
~/Library/Application Support/Steam/steamapps/compatdata/<AppID>/finewine-run.log
```

Check it if the game fails to start or exits early. With a `run` script copied from NotProton, logging is NotProton's.

## 4. Anti-cheat & Steam overlay / `lsteamclient`

- **Anti-cheat:** the runner is a copy of the patched CrossOver, so it carries the same ACE fixes: the Rosetta 2 signal fixes, the `NtDelayExecution` timing change, and the NT kernel backports.
- **Steam overlay:** NotProton includes an optional `ntdll-patch` binary patcher that modifies CrossOver's stock `ntdll.so` to load `lsteamclient.dll` (the Steam in-game overlay and achievements). FineWine's `ntdll.so` is rebuilt from source with its own signal and timing changes, so the byte patterns NotProton's patcher looks for may not match.
  - If the patch can't be applied, `scripts/notproton-register.sh` warns and continues.
  - The game still launches, connects and plays normally; only the Steam overlay (`Shift+Tab`) is unavailable.

## 5. Architecture: x86_64 (Rosetta) and ARM

- **Default (x86_64 + Rosetta 2):**
  - Arknights: Endfield ships as an x86_64 PE32+ Windows binary.
  - The ACE protector inspects CPUID, instruction pointers and register context during signal and exception handling.
  - FineWine's `ntdll.so` fixes how Rosetta 2's signal context is turned into Windows exceptions (multi-byte NOPs and privileged instructions; see [technical.md](technical.md#2-the-novel-discoveries-rosetta-2-bug-fixes)).
  - So the runner is registered with `FLAVOR=rosetta` and uses CrossOver's x86_64 Wine loader.
- **ARM:** the FineWine Patcher can also patch CrossOver Preview ARM (see [graphics-performance.md → CrossOver ARM](graphics-performance.md#crossover-arm-experimental-recommended-settings)). The registration script's `--flavor fex` option exists, but its module check and this guide cover only the x86_64 copy. Use the default `rosetta` flavor.

## 6. Unregistering / removing the integration

To remove the FineWine compatibility tool from Steam:

```bash
./scripts/notproton-register.sh --unregister
```

This removes:

- `~/Library/Application Support/Steam/compatibilitytools.d/notproton-finewine-rosetta`
- `~/Library/Application Support/notproton/runners/crossover-finewine-26.3`
- the entry in NotProton's `tools` manifest

The defaults file (`defaults-override-finewine-26.3-rosetta`) is left in place. Restart Steam, and the entry disappears from the compatibility dropdown. Your patched CrossOver and its bottles are not touched.

## 7. Troubleshooting

### The runner doesn't appear in Steam's Compatibility dropdown

1. Quit Steam completely (`⌘Q`) and reopen it. Steam reads `compatibilitytools.d` only at start-up.
2. Check that `~/Library/Application Support/Steam/compatibilitytools.d/notproton-finewine-rosetta/compatibilitytool.vdf` exists and is readable.
3. Check that the `run` script in the same folder is executable (`chmod +x run`).

### The game closes at once, or the button goes back to "Play" after 2 seconds

1. **Check the Launch Options in Steam.** They must contain **only** `-force-d3d11`. Remove any `%command%`, `CX_GRAPHICS_BACKEND=...`, `D3DM_ENABLE_METALFX=...` or `WINEMSYNC=...`; text after `%command%` reaches `Endfield.exe` as raw arguments and stops the engine from starting.
2. **Check the runner still exists.** Look for `~/Library/Application Support/notproton/runners/crossover-finewine-26.3/CrossOver`. If it's missing, re-run `./scripts/notproton-register.sh` or click **Re-register / Update** in the Patcher.

### NotProton shows "CrossOver finewine-26.3: Build finewine-26.3, not supported"

This is **cosmetic and normal**. NotProton's app checks runner folder names against its list of official CodeWeavers CrossOver builds (e.g. `26.3.0.39832`). `finewine-26.3` is a custom runner, so NotProton shows an orange warning dot and a "Remove..." button.

> [!WARNING]
> **Do not click "Remove..." in NotProton.** It deletes FineWine's staged runner, and Steam can no longer start the game. If you clicked it, run `./scripts/notproton-register.sh` again to restore it.

### Black screen or crash on start

1. Check the launch options contain `-force-d3d11` (DirectX 12 is not supported).
2. Check `~/Library/Application Support/Steam/steamapps/compatdata/<AppID>/finewine-run.log` for errors (standalone bridge only; see [Logging](#logging--diagnostics)).
3. If `wineserver` processes are left over from a crashed run, kill them:

   ```bash
   pkill -9 wineserver || true
   pkill -9 Endfield.exe || true
   ```

4. Re-register to refresh the runner from your current patched CrossOver:

   ```bash
   ./scripts/notproton-register.sh
   ```

For problems that also happen outside Steam, see [troubleshooting.md](troubleshooting.md).

## See also

- [installation.md](installation.md): making the patched CrossOver this runner is copied from.
- [troubleshooting.md](troubleshooting.md): launcher, anti-cheat and graphics problems.
- [graphics-performance.md](graphics-performance.md): renderers and backends.
- [NotProton on GitHub](https://github.com/NotProtonNot/NotProton)
