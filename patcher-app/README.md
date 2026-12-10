# FineWine Patcher.app

A minimal macOS app (macOS 15 or later) that turns a copy of **CrossOver 26.3** into the patched
build that runs **Arknights: Endfield** on Apple Silicon. It is the GUI equivalent of
[`scripts/swap-into-crossover.sh`](../scripts/swap-into-crossover.sh)'s core module swap. It
also handles the experimental **CrossOver ARM** preview (see
[CrossOver variants](#crossover-variants-x64-and-arm-experimental)).

**Apple's Game Porting Toolkit is never bundled or redistributed** (it is evaluation-only
software). The optional GPTK4 step reads the DMG *you* mounted, under Apple's own license; if
you skip it, the patched app keeps CrossOver's bundled D3DMetal 3.0. See
[docs/graphics-performance.md](../docs/graphics-performance.md) for the GPTK4 background.
MoltenVK **is** bundled (it is Apache-2.0), since the game's Vulkan/DXVK/vkd3d paths use it.

**End users need no developer tools** — the `lib64` rpath is baked into the payload at app-build
time, so at patch time the app only uses `codesign`, `ditto` and `xattr`, which ship with macOS.

## Contents

- [What patching does](#what-patching-does)
- [Using the app](#using-the-app)
  - [Main window](#main-window)
  - [Automated Setup](#automated-setup)
  - [Menu bar](#menu-bar)
  - [Bottle Settings](#bottle-settings)
  - [Metal HUD](#metal-hud)
  - [Mod Framework (EFMI)](#mod-framework-efmi)
  - [Steam / NotProton](#steam--notproton)
  - [Sikarugir Engine](#sikarugir-engine)
- [Per-run anonymous usage statistics](#per-run-anonymous-usage-statistics)
- [CrossOver variants: x64 and ARM (experimental)](#crossover-variants-x64-and-arm-experimental)
- [Building the app](#building-the-app)
- [Technical architecture](#technical-architecture)
- [Licences](#licences)
- [Credits](#credits)

## What patching does

1. Copies your `CrossOver.app` into a staging folder (the original is never touched).
2. Swaps in the pre-built patched modules bundled inside the app, keeping `.cxorig` backups:
   * the Wine modules — `ntdll.so`, `winemac.so` and its Windows half `winemac.drv`,
     `dwmapi.dll`, `kernel32.dll`, `ntoskrnl.exe`, `lsass.exe`, `wineboot.exe`, `rundll32.exe`,
     and `wineserver` (installed at both `bin/wineserver` and
     `CrossOver-Hosted Application/wineserver`)
     (`lsass.exe` is added: stock CrossOver has none, and the new ACE-CORE driver requires it;
     `wineserver` must be swapped too — its server protocol has to match the patched `ntdll.so`,
     otherwise every wine process dies with a `version mismatch` before any window appears;
     `rundll32.exe` is swapped because the stock one shows a visible helper window that
     hangs/fails bottle creation on macOS 26 — WineHQ bug 59595)
   * `lib64/libMoltenVK.dylib` (built by [`scripts/build-moltenvk.sh`](../scripts/build-moltenvk.sh))

   The ARM variant swaps a different set; see [CrossOver variants](#crossover-variants-x64-and-arm-experimental).
3. *(Optional)* Installs **GPTK4 / D3DMetal** from a copy **you** supply — a mounted
   *"Evaluation environment for Windows games …"* DMG, a CrossOver 27 app, or a folder you
   pick. `lib64/apple_gptk/external/` is replaced, and so is `lib64/apple_gptk/wine/` with the
   D3DMetal DLLs that came with it (the DMG's `redist/lib/wine/`), so the whole
   D3D11/D3D12/DXGI/DLSS stack upgrades as a matched set and no `lib/wine/...` DLL is touched.
   D3DMetal 4.0b3+ is refused without those DLLs: over CrossOver's 3.0 DLLs it crashes every
   DirectX 11 program. Keeps CrossOver's copies as `external.cxorig` and `wine.cxorig`.
   A copy patched before this (a 4.0b3 framework over the 3.0 DLLs) is flagged in the main
   window with a **Repair D3DMetal** button, and Automated Setup repairs it on its own: it
   installs the matching DLLs from a mounted GPTK DMG or a CrossOver 27 app, or else restores
   CrossOver's bundled D3DMetal 3.0.
4. Re-seals the whole bundle with an ad-hoc signature and removes quarantine. (Just stripping
   the seal gets the copy reported as *damaged* and its binaries killed, because a copy made by
   a downloaded app carries `com.apple.provenance` — see
   [docs/05](../docs/project-information/05-swapping-into-crossover.md#code-signing-after-modification-apple-silicon-specifics).)
5. Verifies the swap (sizes, `ntdll.so` signature, the `lib64` rpath D3DMetal needs, the
   installed GPTK4 files if selected, and the bundle signature).
6. Moves the patched app into place (`CrossOver_Endfield_Patch.app`, or
   `CrossOver_Endfield_Patch_ARM.app` for the ARM variant); an existing copy macOS won't let it
   delete goes to the Trash.

## Using the app

### Main window

| Control | What it does |
|---|---|
| Drop zone / **Change…** | Pick the `CrossOver.app` to patch (drop it, or choose it). The app detects x64 or ARM from its layout and disables patching for anything it doesn't recognise. |
| **Apple GPTK** picker, **Rescan**, **Choose…**, **Download…** | Pick a GPTK4 / D3DMetal 4 source (a mounted DMG, a CrossOver 27 app, or a `redist/lib/external` folder), or **Keep CrossOver's bundled D3DMetal**. Hidden for ARM, where D3DMetal is x86_64-only. |
| **Create Patched Copy…** | Runs the six steps above in a progress dialog. If the selected CrossOver's version differs from the one the modules were built for, a **CrossOver version mismatch** dialog asks first (**Patch Anyway**). |
| **Automated Setup…** | The one-click path: patched copy, bottle and installer. See below. |
| **Repair D3DMetal** | Shown only when a patched copy has a D3DMetal framework and DLLs that don't match. |
| **Licenses…** | The licences of everything in the app, offline. |
| **Buy CrossOver…** | Opens CodeWeavers' store. |

### Automated Setup

**Automated Setup…** (next to *Create Patched Copy…*) uses the CrossOver selected on the main
page and:

1. **Creates the patched copy** — `/Applications/CrossOver_Endfield_Patch.app` (falling back to
   `~/Applications` if `/Applications` isn't writable) with the same module swap, re-seal and
   verification as "Create Patched Copy…". An existing patched copy is reused; a *Re-create* toggle
   rebuilds it. The embedded patch is covered by the setup's single statistics question at the end,
   not a separate one.
2. **Graphics (optional)** — keep CrossOver's bundled D3DMetal or install **Apple's GPTK4 /
   D3DMetal 4**. The wizard links to Apple's GPTK page (you download it yourself — it is never
   bundled), detects a mounted *“Evaluation environment for Windows games …”* DMG, and lets you
   Rescan / Choose a redist folder. Picking a GPTK on a reused copy re-creates it so the new
   D3DMetal is installed.
3. **Installer** — opens the official Endfield download page (global or China) and asks you to
   select the `GRYPHLINK_….exe` you downloaded.
4. **Bottle settings** — every default is editable:
   * bottle name (default `Arknights Endfield`; existing names and CrossOver's forbidden
     characters are rejected),
   * graphics backend (D3DMetal by default, plus DXMT / DXVK / WineD3D / automatic),
   * MSync on/off (on by default),
   * the backend's upscaler toggle (MetalFX for D3DMetal, NVEXT for DXMT),
   * Apple's Metal Performance HUD (off by default).
5. **Create and install** — creates the bottle with the patched app's own `cxbottle`
   (`win11_64`, the same keys `scripts/create-bottle.sh` writes), starts the installer through the
   direct `bin/wine --bottle … --cx-app` path, and — when the installer exits — runs
   `cxmenu --install` so GRYPHLINK appears in the bottle's page.

The wizard writes a log of every command and its output to `~/Library/Logs/FineWinePatcher/`
(`bottle-…`, `installer-…`, `cxmenu-…`), reachable from the finished screen (**Show Logs**).

**Order matters.** The wizard creates the bottle with the *patched* app on purpose: CrossOver bakes
the creating app's bundle identifier into program launchers, so a bottle created by the stock app
keeps opening the stock app. Delete stubs the stock app created (`~/Applications/CrossOver/…`)
before re-creating them from the patched copy.

### Menu bar

| Menu | Item | Opens |
|---|---|---|
| Tools | **Bottle Settings…** | [Bottle Settings](#bottle-settings) |
| Tools | **Mod Framework (EFMI)…** | [Mod Framework (EFMI)](#mod-framework-efmi) |
| Tools | **Steam / NotProton…** | [Steam / NotProton](#steam--notproton) |
| Tools | **Sikarugir Engine…** | [Sikarugir Engine](#sikarugir-engine) |
| Tools | **Metal HUD…** | [Metal HUD](#metal-hud) |
| Language | System Default, English, 简体中文, 繁體中文, 日本語, 한국어, العربية | switches the app's language at once |

Each Tools item opens its own window; none of them is needed to patch.

### Bottle Settings

**Tools → Bottle Settings…** edits a bottle's `[EnvironmentVariables]` in `cxbottle.conf` so you
don't have to:

| Section | Settings and buttons |
|---|---|
| Graphics & Performance | graphics backend (D3DMetal, DXMT, DXVK, WineD3D, Automatic); MSync (`WINEMSYNC`); the backend's upscaler (MetalFX / NVEXT); Metal Performance HUD (`MTL_HUD_ENABLED`); D3DMetal FPS cap (`D3DM_MAX_FPS`: uncapped, 60, 120); **Apply**; **Stop Bottle** (stops the bottle's Wine processes so the settings take effect) |
| Repair Endfield White Screen | **Reset V-Sync to On**: if Endfield opens to a white screen after V-Sync was turned off on DXMT, sets its saved V-Sync key in `user.reg` back to on |
| Dock Shortcut | **Create App Alias** / **Recreate App Alias**, **Reveal in Finder**, **Remove**: an `Arknights Endfield.app` in `~/Applications` that opens the Gryphline launcher through the patched CrossOver, built like CrossOver's own shortcuts (its Menu Helper, the bottle's tag, the bottle settings in `LSEnvironment`). One Dock icon; Wine sub-processes share its tile |
| Upgrade to GPTK4 / D3DMetal 4 | GPTK source picker, **Rescan**, **Download…**, **Upgrade GPTK In Place**: installs GPTK4 into an already-patched copy without re-running the whole patch |

### Metal HUD

**Tools → Metal HUD…** writes Apple's `MTL_HUD_ENABLED=1` into the selected bottle's
`cxbottle.conf` `[EnvironmentVariables]`. CrossOver injects those Unix variables into every
Wine process in the bottle, so the overlay follows **Endfield.exe**, Gryphline's **Games.exe** /
**Launcher.exe**, XXMI, and anything else in that bottle that talks to Metal (D3DMetal, DXMT, or
MoltenVK). Matching macOS launcher stubs (name or Info.plist pointing at those EXEs) get the same
key in `LSEnvironment`. Off by default; **Disable HUD** removes it. The window also sets a
D3DMetal frame rate limit (`D3DM_MAX_FPS`) and has a **Stop Bottle** button that stops the
bottle's processes so the change takes effect. The same opt-ins exist on the shell side:
`METAL_HUD=1 MAX_FPS=60 ./scripts/create-bottle.sh`, or
`scripts/swap-into-crossover.sh --metal-hud --skip-app-patch`.

### Mod Framework (EFMI)

**Tools → Mod Framework (EFMI)…** hosts an independent **bottle-side** phase that makes the
**XXMI Launcher / EFMI** mod stack work: it writes 3DMigoto's own chain-load option,

```ini
[System]
proxy_d3d11 = <the backend d3d11.dll inside the patched app>
```

into EFMI's `d3dx.ini`, so the mod's `d3d11.dll` hands off to this app's **D3D11→Metal backend**
instead of Wine's wined3d. (Why this is needed at all — 3DMigoto resolves its "original" as
`C:\Windows\system32\d3d11.dll`, which under CrossOver is wined3d on *every* backend — is
documented in [docs/mod-injection/](../docs/mod-injection/07-load-ordering-and-chaining.md).)

The window resolves the bottle, EFMI folder and chain target up front, shows them (**Choose
Bottle…**, **Choose EFMI…**, **Reset to Auto**), and applies on demand with its **Apply** button —
runnable at any time, independently of the main window's CrossOver patch (that app only has to
exist so the chain has a target). **Revert** undoes it. Installing XXMI Launcher + EFMI *into*
the bottle is still a manual step done in the bottle itself; this window only configures the
chain once they are present.

What it does, in order:

1. Reads the bottle's graphics backend from `cxbottle.conf`
   (`CX_ACTIVE_GRAPHICS_BACKEND`, falling back to `CX_GRAPHICS_BACKEND`). A bottle on
   **wined3d** (no backend) needs no chain and the phase reports that.
2. Finds the EFMI folder (XXMI Launcher's `XXMI Launcher Config.json` → its default
   `%APPDATA%\XXMI Launcher\EFMI` → or you pick it).
3. Backs up `d3dx.ini` → `d3dx.ini.cxorig` (once), then sets `proxy_d3d11` inside `[System]`
   **only** — everything else in the file stays byte-identical, and the shipped
   `;proxy_d3d11=…` example line is kept.
4. Verifies the edit and writes a `d3dx.ini.finewine-chain` state file (app path, backend, mode,
   target, SHA-256, date) so re-runs and reverts know what they did.

Guarantees:

- **Idempotent** — re-running with the same app + backend changes nothing.
- **Byte-exact revert** — "Revert" removes only the two added lines and restores any line the
  apply replaced (recorded in the state file as `replaced_line`); if XXMI has since rewritten
  `d3dx.ini`, the pre-chain backup is used instead.
- **Backend-aware** — if you switch the bottle's backend (`d3dmetal` ↔ `dxmt` ↔ `dxvk`), re-running
  rewrites the target.
- **No CrossOver files are bundled or shipped** — the backend `d3d11.dll` is referenced at its
  location inside *your* patched app (or, when the bottle has no `Z:` mapping, copied from it into
  the EFMI folder as `d3d11_cx.dll`). It is never included in the app payload or a release.
- It never changes the bottle's `CX_GRAPHICS_BACKEND`; it adapts to it.

The same feature is available from the shell, either with flags or environment variables
(a flag always wins over its env var):

```bash
scripts/swap-into-crossover.sh --mod-chain --skip-app-patch --bottle "Arknights Endfield"   # apply
scripts/swap-into-crossover.sh --mod-chain-revert --skip-app-patch                          # undo
```

Other flags: `--app PATH` (patched app to chain against), `--importer PATH` (explicit EFMI
folder), `--chain-mode path|copy`, `--bottles-root PATH`, plus the app-patch flags
(`--src-app`, `--dest-app`, `--gptk-dir`, `--skip-gptk`, `--skip-mvk`). `--help` has the full
list; the env equivalents (`MOD_CHAIN`, `MOD_BOTTLE`, …) are documented in the script header.

After applying, verify with experiment **L3** in
[docs/mod-injection/06-experiment-plan.md](../docs/mod-injection/06-experiment-plan.md): launch
Endfield via XXMI and check `d3d11_log.txt` for *"Proxy loading active, Forcing
load_library_redirect=0"*. Note that XXMI rewrites `d3dx.ini` when it updates EFMI
(`overwrite_ini=True`), so re-run the phase (or disable that option in XXMI) after an update.

### Steam / NotProton

**Tools → Steam / NotProton…** registers the patched CrossOver with
[NotProton](https://github.com/NotProtonNot/NotProton) and Steam Play (**Register with Steam**,
**Choose Patched App…**):

| Step | Where |
|---|---|
| Runner registration: a copy of your FineWine-patched CrossOver | `~/Library/Application Support/notproton/runners/crossover-finewine-26.3/CrossOver` |
| Steam compatibility tool manifest and launch bridge | `~/Library/Application Support/Steam/compatibilitytools.d/notproton-finewine-rosetta/` |
| Endfield defaults: `CX_GRAPHICS_BACKEND=d3dmetal`, `D3DM_ENABLE_METALFX=1`, `WINEMSYNC=1`, `ROSETTA_ADVERTISE_AVX=1` | NotProton's defaults-override file for the runner |
| **Unregister from Steam** removes the tool entry and runner; **Re-register / Update** writes them again | — |

CLI equivalent: [`scripts/notproton-register.sh`](../scripts/notproton-register.sh). Full guide:
[docs/notproton.md](../docs/notproton.md).

### Sikarugir Engine

**Tools → Sikarugir Engine…** installs a FineWine engine into
[Sikarugir](https://github.com/Sikarugir-App/Sikarugir) (free Wineskin successor;
`brew install --cask sikarugir-app/sikarugir/sikarugir`), so Arknights: Endfield (including the
Steam version) can run in a Sikarugir wrapper without a CrossOver licence:

- **Install Engine** looks for `WS12WineFineWine26.3.0_1.tar.xz` in `~/Downloads` and
  `~/Desktop` (or **Choose Tarball…**) and extracts it into
  `~/Library/Application Support/Sikarugir/Engines/`.
- **Remove Engine** takes the engine out again.

The engine tarball is not bundled with the patcher, and this repository has no script that builds
it: `scripts/build-wine.sh` builds only the modules swapped into CrossOver, not a Wine that runs on
its own. The tarball must hold a complete Wine build as one top-level folder with `bin/wine` inside
it.

## Per-run anonymous usage statistics

There is no telemetry checkbox and no persistent reporting setting. When a **patch run** or an
**Automated Setup run** finishes — whether it succeeded or failed — the patcher shows a dialog
asking whether you want to send an anonymous report for **that run only**. The dialog includes the
exact JSON payload, an explanation of why it helps, and a list of what is never collected. Nothing
is sent automatically; the report is posted only if you choose **Send Statistics**. Choosing
**Don't Send** closes the dialog without contacting the statistics endpoint.

**Why this helps.** Release download counts cannot tell us whether the patch worked, which macOS
or CrossOver version failed, or which step breaks most often. These per-run reports let us see
failure rates and timings across real machines, so we can prioritise the compatibility and
performance fixes that actually affect players.

**What is collected.** Each report contains only:

| Field | Example | Purpose |
|---|---|---|
| `app` | `endfield-finewine-patcher` | Identifies the client |
| `event` | `patch_succeeded`, `patch_failed` | Whether the run completed |
| `appVersion` | `1.2.4` | Correlate problems with a release |
| `osMajor` | `26` | Find macOS-version-specific breakage |
| `metadata` | `gptk=true`, `duration_seconds=42`, `failed_step=3`, `cross_over_build=39832` | Diagnose the path, failing step and the exact CrossOver build |
| `logs` | *(Automated Setup only)* redacted excerpts | Show what actually failed during bottle creation / the installer |

`cross_over_build` is the source CrossOver's `CFBundleVersion` (for example `39832`). CrossOver
point builds that all report `26.3` can ship different Wine modules — the reason the patcher has to
swap `wineserver` as well — so the build number is the field that tells two reports apart. It is a
software version, not a machine or user identifier.

Automated Setup reports additionally carry `setup_backend`, `setup_msync`, `setup_upscaling` and
`installer_status` (`started` / `exited:<code>`), plus **redacted excerpts of that run's logs**
(`~/Library/Logs/FineWinePatcher/bottle-…`, `installer-…`, `cxmenu-…`). Each excerpt is capped
(4 000 characters per log, 12 000 in total, newest lines kept), and every line passes through a
redactor *before* the preview is built:

| Redacted | Becomes |
|---|---|
| Your home folder, macOS and Windows user names, other users' profiles | `~`, `<user>` |
| The bottle name (and the bottle path) | `<bottle>` |
| Host name (including `host.local`) | `<host>` |
| E-mail addresses | `<email>` |
| IP and MAC addresses | `<ip>`, `<mac>` |
| UUIDs, JWTs, `Bearer …` tokens, `token=…`/`password=…` values, long hex blobs | `<uuid>`, `<token>`, `<hash>`, `<redacted>` |
| Temporary folders, volume names, CrossOver's `Registered to:` line | `<tmp>`, `<volume>`, `<redacted>` |

Redaction is best-effort — automatic filtering cannot catch everything, so the dialog shows the
**exact** redacted payload and asks you to review it before sending. A patch report never includes
logs.

The collector is `https://endfield-fine-wine.lovable.app/api/statistics`. The request is a
best-effort HTTPS POST; there is no retry or offline queue.

**Preview — exactly what would be sent.** The confirmation dialog displays the pretty-printed
JSON built from the same encoder used by the send action, so the preview cannot drift from the
actual payload. It is shown before the Send Statistics button can be used.

After you choose **Send Statistics**, the app shows a thank-you dialog with a short confetti
celebration to acknowledge your contribution to the project.

Every patcher build runs `scripts/check-telemetry-privacy.py` plus the telemetry unit tests. The
build fails if anything can be sent automatically, if a send action appears outside the
user-confirmed dialog, if the event or metadata allowlist grows, or if the preview/disclosure
disappears.

**What is never sent.** Your home folder or user names, the bottle name, the host name, e-mail
addresses, IP/MAC addresses, UUIDs, tokens and similar identifiers (all replaced with placeholders
before the preview is built), game or account data, or a persistent identifier. The statistics
server can still observe ordinary network metadata such as the source IP address, as with any
HTTPS request.

Download totals remain release-host metrics; actual patch usage is measured only from reports the
user explicitly chooses to send.

## CrossOver variants: x64 and ARM (experimental)

One patcher handles both CrossOver products. It **detects the variant from the selected app's
layout** and installs the matching payload — the x64 path is never affected by the ARM payload
and vice-versa:

| | x64 | ARM |
|---|---|---|
| app | CrossOver 26.x | CrossOver ARM (27 preview) |
| host Wine | x86_64 under Rosetta 2 | **native aarch64, no Rosetta** |
| Wine tree | `lib/wine/x86_64-unix` | `lib/wine/aarch64-unix` host · `x86_64-windows` game PE · `aarch64-windows` wineboot/lsass |
| host libs | `lib64/…` | `lib/aarch64/…` |
| ntdll rpath | `@loader_path/../../../lib64` | `@loader_path/../../../lib/aarch64` |
| D3DMetal | `lib64/apple_gptk` | `lib/apple_gptk` |
| payload | `Resources/payload/` | `Resources/payload/arm/` |
| patched copy | `CrossOver_Endfield_Patch.app` | `CrossOver_Endfield_Patch_ARM.app` |

Detection is structural: an app carrying `lib/wine/aarch64-unix/ntdll.so` is the ARM variant,
otherwise an app with `lib/wine/x86_64-unix/ntdll.so` + `lib64/libMoltenVK.dylib` is x64.
Selecting an unrecognized app disables patching.

**ARM needs no Rosetta 2, but only in an `arm64` bottle.** CrossOver ARM also ships a full x86_64
Wine tree, and its `bin/wine` runs a default `win64` bottle on that tree under Rosetta. Only a
bottle created with `cxbottle --winearch arm64` uses the aarch64 host, with FEX emulating x86_64
Windows code inside native processes. So for an ARM source the patcher:

- skips the Rosetta 2 step when patching and in the Automated Setup preflight,
- applies two byte fixes to CrossOver ARM's `ntdll.dll`, without which the game freezes at the logo
  or crashes or hangs loading into the world: bounds-clamped `EcCodeBitMap` lookups (9 bytes) and the
  missing `!func` check in `RtlWalkFrameChain` (16 bytes). A third edit makes `IsWow64Process2`
  report an emulated x64 process as AMD64 on ARM64. See
  [17-arm-logo-freeze.md](../docs/project-information/17-arm-logo-freeze.md) and
  [19-arm-wine-11.21.md](../docs/project-information/19-arm-wine-11.21.md#the-world-load-crash-rtlwalkframechain),
- makes the x64 emulator report the Mac's CPU name instead of `Unknown ARM CPU`, and sets new
  bottles to clear CPUID's hypervisor bit (`FEX_HIDEHYPERVISORBIT=1`; see doc 19),
- creates `arm64` bottles, set to report Windows 11 24H2 (build 26100),
- hides GPTK and D3DMetal, which are x86_64-only even in CrossOver ARM (DXMT is the default),
- names the copy `CrossOver_Endfield_Patch_ARM.app`, and only reuses a copy of the same variant,
- gives it the bundle ID `com.codeweavers.CrsEF.ARM`, so shortcuts open the right copy when both
  variants are installed. CrossOver's helpers hardcode the ID in a fixed-size slot, so it has to
  stay 25 characters, which rules out `com.codeweavers.CrossOvEF.ARM`.

Both variants replace the `Menu Helper` binaries in the launcher template with a script that runs
the launcher's own command, so a shortcut always opens the copy its bottle was set up with. See
[05-swapping-into-crossover.md](../docs/project-information/05-swapping-into-crossover.md).

A bottle created any other way runs CrossOver's unpatched x86_64 tree, and the ARM payload never
loads.

**The ARM payload is experimental.** CI builds it with every app build (the `moltenvk-arm` and
`build-wine-arm` jobs in `build-wine.yml`), and the app job fails without it. It holds
`ntoskrnl.exe`, `rundll32.exe`, `wdfldr.sys` and `nsi.dll` (ARM64X, because the x64 game process
loads it), built from `patches/ARM` on public Wine 11.21, plus `fwalpha.dylib` (below) and the
patched MoltenVK built for arm64, which replaces CrossOver ARM's stock 1.2.10. The other PE
modules are ARM64, because an `arm64` bottle only loads `aarch64-windows`. They run inside stock
CrossOver ARM, which keeps its own `ntdll.so` and `wineserver`:

- CodeWeavers has not published CrossOver ARM sources. Swapping `ntdll.so` fails with a protocol
  version mismatch, and swapping `wineserver` too leaves CrossOver's other modules unable to start.
- The PE modules must be built from the Wine release the CrossOver ARM build is based on (11.21
  for preview 20261111; check with `strings …/aarch64-unix/ntdll.so | grep wine-1`). `ntoskrnl.exe`
  sends requests to CrossOver's wineserver by number, and Wine 11.18 shifted every one it uses.
- `nsi.dll` carries `patches/ARM` 0014: a cancelled `CancelIPChangeNotify` is waited for, which
  fixed a crash after login.
- `fwalpha.dylib` fixes the launcher's black margin (x64 patch 0009). CrossOver ARM's `winemac.so`
  can't be rebuilt, so the patcher adds a load command for the library to it, and the library makes
  the launcher's Metal views and window non-opaque at runtime, in `Games.exe` only.
- So the `ntdll.so` patches (the Rosetta fixes and `msync`) don't apply here. The `kernel32`
  dispatcher spoof is `#ifdef __x86_64__`, so it doesn't apply to an ARM64 module either.
- Whether ACE's x86_64 driver can load in an ARM64 `winedevice.exe` is still an open question.

The load-bearing `#ifdef __x86_64__` dispatcher spoof is absent on the aarch64 unix side, so
whether the ARM variant gets past ACE is the open question — it is *not* expected to behave like
x64. ARM modules are built by a **separate pipeline**,
[`scripts/build-wine-arm.sh`](../scripts/build-wine-arm.sh), so the known-good x64 build is
untouched; the app simply reports "no ARM payload" until one is built and staged. The pipeline
can take the **CrossOver ARM source** (`CX_ARM_VER=…`) so the module ABI matches the app; until
CodeWeavers publishes preview sources it uses upstream Wine (`ARM_WINE_TAG`, default
`wine-11.21`).

**There is no public CrossOver ARM source tarball** — only `crossover-sources-26.3.0.tar.gz`
(the x64 base) is published, and every preview version string 404s on
`media.codeweavers.com`. CodeWeavers is **upstreaming the native-ARM64 Wine support to Wine**
itself (FEX for i386/x86_64 emulation; Brendan Shanks, wine-devel, Aug 2026), so the correct
long-term source for the ARM pipeline is **upstream Wine at the CrossOver ARM base**, not a
CrossOver-only tree — `scripts/build-wine-arm.sh check` against the newest Wine you can as those
MRs land.

**FEX is not a separate layer in CrossOver ARM.** CrossOver's x86/x86_64 emulation is not a
standalone `FEXLoader` (the Linux model): FEXCore is compiled *into* Wine's own modules —
`xtajit64.dll` (`aarch64-windows` PE, ~3.8 MB, carries `FEXJIT`/`fex-emu`) plus the Wine-side
unixlibs `libwow64fex.so` / `libarm64ecfex.so` that service FEX's host callbacks (mmap, JIT, TSO
control). Upstream Wine's `dlls/xtajit64` is only a stub (`x64 emulation not implemented`), so a
plain upstream Wine build has **no** x86 emulation at all. The ARM payload therefore does **not**
build or bundle FEX: the patched modules run *on top of* the FEX-embedded `xtajit64.dll` already
inside your CrossOver app. Building FEX separately only makes sense for a **full ARM Wine
engine**; that is what FineWine's own runtime does (`scripts/build-fex.sh`, see
[finewine-app/README.md](../finewine-app/README.md)).

`scripts/build-wine-arm.sh check` reports how far `patches/ARM` gets against whatever source you
point it at. All 17 apply to Wine 11.21. The `msync` patches can't apply to upstream at all,
because `dlls/ntdll/unix/msync.c` is a CrossOver-only file, so a faithful full build still needs
the real CrossOver ARM sources.

## Building the app

Requires the Xcode Command Line Tools only (no Xcode):

```bash
# 1. Build the patched Wine first (once) — produces build/wine-build64
./scripts/build-wine.sh all

# 2. Build the patched MoltenVK (once) — produces build/moltenvk-out
./scripts/build-moltenvk.sh all

# 3. Build the app around them
./patcher-app/scripts/build-app.sh
open "patcher-app/build/FineWine Patcher.app"
```

For a complete local build of either variant in one step, use `scripts/build-local.sh`:

```bash
./scripts/build-local.sh        # both variants (default)
./scripts/build-local.sh x64    # x64 only
./scripts/build-local.sh arm    # ARM only, reusing the x64 payload already in build/
```

It runs the commands below as needed, skips any stage whose output is up to date (`FORCE=1`
rebuilds), and verifies the finished app (`scripts/verify-app-payload.py`). `ARM_MODE=stock`
copies CrossOver ARM's own unmodified modules instead of building `patches/ARM`, and `ARM_APP`
names the CrossOver ARM to copy from. By hand: to also bundle the ARM payload, as CI does,
build it with the separate pipeline first; `build-app.sh` stages `build/wine-arm-payload`
automatically when it exists:

```bash
# the arm64 MoltenVK first: the ARM payload includes it
MVK_ARCH=aarch64 ./scripts/build-moltenvk.sh all
# the ARM Wine modules (upstream Wine at ARM_WINE_TAG, default wine-11.21) + launcher-alpha library
./scripts/build-wine-arm.sh all
./patcher-app/scripts/build-app.sh
```

`build-app.sh` reads these variables:

| Variable | Default | Meaning |
|---|---|---|
| `PAYLOAD_DIR` | `build/wine-build64` | where the Wine modules come from: the `build-wine.sh` output tree or a flat directory with the modules. If it is missing, `dist/endfield-wine-modules` or the modules archive of a GitHub release is used |
| `MOLTENVK_DIR` | `build/moltenvk-out` | where `libMoltenVK.dylib` comes from (a copy inside `PAYLOAD_DIR` also works) |
| `ARM_PAYLOAD_DIR` | `build/wine-arm-payload` | the ARM payload; absent means an x64-only build |
| `VERSION` | `1.1.0` | `CFBundleShortVersionString` (the release workflow sets it) |
| `CODESIGN_ID` | `-` (ad-hoc) | a real signing identity, for notarizable builds |
| `ALLOW_MISSING_PAYLOAD=1` | off | a payload-less smoke-test build that refuses to patch |

### App icon

`build-app.sh` bakes in `Resources/AppIcon.icns` (a committed file). To regenerate it after
changing the source art, run `scripts/make-appicon.sh` — it renders the full macOS size set from
`Resources/appicon/appicon-source.png` with Apple tools only (`swift` + `iconutil`, no
third-party image libraries), centering the artwork on a transparent square with a 6% margin
(`MARGIN=…` to change). If `AppIcon.icns` is absent, the app simply builds without a custom icon.

## Technical architecture

The patcher is a SwiftUI app with the patched modules inside it. It does not build anything on
the user's Mac: it copies CrossOver, swaps modules in the copy, signs it again and checks the
result ([What patching does](#what-patching-does)).

**Where the modules come from.** [`scripts/build-wine.sh`](../scripts/build-wine.sh) builds
CodeWeavers' published CrossOver 26.3 Wine source with [`patches/x64`](../patches/x64) applied:

- `stage1-macos` — our fixes for macOS: two Rosetta 2 signal-handling bugs (a multi-byte
  `0F 1F` NOP that Rosetta rejects, and a privileged `mov cr3` it mis-reports), MSync fixes, a
  hidden `rundll32` window, the launcher's black margin, swapchain surface reuse, `pipe2` on
  older macOS, and Dock icons.
- `stage2-dwproton` — the anti-cheat support ported from dw-proton: `ntoskrnl.exe` backports,
  the `KiUser*Dispatcher` handling and the timing changes, plus `ace-core/`: the imports the
  ACE-CORE driver asks for and an `lsass.exe` stub.
- `moltenvk` — changes to MoltenVK, built by [`scripts/build-moltenvk.sh`](../scripts/build-moltenvk.sh).

Only the modules those patches touch are swapped; everything else in the copy is CrossOver's
own. `wineserver` goes with `ntdll.so` because their protocol must match, and `ntdll.so` gets an
rpath to `lib64` so D3DMetal can load. The module list lives in `PatcherEngine.swift`
(`modules` per variant); `scripts/verify-app-payload.py` checks a built app against it. The
full account is in [docs/technical.md](../docs/technical.md), each patch is described in
[patches/README.md](../patches/README.md), and the history is in
[docs/project-information/](../docs/project-information/).

### Source layout

```
Package.swift                     SwiftPM manifest (macOS 15+)
Sources/FineWinePatcher/
  FineWinePatcherApp.swift        app entry: main window, Tools and Language menus, Tools windows
  ContentView.swift               the main window (CrossOver, GPTK, patch, Automated Setup, Repair D3DMetal)
  PatchProgressView.swift         the "Create Patched Copy…" dialog the patch runs in
  PatchProgressViews.swift        the shared step-checklist and error views
  PatcherEngine.swift             the patch steps (mirrors swap-into-crossover.sh), per-variant module
                                  lists, the mod-chain phase
  RosettaSupport.swift            installs Rosetta 2 when an x64 patch needs it
  D3DMetalRepair.swift            finds and repairs mismatched D3DMetal framework + DLLs
  ArmNtdllFix.swift               the ARM ntdll.dll byte fixes (logo freeze, world-load crash)
  ArmEmulatorIdentity.swift       the CPU name and hypervisor bit of CrossOver ARM's x64 emulator
  ArmLauncherAlpha.swift          the load command for fwalpha.dylib in CrossOver ARM's winemac.so
  AutomatedSetup.swift            bottle settings, bottle creation, installer start
  AutomatedSetupView.swift        the Automated Setup wizard
  LogRedactor.swift               redaction of the logs Automated Setup reports
  BottleSettingsReadWrite.swift   reads/writes [EnvironmentVariables] in cxbottle.conf
  BottleSettingsView.swift        Tools → Bottle Settings
  AppAlias.swift                  the Dock shortcut (Arknights Endfield.app)
  MetalHUD.swift                  bottle MTL_HUD_ENABLED, related Endfield/Games/GRYPHLINK discovery
  MetalHUDView.swift              Tools → Metal HUD
  ModChain.swift                  the mod (EFMI) chain: backend/bottle/EFMI discovery,
                                  the d3dx.ini [System] proxy_d3d11 edit, verify, revert, state file
  ModChainView.swift              Tools → Mod Framework (EFMI)
  NotProton.swift, NotProtonView.swift    Tools → Steam / NotProton
  Sikarugir.swift, SikarugirView.swift    Tools → Sikarugir Engine
  UsageTelemetry.swift            per-run report schema, allowlists, and the one send action
  PatchTelemetryPromptView.swift  the post-run send/skip dialog with the exact payload preview
  TelemetryThankYouView.swift     the post-send thank-you dialog with confetti
  LanguageManager.swift           in-app language switching
  LicensesView.swift              the Licenses window + component metadata
  GlassStyle.swift                the shared look (Liquid Glass on macOS 26+)
  Resources/                      Localizable.strings (en, zh-Hans, zh-Hant, ja, ko, ar) and shortcut icons
Tests/FineWinePatcherTests/       swift test: variants and module lists, ARM byte fixes, mod chain,
                                  bottle settings, Metal HUD, D3DMetal repair, GPTK sources,
                                  Automated Setup, log redaction, telemetry, NotProton, Sikarugir,
                                  languages
Resources/licenses/               license texts bundled into the app
Resources/AppIcon.icns            the app icon (committed; regenerate with make-appicon.sh)
Resources/appicon/                the icon source art
scripts/build-app.sh              compile + assemble + payload staging (Wine + MoltenVK) + signing
scripts/verify-app-payload.py     fails the build if the app's module payload is incomplete or wrong
scripts/check-telemetry-privacy.py  build-time privacy gate for user-confirmed telemetry
scripts/make-appicon.sh           regenerate AppIcon.icns from the source art
scripts/make-appicon.swift        the icon renderer (ImageIO/Core Graphics)
build/                            (gitignored) the assembled .app
```

## Licences

- **The app itself** (Swift sources, UI, this directory): [GNU GPL-3.0-or-later](../LICENSE).
- **The bundled Wine modules** (`ntdll.so`, `winemac.so`, `winemac.drv`, `dwmapi.dll`,
  `kernel32.dll`, `ntoskrnl.exe`, `lsass.exe`, `wineboot.exe`, `rundll32.exe`, `wineserver`; for
  ARM `ntoskrnl.exe`, `rundll32.exe`, `wdfldr.sys`, `nsi.dll`): **LGPL-2.1-or-later**. They are
  Wine. The x64 ones are built from CodeWeavers' published
  [CrossOver 26.3 Wine source](https://www.codeweavers.com/crossover/source), the ARM ones from
  [Wine 11.21](https://gitlab.winehq.org/wine/wine), with this repository's
  [patches](../patches/) applied. `fwalpha.dylib` (ARM) is this repository's own code
  (`patches/ARM/winemac-shim/fwalpha.m`).
- **The patches** are changes to Wine and MoltenVK, so they stay under those projects' licences
  and cannot be relicensed here. The `stage2-dwproton` patches come from the
  [dw-proton](https://dawn.wine/) project and keep their authors' rights; see
  [patches/README.md](../patches/README.md#licence-and-provenance) for authorship.
- **The bundled `libMoltenVK.dylib`**: **Apache-2.0**. MoltenVK, built from the Khronos Group's
  [sources](https://github.com/KhronosGroup/MoltenVK) with
  [patches/x64/moltenvk](../patches/x64/moltenvk/) applied.
- The app's **Licenses…** window shows all of this, with the full licence texts, offline.

**If you distribute a built `FineWine Patcher.app`** (for example in a GitHub release),
LGPL-2.1 requires the complete corresponding source of the Wine modules to be available: this
repository's patches plus the exact `crossover-sources-26.3.0` archive from
[media.codeweavers.com/pub/crossover/source](https://media.codeweavers.com/pub/crossover/source/)
(and, for the ARM payload, Wine 11.21). Apache-2.0 requires MoltenVK's licence and notice to
travel with the binary (the app bundles them) and the source to be offered (the MoltenVK patches
plus the upstream revision recorded by `scripts/build-moltenvk.sh`). Attach or mirror the exact
source archives you built from, so the offer does not depend on someone else's URL staying
alive.

**Never included:** CrossOver itself, Apple's Game Porting Toolkit, or the game. The app needs
the user's own licensed CrossOver as input and links to
[codeweavers.com/store](https://www.codeweavers.com/store) for buying one. GPTK is evaluation
software under Apple's licence and is only ever read from a copy the user supplies.

## Credits

The patcher exists because of these projects:

- **[dw-proton / Dawn Winery](https://dawn.wine/)** — the Linux ACE and Endfield patches that
  stage 2 ports.
- **[mary-ext/crossover-wine-endfield](https://github.com/mary-ext/crossover-wine-endfield)** —
  the ACE-CORE support and the MoltenVK patches the x64 series ports.
- **[CodeWeavers CrossOver](https://www.codeweavers.com/crossover)** — the app being patched,
  and the [published source](https://www.codeweavers.com/crossover/source) the modules are built
  from.
- **[Wine](https://www.winehq.org/)** — the foundation under all of it.
- **[MoltenVK](https://github.com/KhronosGroup/MoltenVK)** by the Khronos Group — Vulkan on
  Metal.
- **[Apple Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/)** —
  D3DMetal.
- **[DXMT](https://github.com/3Shain/dxmt)** by Feifan He — the Direct3D 11 path CrossOver
  ships and the game runs best on.
- **[FEX-Emu](https://fex-emu.com/)** — the x64 emulation inside CrossOver ARM.
- **[XXMI Launcher / EFMI](https://github.com/SpectrumQT/XXMI-Launcher)**,
  **[NotProton](https://github.com/NotProtonNot/NotProton)** and
  **[Sikarugir](https://github.com/Sikarugir-App/Sikarugir)** — the projects the Tools menu
  works with.
- **WineHQ bug 45083** reporters — the prior art that framed the Rosetta and VMProtect problem.
