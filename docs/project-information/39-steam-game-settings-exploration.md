# Steam-controlled settings for FineWine games (exploration)

**Status (2026-12-01): options A and B are built** (`finewine-app/Sources/FineWineCore/Steam/SteamGameSettings.swift`,
`SteamRun.settingValues`, `PrefixService.steamLaunchPrefix`, Settings > Steam status line; the
plugin file comes with the Steam tool). Not yet checked by hand in Steam; the "to be checked by hand"
list at the end still applies. Decisions taken while building:

> [!NOTE]
> **Status (2026-12-10):** options A and B are committed (`SteamGameSettings.swift`, commit
> c1ad4c4, 2026-12-01); C and D are not built. The shader overlay got an on/off switch on
> 2026-12-04 ([38](38-shader-compilation-overlay.md)), so the lines below that call it always on
> are older than that. The `/private/tmp/...` scratchpad paths were for one session and are gone.
> The "to be checked by hand" list is not recorded as done.

**Contents:** [The question](#the-question) ·
[How sure each statement is](#how-sure-each-statement-is) ·
[How NotProton does it](#how-notproton-does-it) ·
[What FineWine does today](#what-finewine-does-today-read) ·
[Options that need no patching of Steam](#options-that-need-no-patching-of-steam) ·
[Settings coverage](#settings-coverage) ·
[Coexistence and update risks](#coexistence-and-update-risks) ·
[Recommendation](#recommendation-for-the-user-to-decide) ·
[Open questions for the user](#open-questions-for-the-user)

- Names: `FINEWINE_GRAPHICS`, `_VULKAN`, `_D3D12`, `_SYNC`, `_HUD`, `_METALFX`, `_RENDER_SCALE`,
  `_DLSS`, `_NVIDIA`, `_FULLSCREEN` (all 10 on NotProton's page, every row a list whose
  "Default" keeps the prefix's setting), plus `_GAME_MODE` and `_RAW_MOUSE` (launch options only).
- A busy prefix keeps its sync mode and Vulkan driver (the override is logged as ignored); it is
  never stopped.
- The plugin file `notproton/plugins/50-finewine.conf` is written when the Steam tool is installed (user decision 2026-12-01; no separate switch), and again when Settings > Steam is shown while the tool is installed. It needs NotProton ≥ 1.2.9 (the
  first that saves `env NAME=value`), is rewritten when stale and removed when NotProton is older
  or the Steam tool is removed. Only a file starting with FineWine's marker line is ever removed.
- Steam's arguments to the game are kept, in order. Only `FINEWINE_NAME=value` words (upper case)
  are taken out, known or not; a game argument of exactly that form would be lost.
- Values arrive through the environment only for known names (so `FINEWINE_HOME` etc. are not
  read as settings); a word after `%command%` wins over the environment. Everything is logged in
  `Logs/steam-tool.log` as "Steam setting …".


## The question

NotProton adds a settings section to a game's Steam page (Properties > Compatibility) when its
CrossOver-based tool is selected: Graphics (Automatic), Metal HUD, DLSS, Advertise AVX2 to
Rosetta, MSync, High Resolution, Don't Scale Windows DPI, a MetalFX Upscaling list and a DXMT
Frame Rate Limit list. Could a game that runs with FineWine's Steam tool (`finewine-proton`)
get more of its settings controlled from Steam in a similar way?

Short answer: yes, partly. FineWine has three ways that need nothing from Steam or NotProton
(typed launch options, preset tools, and FineWine's own per-game editor), and one way that puts
rows on NotProton's page through a plugin file NotProton already reads. None of them needs
FineWine to patch or inject into Steam, which stays off-limits.

## How sure each statement is

- **Read**: checked by reading installed files or source code (paths given).
- **Inferred**: follows from the code, but nobody has seen it happen on this Mac.

## How NotProton does it

Sources read, all read-only:

- Installed tool folders `~/Library/Application Support/Steam/compatibilitytools.d/notproton-*`.
- `~/Library/Application Support/notproton/` (`notproton.log`, `tools`, `install-build.json`).
- `/Applications/NotProton.app` 1.2.9, with the strings of its payload `notproton.dylib`
  extracted to `/private/tmp/claude-501/-Users-stoicswe-Github-Endfield-FineWine/a66906aa-4404-49b6-bdfe-edd385b70de3/scratchpad/np-strings.txt`.
- The public source (github.com/NotProtonNot/NotProton), shallow-cloned at commit `135d9ba`
  (2026-11-29, the 1.2.9 era) into
  `/private/tmp/claude-501/-Users-stoicswe-Github-Endfield-FineWine/a66906aa-4404-49b6-bdfe-edd385b70de3/scratchpad/np-src/NotProton`.
  The older local copy at `/Users/stoicswe/Github-Thirdparties/NotProton` (Oct 13) is out of
  date on one important point; see "How values are saved" below.

Bridgeplay is not installed here (no tool folder, app or support folder), and no public source
was found. Nothing in this document covers it.

### 1. How the section gets into Steam (Read)

- NotProton's dylib is loaded into Steam. The app keeps `backups/Info.plist.before-notproton`,
  so it patches Steam's bundle to load it.
- `dylib/hooks/hook_webpatch.c` and `dylib/feats/webpatch.c` rewrite one of Steam's own
  `steamui` JavaScript chunks as Steam loads it. The log shows
  `webpatch: served patched compat chunk (.../steamui/chunk~5ad53110ba.js)`.
- The panel is React code built from string macros in `webpatch.c` (`NP_CX_PANEL`,
  `NP_CX_OPTIONS_BODY`).
- Its data comes from RPC routes NotProton registers inside Steam's web UI (`feats/webui.c`,
  `feats/compatsvc.c`): `NotProton.GetPlugins#1`, `SetDefaults#1`, `SetToolDefaults#1`,
  `PrefixState#1`, `RebuildPrefix#1` and others, all visible in `notproton.log`.

FineWine can't copy this without patching Steam. It can only feed what NotProton already shows.

### 2. Where the rows are defined (Read)

- **The built-in CrossOver rows are hard-coded** in `webpatch.c` (around lines 1505-1580), for
  example `T("MTL_HUD_ENABLED",...)`, `T("WINEMSYNC","MSync")`, the graphics list
  `B=[{data:"",label:"Automatic"},{data:"d3dmetal"...` and `FPS=[...30,40,60,120,144]`.
- **Extra rows come from plugin files** in `~/Library/Application Support/notproton/plugins/*.conf`
  (`webpatch.c:270`, `NP_FEAT_DIR`; the path is also in the installed 1.2.9 dylib). That folder
  does not exist on this Mac today.
- The format is INI-like, parsed by `feats/conf.c` and mirrored in the run script's
  `np_conf_normalise`. Examples: `examples/plugins/10-framescope.conf`, `20-renderdoc.conf`,
  `30-kosmickrisp.conf`.
- Field rules:
  - Section names are `NOTPROTON_` followed by `[A-Z0-9_]`.
  - Fields: `label` (required), `description`, `description_on`, `section` (only `dev`), `on`,
    `off`, `depends`, `requires`, `inject`, `env` (up to 16), `overrides`, `stage`, `tools`
    (up to 8), `type` (`choice` or `slider`), `choice` (up to 16, `value = Label`), `min`,
    `max`, `step`, `default`, `suffix`, `hide_crossover`, `apps`.
  - At most 32 rows across all files, sorted by file name; 4 KB per row.
- The panel asks for the plugin list each time it opens (`GetPlugins#1`, `NP_CX_LIVE_FETCH`),
  so a new `.conf` should show without restarting Steam (Inferred).
- The NotProton app lists plugins and removes one only when the user asks
  (`app/Sources/NotProtonApp/Model/Plugins.swift`, `remove()`). It does not clean out files it
  doesn't know (Read).

### 3. Which tools get the panel (Read)

- `NP_CX_OPTIONS_BODY` builds the panel for any tool, with `ours:tn===FALLBACK||!!ot`. `ot` is
  looked up in `NP_OUR_TOOLS`, which only holds names starting `notproton` (`is_tool_name()`,
  `compat.c:440`, `webpatch.c:661`).
- For a tool that isn't NotProton's (`ours=false`), every built-in CrossOver group is hidden
  (Graphics, Controllers, FEX, Miscellaneous, the prefix row). Only plugin rows are left, under
  the heading "Developer". With no plugin rows the tool gets no page at all.
- Plugin rows are filtered again for such a tool (`webpatch.c:1520-1524`; the same expression is
  in the installed dylib):
  `npRows=ours?MSCXFeat:MSCXFeat.filter(f=>!f.rn&&(f.ty?/^NOTPROTON_ENV_/.test(f.k):f.rq||(f.ev||[]).length))`
  - A list or slider must have an id starting `NOTPROTON_ENV_`.
  - A toggle must carry `env =` lines (or an injected `requires`).
  - Rows using `stage` or `overrides` are dropped.
- `tools = finewine-proton` (or `finewine*`) limits a row to FineWine's tool; `apps = <appid>`
  limits it to one game.
- "Adoption" (`compat.c:564`, `np_compat_adopt_tools`) is a separate mechanism. It needs a
  `build` file in the tool folder naming one of NotProton's own CrossOver builds, and its only
  effect for a foreign tool is that NotProton's launch hook wraps the launch line in
  `/bin/sh -c` (`np_compat_runs_tool`, `compat.c:783`). It does not give the tool the built-in
  rows. FineWine should not fake a CrossOver build id.

### 4. How values are saved (Read)

- In Steam's per-game launch options, through `SteamClient.Apps.SetAppLaunchOptions(id, ...)`.
  That is the same text the user sees in Properties > General > Launch Options (stored by
  Steam in `userdata/<user>/config/localconfig.vdf`).
- For a foreign tool the panel writes `env NAME=value %command%` (`pe=ours?0:1` passes
  `withEnv`; `webpatch.c` around line 1189, and the same code is in the installed 1.2.9 dylib).
  The code comment says Steam runs `/usr/bin/env`, which sets the variables and then starts the
  command. NotProton's parser also reads back values that sit after a leading `env` or
  `/usr/bin/env`.
- The `NOTPROTON_ENV_` prefix is removed when saving: `[NOTPROTON_ENV_FINEWINE_UPSCALE]` writes
  `FINEWINE_UPSCALE=...`.
- A toggle writes its `env =` pairs and removes them when switched off. Picking a list's or
  slider's default value removes the option.
- NotProton's global defaults (`notproton/defaults-fex|rosetta`, `SetDefaults#1`) are never
  offered for a foreign tool.

The older local source (Oct 13) wrote a bare `NAME=value %command%` for foreign tools. Steam on
macOS runs the first word as a program and does not use a shell, so that form fails with
"OS Error 260" before FineWine's script runs. That is the Portal 2 failure of 2026-11-21 and the
reason `SteamClient.launchOptionProblems` exists. The 1.2.9 `env` form avoids it, as long as
Steam really runs `env` as the program (Inferred, see open questions).

### 5. How values reach the game

- For NotProton's own tools, `hook_launch.c` hands the launch line to `/bin/sh -c`, and the
  tool's `run` script reads the variables (it whitelists keys such as `CX_GRAPHICS_BACKEND`,
  `MTL_HUD_ENABLED`, `WINEMSYNC`, `DXMT_CONFIG`; plugin rows are applied around lines
  3355-3500) (Read).
- For `finewine-proton`, the `env` variables would reach
  `compatibilitytools.d/finewine-proton/run` and then `FineWine --steam-run` (Inferred).
- **FineWine drops them today** (Read). In
  `finewine-app/Sources/FineWineCore/Steam/SteamPlay.swift`, `steamEnvironment` keeps only names
  starting `Steam`, `STEAM` or `ENABLE_VK_LAYER_VALVE`, and `LaunchPlanner.inheritedVariables`
  (`LaunchPlan.swift`) keeps only PATH, HOME, USER, LOGNAME, TMPDIR, LANG, LC_ALL and SHELL.
  `startsWithAssignment` warns only about a bare leading `NAME=value`, so the `env` form does not
  trigger the warning.

## What FineWine does today (Read)

- The tool's `run` script (`~/Library/Application Support/Steam/compatibilitytools.d/finewine-proton/run`)
  answers `getcompatpath` and otherwise does `exec .../FineWine --steam-run "$@"`. It reads no
  settings.
- `SteamRun.parse` takes `<verb> <exe> <args…>`; everything after the exe goes to the game.
- Each Steam game already gets its own FineWine prefix, tagged with its app id
  (`metadata.steamAppID`) and shown in the app with a "Steam" pill. `runForSteam` launches it
  through `planner(for: prefix)`, so every setting edited in FineWine already applies when the
  game starts from Steam. The prefix only exists after the first Play.
- Settings fall into two kinds (`PrefixSettings.swift`, `PrefixService.applySettings`):
  - **Read at each launch** (environment or the planner): safe to override for one launch.
  - **Written into the prefix's registry**: Windows version, retina mode, virtual desktop, DLL
    overrides, Option keys, Mac appearance and so on. These should not change per launch.
- Changing sync mode or the Vulkan driver while something in the prefix is running stops the
  prefix (`applySettings`). A per-launch override of those must check that nothing is running in
  the prefix first, or refuse with a log line.
- There is no frame rate limit setting. Today it is only possible as a prefix variable such as
  `DXMT_CONFIG=d3d11.preferredMaxFrameRate=60`, which is what NotProton writes.
- The shader compilation overlay (doc 38) always shows by user decision; it has no switch and
  should not get one from Steam either.

## Options that need no patching of Steam

All four keep the stored prefix settings as the base. Options A, B and D only add one-launch
overrides on top; they never write the prefix.

### Option A: `FINEWINE_*` words in Launch Options, read by FineWine

What the user sees: they type into Properties > General > Launch Options, in either form:

```text
/usr/bin/env FINEWINE_HUD=1 FINEWINE_VULKAN=kosmickrisp %command%
%command% FINEWINE_HUD=1 FINEWINE_VULKAN=kosmickrisp
```

How it works:

- Form 1: `/usr/bin/env` is a real program, so Steam can start it; it sets the variables and
  execs our `run` script in the same process, so Steam's Stop button keeps working. This is the
  same form NotProton 1.2.9 writes (it may write a bare `env`).
- Form 2: Steam puts words after `%command%` after the exe, so they arrive in `run.arguments`.
  FineWine removes `FINEWINE_*=value` words before passing the rest to the game.
- FineWine reads one fixed table of `FINEWINE_*` names (and only those), applies them to a copy
  of the prefix settings before `steamLaunchPlan`, and logs each applied or rejected value in
  `Logs/steam-tool.log`.

Effort: about a day (the name table, `SteamRun.parse` and `runForSteam` changes, log lines,
unit tests, and one check by hand on a test game).

Risks: typos are ignored except in the log; a game whose own arguments start with `FINEWINE_`
would lose them (unlikely); Steam on macOS has not been seen running either form for a
compatibility tool yet.

### Option B: rows on NotProton's page through a FineWine plugin file

What the user sees: when `finewine-proton` is picked for a game, FineWine rows appear under
NotProton's "Developer" heading on the Compatibility page. Their values are saved by NotProton
as `env FINEWINE_X=value %command%` in that game's launch options.

How it works: FineWine writes one file it owns,
`~/Library/Application Support/notproton/plugins/50-finewine.conf`, only if NotProton is
installed and the user turns it on in FineWine's Steam settings, and removes it when turned
off. For example:

```ini
[NOTPROTON_ENV_FINEWINE_VULKAN]
label = Vulkan driver
type = choice
tools = finewine-proton*
choice = moltenvk = MoltenVK
choice = kosmickrisp = KosmicKrisp (macOS 26)

[NOTPROTON_FINEWINE_HUD]
label = Metal HUD
tools = finewine-proton*
env = FINEWINE_HUD=1
```

The values then reach FineWine through Option A's table, so Option B needs Option A.

Effort: half a day on top of Option A (file writer, opt-in switch, a check of the installed
NotProton version).

Risks and limits:

- Rows sit under "Developer". FineWine can't add its own group or reuse NotProton's built-in
  rows.
- The 32-row cap is shared with the user's other plugins, so keep to about 5-6 rows.
- It only works while NotProton is installed; without it the fallback is Option A by hand.
- NotProton's plugin grammar, the foreign-tool filter and the `env` saving form are internal
  and can change in any NotProton update. FineWine should only write the file for NotProton
  versions it has checked, and drop it otherwise.
- Writing into NotProton's support folder is the one place FineWine would touch another
  program's files. It is a documented extension point and the file is FineWine's own, but the
  user should decide whether that is acceptable.

### Option C: preset tools (one tool per variant)

What the user sees: more entries in Steam's Compatibility list (and NotProton's tool picker),
such as "FineWine", "FineWine (KosmicKrisp)", "FineWine (vkd3d-proton)". Steam stores the choice
per game and it is one click to change.

How it works: each preset is its own folder, e.g. `finewine-proton-kosmickrisp`, whose `run`
adds `--steam-preset kosmickrisp`. The game keeps the same FineWine prefix because it is found
by app id.

Covers only a couple of settings with few values: Vulkan driver, Direct3D 12 backend, maybe DLSS
or debug logging. Combinations multiply fast.

Effort: about a day, mostly packaging in `SteamTool` and a choice of presets on the Settings >
Steam card.

Risks: a cluttered tool list; new tool folders probably need a Steam restart to appear
(Inferred); the KosmicKrisp preset must fall back with a log line below macOS 26. Folder names
must contain `proton` (Steam Cloud path mapping) and must not start with `notproton` or
`bridgeplay-proton`, because those tools delete folders in their own name space.

### Option D: FineWine's own per-game editor, made Steam-aware

What the user sees: in FineWine, a "Steam games" list of every game mapped to `finewine-proton`
in Steam's `config/config.vdf` (names from `appmanifest_*.acf`; `launchOptionProblems` already
parses both), a "Create prefix now" action so settings can be set before the first Play
(`prepareSteamPrefix` already does the work), and a "Play in Steam" button
(`steam://rungameid/<id>`).

Covers everything, including registry settings, applied the normal way.

Effort: one to two days. Most of the parsing and prefix creation already exists.

Risks: low. Steam's file formats are only read. The settings live in FineWine rather than on
Steam's page.

### Rejected

- Writing launch options into Steam's `localconfig.vdf` from FineWine: it changes Steam's files
  and Steam overwrites the file while running.
- Faking NotProton "adoption" with a `build` file: NotProton would treat FineWine as a CrossOver
  runner.
- A settings file in the game's compatdata folder: a second place to edit next to Option D, and
  lost whenever Steam clears compatdata.

## Settings coverage

"Launch" means the setting is read at each launch and can be overridden for one launch.
"Registry" means it is written into the prefix and is only offered in FineWine's app.
The `FINEWINE_*` names are proposals.

| PrefixSettings field | Kind | Proposed name | A | B (NotProton row) | C (preset) | D |
|---|---|---|---|---|---|---|
| `metalHUD` | Launch | `FINEWINE_HUD` | yes | yes (toggle) | no | yes |
| `vulkanDriver` (MoltenVK / KosmicKrisp) | Launch, needs "prefix not running" | `FINEWINE_VULKAN` | yes | yes (list) | yes | yes |
| `direct3D12Backend` (vkd3d / vkd3d-proton) | Launch | `FINEWINE_D3D12` | yes | yes (list) | yes | yes |
| `graphicsBackend` | Launch | `FINEWINE_GRAPHICS` | yes | yes (list) | possible | yes |
| `syncMode` (MSync) | Launch, needs "prefix not running" | `FINEWINE_SYNC` | yes | yes (list) | no | yes |
| `dlssThroughMetalFX` | Launch | `FINEWINE_DLSS` | yes | yes (toggle) | possible | yes |
| `reportNvidiaGPU` | Launch | `FINEWINE_NVIDIA` | yes | yes (toggle) | no | yes |
| `metalFXUpscaling` | Launch | `FINEWINE_METALFX` | yes | yes (toggle) | no | yes |
| `renderSizeEnabled` + `renderScale` | Launch | `FINEWINE_RENDER_SCALE` | yes | yes (slider) | no | yes |
| `fullScreenMode` | Launch | `FINEWINE_FULLSCREEN` | yes | maybe | no | yes |
| `gameMode` | Launch (planner loader) | `FINEWINE_GAME_MODE` | yes | maybe | no | yes |
| `debugChannels` | Launch | `FINEWINE_DEBUG` | yes | no | possible | yes |
| `rawMouse`, `restoreGamma`, `nativeDisplayMode`, `nonUnicodeLanguage` | Launch | (later) | yes | no (row cap) | no | yes |
| Frame rate limit (new field, via `DXMT_CONFIG`) | Launch | `FINEWINE_FPS_LIMIT` | after the field exists | yes (list) | no | after the field exists |
| `windowsVersion`, `retinaMode`, `virtualDesktop`, `dllOverrides`, Option keys, `macAppearance`, DualSense settings | Registry | none | no | no | no | yes |
| Shader compilation overlay | none (always on, user decision) | none | no | no | no | no |

## Coexistence and update risks

- **Steam updates**: Options A, C and D rely only on public Steam behaviour (launch options,
  compatibility tool folders, `steam://` links, reading `config.vdf` and `appmanifest_*.acf`).
  Option B also relies on NotProton keeping up with Steam's UI.
- **NotProton updates**: only Option B depends on NotProton internals. A NotProton update could
  hide the rows, change the grammar, or go back to saving a bare `NAME=value`, which would bring
  Error 260 back. `launchOptionProblems` already warns about that form, so the failure would be
  visible in FineWine.
- **Living alongside NotProton and Bridgeplay**: none of the options replaces or edits their
  tools. Option B adds one file in NotProton's plugin folder; NotProton's app lists it and can
  remove it. Bridgeplay is not installed here and was not checked.
- **Name spaces**: never name a FineWine tool folder `notproton*` or `bridgeplay-proton*`; both
  tools remove folders in their name space.

## Recommendation (for the user to decide)

1. **Phase 1 (about a day): Option A.** One table of launch-time `FINEWINE_*` names, accepted
   both through `/usr/bin/env … %command%` and after `%command%`. Applied to that launch only,
   logged, never saved. Includes the "prefix not running" check for sync mode and the Vulkan
   driver. Precedence: launch option > preset tool > prefix settings. One check by hand on a test
   game settles the open questions below.
2. **Phase 2 (one to two days): Option D.** "Steam games" list, create a prefix before the first
   Play, "Play in Steam". This is the full per-game editor, including registry settings.
3. **Phase 3 (half a day, optional): Option B**, if the user wants the NotProton-style rows and
   accepts the file in NotProton's folder. Opt-in, version-checked, about 5-6 rows.
4. **Optional: Option C** for the Vulkan driver and Direct3D 12 backend only, if one-click
   switching for KosmicKrisp / vkd3d-proton testing is wanted.
5. A frame rate limit first needs a PrefixSettings field.

## Open questions for the user

1. Is a FineWine-owned file in `~/Library/Application Support/notproton/plugins/` acceptable
   (Option B), or should FineWine stay entirely out of NotProton's folders?
2. Which settings should be controllable from Steam at all? The table above is a proposal.
3. Should a launch override of sync mode or the Vulkan driver refuse when the prefix is busy, or
   stop the prefix first?
4. Are preset tools (Option C) wanted, or is the Compatibility list better kept to one FineWine
   entry?
5. Should a frame rate limit become a FineWine setting?

To be checked by hand on a test game, once work starts (all Inferred today):

- Steam on macOS starts `/usr/bin/env` (and a bare `env`) as the program for a compatibility
  tool's launch.
- Steam appends words after `%command%` after the exe for a compatibility tool.
- NotProton shows a FineWine plugin row for `finewine-proton` without a Steam restart.
- New tool folders need a Steam restart to appear.
