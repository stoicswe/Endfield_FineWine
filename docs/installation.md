# Installation & setup

How to get **Arknights: Endfield** running on an Apple Silicon Mac with the **patched CrossOver** (the FineWine Patcher path): build the patched Wine modules, deploy them into a copy of CrossOver, create the game's bottle, install the game, and launch it.

> [!NOTE]
> This page is for the patched-CrossOver route only. The standalone **FineWine** menu bar app ships its own Wine runtime and doesn't need any of these steps; see the [main README](../README.md#finewine-standalone) for it.

The engineering background for each stage:

- Build: [04-building-crossover-wine.md](project-information/04-building-crossover-wine.md)
- Swap and code-signing: [05-swapping-into-crossover.md](project-information/05-swapping-into-crossover.md)
- The whole story: [13-working-solution.md](project-information/13-working-solution.md)

## Requirements

| Requirement | Details |
|---|---|
| **Mac** | Apple Silicon (M-series). Intel is not supported. |
| **macOS** | 15 (Sequoia) or newer. The patched modules are built for macOS 15.0 and later; tested on macOS 27.0 and 26.5. |
| **Rosetta 2** | Required: `softwareupdate --install-rosetta --agree-to-license`. The patched Wine is x86_64. |
| **CrossOver** | **26.3** specifically: the swapped modules must match its Wine ABI. A licensed install from [codeweavers.com](https://www.codeweavers.com/crossover). |
| **Xcode Command Line Tools** | `xcode-select --install` |
| **Homebrew** | [brew.sh](https://brew.sh) (Apple Silicon, `/opt/homebrew`) |
| **The game** | A licensed Arknights: Endfield, installed through the Gryphline launcher into a CrossOver bottle. |
| **Disk / time** | About 5 GB for the build tree. The script quotes about 10 minutes on an M4 with 10 cores; smaller machines take longer. |
| **GPTK4** *(optional)* | Apple's Game Porting Toolkit 4 upgrades the D3DMetal backend only (DXMT doesn't use it). See [graphics-performance.md](graphics-performance.md#installing-gptk4-optional). |

> [!TIP]
> Don't want developer tools? The [FineWine Patcher.app](../patcher-app/README.md) does steps 1–4 from a GUI with pre-built modules. Its **Automated Setup…** button covers the whole fresh install.

## 1. Build the patched Wine

```bash
git clone <your-fork-url> Endfield_FineWine
cd Endfield_FineWine

# One shot: deps -> fetch -> apply -> configure -> build
./scripts/build-wine.sh all
```

Or step by step, which helps when something needs attention:

```bash
./scripts/build-wine.sh deps       # Homebrew: bison, mingw-w64, pkgconf, ccache
./scripts/build-wine.sh fetch      # download the CrossOver 26.3.0 source (~150 MB), check its SHA-256, git-init it
./scripts/build-wine.sh apply      # git apply the 53 patches under patches/x64/
./scripts/build-wine.sh configure  # 64-bit-only x86_64 configure (clang -arch x86_64; probes run under Rosetta)
./scripts/build-wine.sh build      # make -j, only the modules that get swapped (FULL=1 builds the whole tree)
```

`apply` takes the patches in this order: `stage2-dwproton/em-backports` (17) → `misc` (4) → `ace-core` (20) → `stage1-macos` (12). Each step's full output goes to `build/<step>.log`.

Notes:

- **No `cx-llvm` / `win32on64` needed.** Endfield is 64-bit only, so this builds a 64-bit-only Wine with the standard toolchain and sidesteps the (now-unavailable) patched CrossOver clang. See [04-building-crossover-wine.md](project-information/04-building-crossover-wine.md).
- **The build is deliberately minimal** (no bundled fonts, TLS or graphics libraries). Only the swapped modules are used; CrossOver already provides everything else.
- **Environment overrides:** `CX_VER` (default `26.3.0`), `BUILD_DIR` (default `./build`), `JOBS` (default: all cores), `CX_SHA256` (checksum for a `CX_VER` with no pinned checksum).
- The patch set and what each patch does: [patches/README.md](../patches/README.md).

## 2. Deploy into CrossOver (scripted, recommended)

```bash
./scripts/swap-into-crossover.sh
```

The script:

1. Copies `/Applications/CrossOver.app` into a staging folder (the original is never touched).
2. Swaps in the patched Wine modules, keeping the originals as `.cxorig`.
3. Adds the `lib64` rpath to `ntdll.so` (needed for D3DMetal).
4. Installs GPTK4's D3DMetal if `GPTK_DIR` points at it (see [graphics-performance.md](graphics-performance.md#installing-gptk4-optional)).
5. Installs MoltenVK 1.4.2 from KhronosGroup's release (`MVK_VER` pins another version, `SKIP_MVK=1` skips it).
6. Changes the bundle identifier to `com.codeweavers.CrossOvEF` and patches the launcher helper templates, so launchers open the patched copy.
7. Re-seals the whole bundle with an ad-hoc signature, verifies it, and moves it into place as `/Applications/CrossOver_Endfield_Patch.app`.

Run `./scripts/swap-into-crossover.sh --help` for every option.

## 3. Deploy into CrossOver (manual)

Use this if you want to do it by hand, for example to understand or audit it.

> [!WARNING]
> The manual recipe skips steps 4–6 of the script. In particular the copy keeps CrossOver's own bundle identifier, so launchers it creates open the stock CrossOver. Use the script or the Patcher for a copy you play on.

```bash
# Copy CrossOver (must be 26.3) so the original stays intact
APP="/Applications/CrossOver_Endfield_Patch.app"
ditto --noextattr --noqtn /Applications/CrossOver.app "$APP"
CXR="$APP/Contents/SharedSupport/CrossOver"
B="$PWD/build/wine-build64"

# Swap the patched modules, moving the originals aside as backups
swap() { mv "$CXR/$2" "$CXR/$2.cxorig" 2>/dev/null; cp "$B/$1" "$CXR/$2"; }
swap dlls/ntdll/ntdll.so                            lib/wine/x86_64-unix/ntdll.so
swap dlls/winemac.drv/winemac.so                    lib/wine/x86_64-unix/winemac.so
swap dlls/winemac.drv/x86_64-windows/winemac.drv    lib/wine/x86_64-windows/winemac.drv
swap dlls/dwmapi/x86_64-windows/dwmapi.dll          lib/wine/x86_64-windows/dwmapi.dll
swap dlls/kernel32/x86_64-windows/kernel32.dll      lib/wine/x86_64-windows/kernel32.dll
swap dlls/ntoskrnl.exe/x86_64-windows/ntoskrnl.exe  lib/wine/x86_64-windows/ntoskrnl.exe
swap programs/lsass/x86_64-windows/lsass.exe        lib/wine/x86_64-windows/lsass.exe
swap programs/wineboot/x86_64-windows/wineboot.exe  lib/wine/x86_64-windows/wineboot.exe
swap programs/rundll32/x86_64-windows/rundll32.exe  lib/wine/x86_64-windows/rundll32.exe
swap server/wineserver                              bin/wineserver
swap server/wineserver                              "CrossOver-Hosted Application/wineserver"

# Executables that are exec'd need their own ad-hoc signature
codesign --force --sign - "$CXR/lib/wine/x86_64-windows/rundll32.exe"
codesign --force --sign - "$CXR/bin/wineserver" "$CXR/CrossOver-Hosted Application/wineserver"

# ntdll.so needs CrossOver's lib64 rpath (cxcompatdb -> gnutls -> D3DMetal), then an ad-hoc signature
install_name_tool -add_rpath "@loader_path/../../../lib64" "$CXR/lib/wine/x86_64-unix/ntdll.so"
codesign --force --sign - "$CXR/lib/wine/x86_64-unix/ntdll.so"

# Re-seal the outer bundle ad-hoc (nested CodeWeavers signatures and the app's entitlements are
# kept) and verify it BEFORE the first launch: a bundle with a broken seal gets flagged as
# "damaged" and every binary in it is killed. Don't just delete the seal.
xattr -drs com.apple.quarantine "$APP"; xattr -rd com.apple.FinderInfo "$APP"
codesign --force --sign - --preserve-metadata=entitlements "$APP"
codesign --verify --deep --strict "$APP" && echo "patched app verifies"
```

Why re-seal instead of stripping the seal: [05-swapping-into-crossover.md → Verified recipe](project-information/05-swapping-into-crossover.md#verified-recipe-2026-09-crossover-2630--macos-270--m4).

| Patched module | Contains |
|---|---|
| `lib/wine/x86_64-unix/ntdll.so` | The two Rosetta signal fixes and `NtDelayExecution` QPC timing |
| `lib/wine/x86_64-windows/kernel32.dll` | The `KiUser*Dispatcher` int3 spoof |
| `lib/wine/x86_64-windows/ntoskrnl.exe` | The 17 `em-backports` patches and the ACE-CORE (`ace-core`) support |
| `lib/wine/x86_64-windows/lsass.exe` | A stub `lsass.exe`: stock CrossOver has none and ACE-CORE requires one |
| `lib/wine/x86_64-windows/wineboot.exe` | Starts the `lsass.exe` stub at boot |
| `lib/wine/x86_64-windows/rundll32.exe` | No visible helper window (it made bottle creation fail on macOS 26, WineHQ bug 59595) |
| `bin/wineserver` (and the copy under `CrossOver-Hosted Application/`) | Allows the token and directory kernel objects ACE-CORE opens; its protocol must match the patched `ntdll.so` |
| `lib/wine/x86_64-unix/winemac.so`, `lib/wine/x86_64-windows/winemac.drv`, `lib/wine/x86_64-windows/dwmapi.dll` | Launcher window transparency (no black margin) and full-size Dock icons |

## 4. Create the bottle and install the game

> [!IMPORTANT]
> **Create the bottle with the patched app, after patching.** CrossOver writes the creating app's bundle identifier into the launchers it generates, so a bottle or program launcher created in the stock CrossOver keeps opening the stock app. If you installed the launcher before patching, remove the stock app's launchers from `~/Applications/CrossOver/` and redo this step from `CrossOver_Endfield_Patch.app`.

### Create the bottle

Pick one:

- **Script:**

  ```bash
  ./scripts/create-bottle.sh    # "Arknights Endfield": Windows 11 64-bit, D3DMetal + DLSS (MetalFX) + MSync
  ```

- **Patcher:** **Automated Setup…** does the whole fresh install from the CrossOver selected on its main window. It creates the patched copy, offers an optional **GPTK4 / D3DMetal 4** replacement (a link to Apple's download page plus mounted-DMG detection), creates the bottle (name, graphics backend, MSync, DLSS upscaler and Metal HUD are editable), and starts the installer you downloaded.
- **CrossOver by hand:** create a *Windows 11 64-bit* bottle named `Arknights Endfield`, then in its Advanced Settings set Graphics → D3DMetal, DLSS → on, MSync → on. Leave High Resolution Mode off.

### Bottle options for `create-bottle.sh`

An existing bottle is left untouched unless you pass `UPDATE=1`.

| Variable | Default | Effect |
|---|---|---|
| `UPDATE=1` | off | Re-apply the settings to an existing bottle. |
| `BOTTLE` | `Arknights Endfield` | Bottle name (the other scripts expect the default). |
| `BACKEND` | `d3dmetal` | `d3dmetal`, `dxmt`, `dxvk` or `wined3d`. D3DMetal also gets `D3DM_ENABLE_METALFX=1`, DXMT gets `DXMT_ENABLE_NVEXT=1`. |
| `MSYNC` | `1` | `0` turns MSync off (see the launcher-crash workaround below). |
| `METAL_HUD` | `0` | `1` turns on Apple's Metal Performance HUD for every Wine process in the bottle. |
| `MAX_FPS` | unset | Sets `D3DM_MAX_FPS` (a D3DMetal frame cap), e.g. `60`. |
| `APP` | the patched copy | Which CrossOver app's tools to use. |

Common cases:

```bash
# The launcher crashes under Rosetta and leaves Wine processes behind: turn MSync off
MSYNC=0 BACKEND=d3dmetal UPDATE=1 ./scripts/create-bottle.sh

# Turn the Metal Performance HUD on for an existing bottle
UPDATE=1 METAL_HUD=1 ./scripts/create-bottle.sh
```

In the Patcher, the same settings are under **Tools → Bottle Settings…**, and the HUD under **Tools → Metal HUD…**. Restart the bottle after changing them.

### Install the Gryphline launcher

1. Download the Windows launcher from [endfield.gryphline.com](https://endfield.gryphline.com).
2. Install it into the bottle, either from CrossOver (**Arknights Endfield** → *Install Application into Bottle*) or from Terminal:

   ```bash
   /Applications/CrossOver_Endfield_Patch.app/Contents/SharedSupport/CrossOver/bin/wine \
     --bottle "Arknights Endfield" --wait-children ~/Downloads/GRYPHLINK_<version>.exe
   ```

3. Keep the default install location, log in, and let the launcher download the game.

## 5. Run the game

Start the game from the Gryphline launcher, which also installs and updates it:

1. Open the launcher from the patched CrossOver's bottle page (**Start**).
2. Choose **Launch with DirectX 11** from the dropdown next to Start.

If the launcher's window closes immediately, start it through the `wine` command instead. Its Chromium/QtWebEngine renderer crashes on the GUI path; this isn't an ACE problem (see [15-launcher-qtwebengine-crash.md](project-information/15-launcher-qtwebengine-crash.md)).

```bash
CXR="/Applications/CrossOver_Endfield_Patch.app/Contents/SharedSupport/CrossOver"
"$CXR/bin/wine" --bottle "Arknights Endfield" --wait-children \
  --cx-app "C:/Program Files/GRYPHLINK/Launcher.exe"
```

### Direct game launch (unsupported)

> [!CAUTION]
> Starting `Endfield.exe` directly, without the Gryphline launcher, is not a supported way to use FineWine. On recent game builds it can stop at a black window. These commands are kept for reference only.

```bash
# Launch script (handles wineserver cleanup, graphics args, debug logging):
./scripts/launch-endfield.sh

# Or invoke wine directly:
"$CXR/bin/wine" --bottle "Arknights Endfield" \
  --cx-app "C:/Program Files/GRYPHLINK/games/Arknights Endfield/Endfield.exe" -force-d3d11
```

### Debug logging

- **Launcher (supported path):** add `--debugmsg` to the `wine` command above, for example `--debugmsg err+all`.
- **Calling `bin/wine` yourself:** pass channels with `--debugmsg`, not `WINEDEBUG`. CrossOver's wrapper overwrites that variable: with `-all`, or, with `CX_LOG` set, with its own heavy default channel list.
- **`launch-endfield.sh` (unsupported direct launch):**

  | Command | Logs to `~/endfield-debug/` |
  |---|---|
  | `DEBUG=light ./scripts/launch-endfield.sh` | Wine errors only; cheap enough to leave on while playing. |
  | `DEBUG=1 ./scripts/launch-endfield.sh` | The full CrossOver log (`CX_LOG`); heavy, hundreds of MB. |

## See also

- [troubleshooting.md](troubleshooting.md): when something goes wrong.
- [graphics-performance.md](graphics-performance.md): graphics backends and the optional GPTK4 upgrade.
- [performance.md](performance.md) and [14-performance-on-16gb-macs.md](14-performance-on-16gb-macs.md): what to expect, and memory-constrained Macs.
- [notproton.md](notproton.md): running Arknights: Endfield through Steam with NotProton.
- [scripts/README.md](../scripts/README.md): every script, including the failure-capture helper.
- [patcher-app/README.md](../patcher-app/README.md): the FineWine Patcher.
