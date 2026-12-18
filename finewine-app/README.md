# FineWine

FineWine is a menu bar app for macOS 26 and later that runs Windows programs with Wine. It
manages Wine prefixes, launches the programs installed in them, and makes a small `.app` for each
program so it can be started from Finder, Launchpad or the Dock.

It uses no CrossOver code or files and no Rosetta 2: it drives a Wine runtime built from this
repository. It sits beside **FineWine Patcher** ([`patcher-app/`](../patcher-app/README.md)),
which patches a CrossOver install instead.

This page describes what the app does, how to build it, how it and its runtime are put together,
and the licences of what it ships.

> [!NOTE]
> **Status: beta.** The runtime runs ARM64, x64 and 32-bit Windows programs (x64 and 32-bit
> through FEX) with MSync, Direct3D 9 to 11 on Metal (DXMT, mtld3d) and Vulkan and Direct3D 12
> through MoltenVK, or KosmicKrisp with vkd3d-proton on macOS 26. Games have been run on it, with
> rough edges still. 32-bit support is newer: installers, ordinary programs, Direct3D 9 to 11 and
> OpenGL work; Direct3D 12 and Vulkan from a 32-bit program pass a first test (a clear and a
> present) but are untried with games. One 32-bit game has been tried: Portal, from Steam,
> reaches its main menu.

## Contents

- [What it does](#what-it-does)
  - [The window](#the-window)
  - [Prefixes and programs](#prefixes-and-programs)
  - [Configuration](#configuration)
  - [Vulkan driver and Direct3D 12 backend](#vulkan-driver-and-direct3d-12-backend)
  - [OpenGL through Direct3D 9 (GLDirect)](#opengl-through-direct3d-9-gldirect)
  - [DualSense controllers](#dualsense-controllers)
  - [Steam, Discord, logs and updates](#steam-discord-logs-and-updates)
- [Build](#build)
- [Technical architecture](#technical-architecture)
- [Runtimes](#runtimes)
- [Profiles](#profiles)
- [Development](#development)
- [Licences](#licences)
- [Credits](#credits)

## What it does

### The window

- **Menu bar item.** Lists every prefix and its programs (as a list or a grid); one click starts
  a program. FineWine has no Dock icon unless its manager window is open.
- **Manager window.** The sidebar has **Home** at the top, then the prefixes, shown as a
  **List** or a **Grid**. Each prefix row shows its name, its number of programs and size, and
  whether it is running. **Filters** at the bottom narrows the list (Steam, Other, tags, runtime,
  location, Running Only); **Settings** opens FineWine's settings.
- **Home** shows every program in every listed prefix as one grid of icons. A prefix shows its
  tags as pills under its name (location, runtime, Steam, profile, size, and your own tags) and
  four sections: **Programs**, **Configuration**, **Game Files** and **Details**.
- **Toolbar.** **Tools** and **Add New** open a Spotlight-style panel: Wine's tools,
  maintenance and files; or a new prefix, bottle import, duplicate, snapshot, installer,
  program, profile, tag or runtime. **Tags** sets the prefix's tags, and **Search** (⌘F) searches
  whatever the right side shows.
- **Right-click a prefix** in the sidebar for its actions: run an installer, find installed
  programs, configure, save its settings as a profile, tags, Wine tools, show its C: drive or
  logs, collect logs, shut down or force shut down, rename, duplicate, Move To, take a snapshot,
  delete.
- **Details** has the prefix's general information, **Storage** (a ring of its largest parts,
  every part with its size, and the largest files), what Windows reports, and its snapshots.
- **Settings** is laid out like System Settings: General, Appearance, Wine Runtimes, Updates,
  Shader preparation, Drives and Snapshots, Steam, Discord and Support Wine.
- **The Mac menu bar** has File, Edit, View and Prefix menus with the usual shortcuts (⌘N new
  prefix, ⌘O run installer, ⌘0 Home, ⌘1–⌘4 the sections, ⌘D duplicate), and the Window menu
  opens the CrossOver helper windows (Bottle Settings, Mod Framework (EFMI), Steam / NotProton).

See [57-main-window-redesign.md](../docs/project-information/57-main-window-redesign.md).

### Prefixes and programs

- **Prefixes.** Create (with FineWine's defaults or from one of your profiles), rename, duplicate
  and delete. Each prefix is a separate Windows environment under
  `~/Library/Application Support/FineWine/Prefixes`.
- **Programs.** Run an installer in a prefix; FineWine then lists the programs it installed by
  reading the shortcuts it left. Programs can also be added by hand, and each can have its own
  arguments, working folder and environment variables. A click on a program's icon plays it;
  its right-click menu has Edit, the shortcut app, Show Program in Finder, Diagnostics and Remove
  from FineWine.
- **Shortcut apps.** "Make Shortcut App" writes `~/Applications/FineWine/<Program>.app` with the
  program's own icon. The app contains no Wine code; it opens a `finewine://launch` link that
  FineWine handles.
- **Importing a CrossOver bottle.** "Import CrossOver Bottle…" makes a prefix from a copy of a
  bottle (a clone on the same drive, so it takes no extra room). The bottle is only read. The
  C: drive and registry come over, the Windows user folder is renamed, and FineWine's Wine then
  updates the system files. 32-bit bottles and bottles with programs running are refused.
- **Opening programs from Finder.** A `.exe` or `.msi` from outside any prefix gets a new prefix
  named after what it installs, or FineWine asks whether to make one or use an existing prefix:
  Settings > General > Windows files > "Auto create prefix" (the default) or "Ask Me". FineWine
  appears under Open With for these files, and a setting makes it their default app.
- **32-bit programs and installers.** Most installers are 32-bit, whatever they install. One
  made with NSIS is installed by FineWine itself, from the script inside it; other 32-bit
  programs run in the runtime. See
  [25-32-bit-programs-and-installers.md](../docs/project-information/25-32-bit-programs-and-installers.md).
- **External drives.** A prefix can live on any APFS or Mac OS Extended drive, in
  `FineWine/Prefixes` on it. A drive's prefixes leave the list when it is unplugged and come
  back when it is plugged in again. See
  [27-prefixes-on-external-drives.md](../docs/project-information/27-prefixes-on-external-drives.md).
- **Moving and snapshots.** A prefix moves between this Mac and a drive with progress and Cancel,
  and shortcuts keep working. A snapshot saves the whole prefix next to it (an instant APFS
  clone) or on another drive; a prefix can be restored from one, or a snapshot made into a new
  prefix. See
  [28-moving-prefixes-and-snapshots.md](../docs/project-information/28-moving-prefixes-and-snapshots.md).
- **Game files.** A new prefix keeps its Windows Documents folder inside it instead of linking
  it to your Mac's `~/Documents`, so what games save there (`My Games/<Game>`: settings, saved
  games) stays with the prefix, needs no macOS privacy permission and travels with its
  snapshots, copies and moves.
  - The **Game Files** section lists the places games keep files (Documents, Saved Games,
    AppData and the games' install folders) in a Finder-like table, shows them in the Finder and
    edits settings files (INI, CFG, name=value, JSON, XML) as values or as text.
  - A value is changed in place, so the rest of the file stays as the game wrote it, in the
    same encoding. The last 10 versions of every file FineWine changes are kept in the prefix's
    `.finewine-backups` folder, and saving while the prefix is running asks first.
  - An older prefix can keep Documents inside it from Configuration > Folders and then copy
    chosen folders over from your Mac's Documents: files already in the prefix are kept and
    nothing in your Mac's Documents is moved or deleted.

  See [49-game-files.md](../docs/project-information/49-game-files.md).
- **Wine tools.** Wine Configuration, Registry Editor, Control Panel, Add or Remove Programs,
  Task Manager, File Manager, Command Prompt and Notepad, plus Restart Windows, Update the
  prefix, Shut Down and Force Shut Down.
- **Status window.** While a prefix is set up or changed and while a program starts, a small
  window says what FineWine is doing and for how long. It takes no focus and can be turned off
  (Settings > General > Status).
- **Quitting.** If programs are running when FineWine is asked to quit, it lists them and asks.
  On a yes every program is asked to close; whatever has not closed after 5 seconds is ended.
- **Languages.** English, Arabic, Japanese, Korean, Simplified Chinese and Traditional Chinese,
  following the system language or chosen in Settings.

### Configuration

A prefix's **Configuration** section groups its settings into categories, as System Settings
does. Changes are kept in the editor until **Apply**.

| Category | Settings |
|---|---|
| General | Runtime, Windows version and build number, the language for non-Unicode programs, profile |
| Graphics | Direct3D backend, what draws Direct3D 9 and older (WineD3D on OpenGL, DXVK on Vulkan or mtld3d on Metal), Vulkan driver (MoltenVK or KosmicKrisp), Direct3D 12 backend (Wine's vkd3d or vkd3d-proton), Retina mode, DPI, virtual desktop, full-screen behaviour (a Mac full-screen Space by default), native display mode, rounded windows, restoring game brightness after switching apps, Game Mode, Metal performance overlay, automatic MetalFX upscaling and render size, DLSS through MetalFX, reporting an NVIDIA GPU, letting Streamline load FineWine's DLSS, known fixes for games, hiding Wine from programs, starting HoYoverse games through a Steam stand-in, Star Rail start-up workarounds, shader cache settings, starting Wine ahead of time |
| Performance | Synchronisation (MSync), the emulator's settings, zero pages, matching the audio device's buffer |
| Appearance | "Match macOS" (controls drawn by AppKit), Mac-style app icons, the Mac's open and save panels, Mac alerts, menus and menu bar, Dock progress and notifications, colour and font panels, progress panels, the system font, live Mac controls (experimental) |
| Folders | Keeping Documents and other folders inside the prefix |
| Keyboard and Controllers | Option-as-Alt (left and right), raw mouse movement, DualSense settings |
| Advanced | DLL overrides, environment variables, Wine debug channels, debug logging, Streamline logging |

A setting the prefix's runtime cannot carry out is greyed out (see [Runtimes](#runtimes)).

### Vulkan driver and Direct3D 12 backend

Two settings for the whole prefix, for a runtime with KosmicKrisp and vkd3d-proton (runtime
patches 0095-0097). See
[37-kosmickrisp-and-vkd3d-proton.md](../docs/project-information/37-kosmickrisp-and-vkd3d-proton.md).

| Setting | Choices | Default |
|---|---|---|
| Vulkan driver | MoltenVK, or KosmicKrisp (macOS 26 or later, when the runtime has the driver's file: in `lib/kosmickrisp`, where Wine loads it from, or in the folder of the `vulkan-kosmickrisp` entry of `runtime.json`) | KosmicKrisp for new prefixes on macOS 26 or later with a runtime that has it; MoltenVK for older prefixes and everywhere else |
| Direct3D 12 backend | Wine's vkd3d, or vkd3d-proton (the `vkd3d-proton-d3d12` entry; for newer games that ask for Shader Model 6.5 or resource binding tier 3), only while the driver is KosmicKrisp | vkd3d-proton for new prefixes that get KosmicKrisp and whose runtime has it; Wine's vkd3d otherwise |

- A choice that cannot be used is greyed out with the reason, and a prefix that has it stored
  (from another runtime or Mac) falls back to MoltenVK and Wine's vkd3d: vkd3d-proton is never
  used with MoltenVK.
- With KosmicKrisp a program gets `FINEWINE_VULKAN_DRIVER=kosmickrisp` and Mesa's settings
  folder from the runtime (`DRIRC_CONFIGDIR`). `FINEWINE_DLSS` is set only when the runtime's
  KosmicKrisp takes FineWine's MetalFX request (`"metalfx": true` in its entry); otherwise it is
  left out, with a line in the log, whenever the variable reaching Wine says `kosmickrisp`,
  however it was set.
- With vkd3d-proton its folder goes first on `WINEDLLPATH` and its shader cache into the prefix
  (`VKD3D_SHADER_CACHE_PATH`, made before any start and cleared with the other caches).
- FineWine's ray tracing does not work with KosmicKrisp yet. Direct3D 10 and 11 on DXMT are not
  affected by the driver.
- Every program of a prefix must use the same driver, so applying a change of the driver in use
  stops the prefix's programs (and a change of the driver or the Direct3D 12 backend in use
  clears the shader caches); a change of the stored setting that the prefix does not follow does
  neither.
- A `FINEWINE_VULKAN_DRIVER` in the runtime's description counts as the setting would; one among
  the prefix's own variables has the last word. A program's own variables may not set it (the
  program editor refuses it, and a launch leaves it out and says so in its log).
- Arknights: Endfield stays on MoltenVK: a prefix with the game in its program list uses
  MoltenVK whatever the setting or the runtime's description says.
- Each launch log starts with the driver and backend used and, when a choice was not followed,
  why.

### OpenGL through Direct3D 9 (GLDirect)

A program's own choice, in its editor, for 32-bit OpenGL games of the Quake III era such as Call
of Duty and United Offensive, offered when the runtime has GLDirect and DXVK's Direct3D 9.

- While it is on, GLDirect's `opengl32.dll` and `gldirect.ini` are put beside the program's
  `.exe` at each start, and that program alone gets `opengl32=n,b`, DXVK's Direct3D 9 and
  GLDirect's effect cache in the prefix.
- An `opengl32.dll` already there that is not FineWine's is never replaced: the start is refused.
- Turned off, the files go again if they are still what FineWine put there.

See [36-fixes-from-siliconium-and-macgamefix.md](../docs/project-information/36-fixes-from-siliconium-and-macgamefix.md).

### DualSense controllers

For a runtime with patches 0084-0088. The settings are for the whole prefix, never per program:

- a Bluetooth DualSense shown as on a cable;
- what XInput games get of the pad (nothing, vibration only, or the pad as an XInput controller);
- R2 and L2 trigger effects with a strength for games that set none (optionally in place of the
  game's own);
- a DualSense Edge shown as a DualSense, and a DualSense shown as a DualShock 4;
- improved rumble, which is on by default. Every other default sets nothing.

They apply once the prefix's Wine has stopped. The controller driver and the game read them in
different processes, so a program's own variables may not set `FINEWINE_DS_*` (the program
editor refuses them, and a launch leaves them out and says so in its log); the prefix's
variables can set the extra ones (`FINEWINE_DS_MOTOR_POWER`, `FINEWINE_DS_RUMBLE`, the haptics
gains).

### Steam, Discord, logs and updates

- **Steam.** "Install in Steam" (Settings > Steam) adds FineWine to the Mac Steam client's
  compatibility tools, beside NotProton's or Bridgeplay's, which are what switch that list on;
  FineWine does not patch Steam. A Windows game started with Play then runs on FineWine's
  runtime in a prefix of its own, with Steam sign-in and the Steamworks API through the
  runtime's bridge. See [runtime-extras/steam-bridge](../runtime-extras/steam-bridge/README.md).
  Steam Auto-Cloud and the game share the prefix's AppData (Local, LocalLow and Roaming),
  Documents and Saved Games folders. Changes are visible immediately; Steam handles uploads
  and downloads. The first launch brings in missing files and keeps the original folders as
  backups (paths in `Logs/steam-tool.log`). If two files with the same name differ, FineWine
  stops and shows both paths. Close Steam, move the version you don't want outside both
  folders, then try again. Take a snapshot before deleting a prefix: it holds the live saves.
- **Collecting logs.** "Collect Logs…" (the Tools panel, a prefix's right-click menu, a program's
  Diagnostics menu) puts what a bug report needs into one zip file: FineWine's launch logs, the
  logs the Windows programs wrote themselves, crash reports of Wine processes, the prefix's
  settings and a summary of versions; with Debug logging on, the layer logs and macOS' GPU
  messages too. Your account name is taken out of paths; a game's own logs can still name a game
  account, so look through the file before posting it.
- **Discord activity.** Off by default. With it on (Settings > Discord), the program you started
  is your Discord activity while it runs, under FineWine's own Discord application, or one of
  your own if you enter its Application ID. FineWine talks only to the Discord app on the Mac.
- **Shader preparation.** Off by default (Settings > Shader preparation). For games on
  KosmicKrisp: prepare shaders in the background while the Mac is plugged in and idle, and
  optionally share the shader lists with your other Macs through iCloud.
- **Wine runtimes.** Settings > Wine Runtimes lists the installed runtimes and the FineWine
  runtimes on the project's releases page, which can be downloaded and chosen for a prefix.
- **Updates.** FineWine checks this repository's GitHub releases on the channel you choose
  (Release, Beta or Nightly), downloads the new version, checks its checksum and signature, and
  replaces itself.

## Build

> [!IMPORTANT]
> Requirements: an Apple Silicon Mac, Xcode 26 or later (the macOS 26 SDK; the interface uses
> Liquid Glass) and, for the runtime, [Homebrew](https://brew.sh). The build scripts install the
> Homebrew tools they need.

### Everything, runtime included

Well over an hour from scratch:

```bash
./scripts/build-finewine.sh
```

It builds, in order: MoltenVK (FineWine flavour), the llvm-mingw compiler, the Wine runtime (with
the Steam bridge), FEX, DXMT, DXVK's Direct3D 9, mtld3d, GLDirect, KosmicKrisp with vkd3d-proton
(when the Mac can build them), runs the runtime checks, makes the runtime's release archive, and
then builds `FineWine.app` with the runtime inside it. `./scripts/build-finewine.sh runtime`
stops before the app; `./scripts/build-finewine.sh app` builds only the app. See
[scripts/README.md](../scripts/README.md) for every script and its options.

### The app only

```bash
./finewine-app/scripts/build-app.sh
```

This runs the unit tests, builds a release binary, assembles `finewine-app/build/FineWine.app`
and signs it ad hoc. Environment variables:

| Variable | Meaning |
|---|---|
| `VERSION` | `CFBundleShortVersionString` (default `0.1.0`) |
| `FINEWINE_CHANNEL` | The kind of build, for the update check: `release`, `beta` or `nightly` (default `dev`) |
| `FINEWINE_COMMIT`, `FINEWINE_BUILD_DATE` | The commit and build time recorded in the app (default: this checkout's HEAD, now) |
| `CODESIGN_ID` | Signing identity (default `-`, ad hoc) |
| `ICON_VARIANT` | Which appearance of the icon to use (default `Dark`) |
| `SKIP_TESTS=1` | Skip the unit tests |
| `RUNTIME_DIR` | The runtime to build into the app (default `build/finewine-runtime`) |
| `BUNDLE_RUNTIME` | `0` builds without a runtime; `required` fails if there is none |

If `build/finewine-runtime` exists it is copied to `FineWine.app/Contents/Resources/Runtime`
(about 860 MB) and listed first as "Built in". Without one the app is built without a runtime and
says so.

The build stamps the real SDK version into the binary (`scripts/lib/stamp-sdk-version.sh`):
SwiftPM records the deployment target there instead, and macOS draws an app whose binary names an
SDK older than 26 without Liquid Glass. The app and its runtime both run on macOS 26 and later.

### Tests

```bash
swift test --package-path finewine-app
```

Tests that drive a real Wine runtime are skipped unless they are told where one is:

```bash
FINEWINE_TEST_RUNTIME="$PWD/build/finewine-runtime" swift test --package-path finewine-app --filter RuntimeIntegrationTests
```

`scripts/test-finewine-runtime.sh` checks the runtime itself and
`scripts/bench-finewine-runtime.sh` measures it.

CI builds and tests the app in
[`.github/workflows/build-finewine.yml`](../.github/workflows/build-finewine.yml), and the whole
runtime in [`build-finewine-full.yml`](../.github/workflows/build-finewine-full.yml).

## Technical architecture

### The app

| Path | What it holds |
|---|---|
| `Sources/FineWineCore` | Everything that isn't interface: prefixes, runtimes, the user's profiles, game fixes, registry files, launch plans, shortcut apps, icon extraction, bottle import, updates. Unit-tested. |
| `Sources/FineWine` | The SwiftUI app: menu bar panel, manager window, settings, update window, the Mac menu bar. |
| `Tests/FineWineCoreTests` | Unit tests for the core library. |
| `Resources/FW_Icon` | The app icon: the Icon Composer document and its PNG exports. |
| `Resources/MenuBarIcon.svg` | The menu bar icon, drawn as a template image. |
| `scripts/build-app.sh` | Builds and assembles the app. |
| `scripts/make-icns.swift` | Makes the `.icns` from one appearance of the icon exports. |
| `scripts/make-ico.swift` | Makes a Windows `.ico` of the icon, which replaces Wine's own logo in the runtime (run by `build-finewine-runtime.sh`). |

The app never links Wine. It starts the runtime's loader as a separate process with an
environment it builds from the runtime's description, the prefix's settings and the program's own
(`LaunchPlan.swift`). Settings that Windows keeps in the registry are written to the prefix's
registry files; the rest are environment variables the patched runtime reads. Prefixes are found
again by a file Wine keeps open in them, which is also how FineWine knows what is running.

The app icon always uses the **dark** appearance of the artwork. `build-app.sh` makes a plain
`.icns` from the dark exports; it does not compile the `.icon` document, because that icon would
switch to the light appearance in light mode.

### The runtime

A native ARM64 Wine with everything a game needs beside it, built by the scripts in
[`scripts/`](../scripts/) from the exact commits named in
[`finewine-sources.lock`](../finewine-sources.lock):

| Layer | What it does | Built by | Our changes |
|---|---|---|---|
| **Wine 12.0-rc1** | The Windows environment, as native ARM64 code (Windows side as ARM64X, plus 32-bit x86) | `build-finewine-runtime.sh` | [`patches/runtime`](../patches/runtime), on top of [`patches/ARM`](../patches/ARM) |
| **FEX** | Runs x64 and 32-bit Windows code inside Wine's ARM64 processes (`xtajit64.dll`, the ARM64EC library; `xtajit.dll` for 32-bit); no Rosetta | `build-fex.sh` | [`patches/fex`](../patches/fex) |
| **DXMT** | Direct3D 10 and 11 on Metal, and NVIDIA's NGX (DLSS) as MetalFX | `build-dxmt.sh` | [`patches/dxmt`](../patches/dxmt) |
| **MoltenVK** | Vulkan on Metal, the default driver; Direct3D 12 reaches it through Wine's vkd3d | `MVK_FLAVOR=finewine build-moltenvk.sh` | [`patches/moltenvk`](../patches/moltenvk): ray tracing, MetalFX |
| **KosmicKrisp** | Mesa's Vulkan driver on Metal, the second Vulkan driver (macOS 26 and later) | `build-kosmickrisp.sh` | [`patches/kosmickrisp`](../patches/kosmickrisp) |
| **vkd3d-proton** | The second Direct3D 12, on KosmicKrisp | `build-vkd3d-proton.sh` | [`patches/vkd3d-proton`](../patches/vkd3d-proton) |
| **DXVK (Direct3D 9 only)** | Direct3D 9 and older on Vulkan | `build-dxvk.sh` | [`patches/dxvk`](../patches/dxvk) |
| **mtld3d** | Direct3D 9 straight to Metal | `build-mtld3d.sh` | [`patches/mtld3d`](../patches/mtld3d) |
| **GLDirect** | OpenGL 1.x on Direct3D 9, for 32-bit OpenGL games | `build-gldirect.sh` | [`patches/gldirect`](../patches/gldirect) |
| **GnuTLS, Nettle, GMP, FreeType** | TLS and fonts for Wine | `build-finewine-deps.sh` | none |
| **SDL2** | Game controllers, each shown to programs in one standard layout | `build-finewine-deps.sh` | none |
| **GLib, GStreamer, FFmpeg** | Video and audio in games, decoded by macOS's own decoders, and by FFmpeg 6.1 for what macOS cannot decode (Windows Media, VP8/VP9, Opus, MPEG-4 Part 2) | `build-finewine-deps.sh` | none |
| **Wine Mono** | Wine's .NET Framework, so prefixes need no download | `build-wine-mono.sh` | none |
| **Small programs of our own** | Steam stand-in, presence and notification helpers, dialog answerer, Paradox dowser stand-in | [`runtime-extras`](../runtime-extras), via `build-finewine-runtime.sh package` | |
| **Steam bridge** | Valve's `lsteamclient`, the `steam.exe` helper and the overlay helper, for games started from the Mac Steam client | `build-steam-bridge.sh` | [`runtime-extras/steam-bridge`](../runtime-extras/steam-bridge), runtime patch 0042 |

What the Wine patches are for:

- **Running on a stock Mac at all.** macOS gives a process no memory below 4 GB and does not
  preserve the x18 register, both of which Windows ARM64 code relies on. Patches 0002 to 0005
  work around both without Apple's entitlement
  ([20-finewine-runtime-spike.md](../docs/project-information/20-finewine-runtime-spike.md)).
- **32-bit programs.** With no memory below 4 GB, a 32-bit program's 4 GB are a window at 1 TB:
  Wine's memory manager and call layer and FEX's generated code add the window's base to every
  32-bit address (patch 0043, FEX patch 0011).
- **16K pages.** macOS uses 16K memory pages where Windows expects 4K; several Wine and FEX
  patches make partial pages behave, and keep the emulator from committing memory it never uses
  ([30-emulator-memory-on-macos.md](../docs/project-information/30-emulator-memory-on-macos.md)).
- **Speed.** MSync (Mach semaphores for Windows synchronisation), a faster search for free
  memory, and measured defaults
  ([22-performance.md](../docs/project-information/22-performance.md),
  [29-performance-analysis.md](../docs/project-information/29-performance-analysis.md)).
- **Behaving like a Mac game.** Full-screen Spaces, Game Mode, the Metal HUD, rounded windows,
  Dock icons, Mac fonts for Chinese, Japanese and Korean text, audio that follows the Mac's
  output device, the Mac's own open and save panels when a program asks for a file
  ([23-behaving-like-a-mac-game.md](../docs/project-information/23-behaving-like-a-mac-game.md),
  [32-mac-file-panels.md](../docs/project-information/32-mac-file-panels.md)).
- **Graphics.** DXMT's window interface, MetalFX upscaling, the GPU a prefix reports, ray
  tracing in MoltenVK, a second Vulkan driver chosen per prefix
  ([21-metal4-and-ray-tracing.md](../docs/project-information/21-metal4-and-ray-tracing.md),
  [37-kosmickrisp-and-vkd3d-proton.md](../docs/project-information/37-kosmickrisp-and-vkd3d-proton.md)).
- **Wine 12.** The move from Wine 11.21 to 12.0-rc1 and what it changed
  ([54-wine-12-rebase.md](../docs/project-information/54-wine-12-rebase.md)).

Game-specific fixes are compiled into the runtime and switched on by settings; nothing is
swapped into a runtime per game.

## Runtimes

A runtime is a Wine build plus a `runtime.json` that says what the build is and how to start it.
The one inside the app is listed first as "Built in"; others are added in Settings > Wine
Runtimes (Add Runtime…, or a download from the releases page):

- A folder with a `runtime.json` beside `bin/` and `lib/` is copied into
  `~/Library/Application Support/FineWine/Runtimes`.
- A folder holding only a `runtime.json` whose `root` names a Wine build elsewhere describes
  that build where it is.
- A plain Wine folder with no description is used where it is, with no FineWine features.

A description can also name the loader and server, library folders, environment variables and
the FineWine features (capabilities) the build has; settings for a feature a runtime lacks are
greyed out. CrossOver's folder is refused as it is, because its `bin/wine` only works with
CrossOver's bottles. The whole format:
[docs/finewine-runtime-format.md](../docs/finewine-runtime-format.md).

When the app brings a newer FineWine runtime than the one a prefix uses, the prefix is asked at a
program's start whether to move to it; the older runtime stays installed, and Configuration can
switch back. See
[56-runtime-releases-and-upgrades.md](../docs/project-information/56-runtime-releases-and-upgrades.md).

## Profiles

A profile is a set of prefix settings saved under a name. None are built in: what a particular
game needs is not a profile's job but a game fix (`GameFixes.swift`), applied by itself in any
prefix while **Known fixes for games** (Configuration > Graphics) is on. For example, `Endfield.exe` gets `-force-d3d11` and keeps
its prefix on MoltenVK. Defaults that suit games in general are FineWine's own: a new prefix is
Windows 11 reporting build 26100 (24H2), with DXMT and the hypervisor flag hidden.

- **Make one** from a prefix that is set up: **Save Settings as Profile…** in its context menu,
  or **Save These Settings as a Profile…** in its Configuration (which takes the settings as
  they are in the editor, applied or not).
- **Use one** when making a prefix (the New Prefix sheet), or switch a prefix to one in its
  Configuration: the profile's settings go into the editor, and **Apply** stores them. A prefix
  remembers its profile and shows it, marked "(changed)" once its settings differ.
- **Share one** as a `.finewine` file (Configuration → Profile → Export Profile). Opening a
  `.finewine` file, or **Import Profile…**, adds it. An imported profile gets an id of its own
  and, if the name is taken, a number after it. A profile carries every setting, the prefix's
  environment variables and DLL overrides included, so check those before sharing.

Profiles are stored one JSON file each in `~/Library/Application Support/FineWine/Profiles`
(files from older versions still load; their game-specific fields are ignored). A `.finewine`
file is the same profile wrapped with a marker and a format version:

```json
{
  "kind" : "finewine-profile",
  "version" : 1,
  "profile" : { "id" : "…", "name" : "My Settings", "settings" : { "windowsVersion" : "win10" } }
}
```

## Development

Set `FINEWINE_HOME` to an absolute path to keep all of FineWine's data (prefixes, runtimes, logs,
shortcut apps) under that folder instead of the real locations:

```bash
FINEWINE_HOME=/tmp/finewine-dev finewine-app/build/FineWine.app/Contents/MacOS/FineWine
```

## Licences

**FineWine itself** (the Swift sources, the interface, the build scripts, `runtime-extras`):
[GNU GPL-3.0-or-later](../LICENSE). The icon artwork is supplied by the project owner, who holds
usage rights for it.

**The patches** are changes to other projects and stay under the licence of the project each one
changes.

**What a built `FineWine.app` contains**, each under its own licence:

| Component | Licence | Upstream |
|---|---|---|
| Wine 12.0-rc1 | LGPL-2.1-or-later | [winehq.org](https://www.winehq.org/) · [source](https://gitlab.winehq.org/wine/wine) |
| FEX | MIT | [FEX-Emu/FEX](https://github.com/FEX-Emu/FEX) |
| DXMT | LGPL-2.1-or-later | [3Shain/dxmt](https://github.com/3Shain/dxmt) |
| LLVM 15 (libraries inside DXMT) | Apache-2.0 with LLVM exceptions | [llvm/llvm-project](https://github.com/llvm/llvm-project) |
| MoltenVK | Apache-2.0 | [KhronosGroup/MoltenVK](https://github.com/KhronosGroup/MoltenVK) |
| KosmicKrisp (Mesa) | MIT | [gitlab.freedesktop.org/mesa/mesa](https://gitlab.freedesktop.org/mesa/mesa) |
| vkd3d-proton | LGPL-2.1, with its linked parts under their own licences | [HansKristian-Work/vkd3d-proton](https://github.com/HansKristian-Work/vkd3d-proton) |
| DXVK (Direct3D 9) | zlib | [doitsujin/dxvk](https://github.com/doitsujin/dxvk) |
| mtld3d | Zlib | [athei/mtld3d](https://github.com/athei/mtld3d) |
| GLDirect 5 (with Mesa 6.0) | MIT | [MrRendroc/gldirect](https://github.com/MrRendroc/gldirect) |
| FFmpeg (decoders only) | LGPL-2.1-or-later | [ffmpeg.org](https://ffmpeg.org/) |
| GnuTLS | LGPL-2.1-or-later | [gnutls.org](https://www.gnutls.org/) |
| Nettle | LGPL-3.0-or-later or GPL-2.0-or-later | [lysator.liu.se/~nisse/nettle](https://www.lysator.liu.se/~nisse/nettle/) |
| GMP | LGPL-3.0-or-later or GPL-2.0-or-later | [gmplib.org](https://gmplib.org/) |
| FreeType | FreeType License or GPL-2.0 | [freetype.org](https://freetype.org/) |
| lsteamclient (Steam bridge) | Steamworks SDK licence | [ValveSoftware/Proton](https://github.com/ValveSoftware/Proton) |
| steam.exe helper (Steam bridge) | BSD 3-Clause | [ValveSoftware/Proton](https://github.com/ValveSoftware/Proton), macOS port from [NotProton](https://github.com/NotProtonNot/NotProton) |

The runtime carries the licences of the libraries `build-finewine-deps.sh` builds (SDL2, GLib,
GStreamer, FFmpeg and the others above), with the source archive and checksum of each, in
`share/finewine/licenses`; vkd3d-proton's are in `lib/vkd3d-proton/licenses`.

The app shows all of these, and every other upstream licence, in **Settings › About**: the texts are
gathered from the pinned sources by `scripts/collect-licenses.py` and shipped in
`Contents/Resources/Licenses` ([doc 60](../docs/project-information/60-about-and-licences.md)).

Windows-side code is compiled with [llvm-mingw](https://github.com/mstorsjo/llvm-mingw), whose
runtime libraries (mingw-w64, compiler-rt, libc++) are linked into those modules under their own
permissive licences.

**Corresponding source.** If you distribute a built app, the LGPL components require their
complete source to be available. For this project that is
[`finewine-sources.lock`](../finewine-sources.lock), which names every upstream by exact commit
or checksum, plus the [`patches/`](../patches) applied to them and the scripts that build them.
GnuTLS, GMP and FreeType (and DXVK) are built from CodeWeavers' published
[CrossOver source archive](https://media.codeweavers.com/pub/crossover/source/), also pinned
there.

FineWine contains nothing of CrossOver's own code, Apple's Game Porting Toolkit or any game.

## Credits

FineWine exists because of these projects:

- **[Wine](https://www.winehq.org/)** — the foundation. FineWine links to
  [WineHQ's donation page](https://www.winehq.org/donate) from its settings.
- **[FEX-Emu](https://fex-emu.com/)** ([source](https://github.com/FEX-Emu/FEX)) — x64
  emulation on ARM64.
- **[DXMT](https://github.com/3Shain/dxmt)** by Feifan He — Direct3D 10/11 on Metal.
- **[MoltenVK](https://github.com/KhronosGroup/MoltenVK)** by the Khronos Group — Vulkan on
  Metal — and **[SPIRV-Cross](https://github.com/KhronosGroup/SPIRV-Cross)**, its shader
  translator.
- **[vkd3d](https://gitlab.winehq.org/wine/vkd3d)** — Direct3D 12 on Vulkan, part of Wine — and
  **[vkd3d-proton](https://github.com/HansKristian-Work/vkd3d-proton)**.
- **[Mesa](https://mesa3d.org/)** — KosmicKrisp, its Vulkan driver on Metal.
- **[DXVK](https://github.com/doitsujin/dxvk)**, **[mtld3d](https://github.com/athei/mtld3d)**
  and **[GLDirect](https://github.com/MrRendroc/gldirect)** — the older Direct3D and OpenGL paths,
  with Siliconium's work on GLDirect.
- **[llvm-mingw](https://github.com/mstorsjo/llvm-mingw)** by Martin Storsjö and
  **[LLVM](https://llvm.org/)** — the Windows compiler.
- **MSync** by Zebediah Figura and Marc-Aurel Zent — Windows synchronisation on Mach
  semaphores (runtime patch 0001).
- **[CodeWeavers](https://www.codeweavers.com/)** — for the Mac work they contribute to Wine
  and for publishing the sources CrossOver is built from.
- **[GnuTLS](https://www.gnutls.org/)**, **[Nettle](https://www.lysator.liu.se/~nisse/nettle/)**,
  **[GMP](https://gmplib.org/)** and **[FreeType](https://freetype.org/)**.
- **[Valve](https://github.com/ValveSoftware/Proton)** — `lsteamclient` and the Steam helper,
  from Proton — and **[NotProton](https://github.com/NotProtonNot/NotProton)** and
  **[Bridgeplay](https://github.com/raymondchins/Bridgeplay)**, whose macOS ports of them the
  Steam bridge uses and whose Steam Play support it relies on.
- **[dw-proton / Dawn Winery](https://dawn.wine/)** — the Linux work on these games that showed
  what they need.
