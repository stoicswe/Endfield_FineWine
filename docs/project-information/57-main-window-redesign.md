# 57 — The main window, redesigned: Home, a plain sidebar and a floating toolbar

**Built from the user's mockup ("Fine Wine Redesign", 2026-12-07), uncommitted.** The goal in the
mockup's notes: a home view that is easy to read, unlike CrossOver's and unlike FineWine's
earlier window with its collapsible groups; where a prefix is kept shown plainly; moving and
duplicating prefixes easy to reach.

> [!NOTE]
> **Status (2026-12-10):** committed in `0385646` ("redesign") and `59b13b0` ("design
> refinement"), both 2026-12-07. It replaces the grouped sidebar of
> [doc 40](40-sidebar-groups-and-tags.md) and the Game Files layout of [doc 49](49-game-files.md),
> and moves the Appearance settings of [doc 55](55-native-mac-ui-by-default.md) into the
> Configuration page's Appearance category. The runtime downloads list of
> [doc 56](56-runtime-releases-and-upgrades.md) came in the same commit. The by-hand checks
> under "Not verified" are still open as far as the repo shows.

Contents: [Layout](#layout) · [Strings](#strings) · [Not verified](#not-verified) ·
[The Mac menu bar](#the-mac-menu-bar) · [The menu bar panel](#the-menu-bar-panel)

## Layout

```text
┌ ● ● ●  [≡|▦] ─────┬ [🔧|＋] (🏷) [Programs|Configuration|Game Files|Details]        (🔍) ┐
│ 🏠 Home           │ Prefix name                                                       │
│ PREFIXES          │ (Location) (Runtime) (Steam) (Profile) (Size) (tags…)            │
│ 📦 Name   ●       │                                                                   │
│    3 programs · … │   [icon]   [icon]   [icon]   [icon]                               │
│ …                 │    app      app      app      app                                 │
│ (⏷ Filters)   (⚙) │                                                                   │
└───────────────────┴───────────────────────────────────────────────────────────────────┘
```

### Sidebar (`MainWindow`, `TagViews.swift`)

- **Home** is pinned at the top, then the prefixes. The sidebar cannot be hidden: the toolbar's
  sidebar button is removed and the split view is held at "all columns".
- A segmented **List | Grid** pill sits in the sidebar's part of the toolbar
  (`@AppStorage("FineWineSidebarLayout")`).
- A prefix row shows only its name, "N programs · size" and whether it runs (green dot, or a
  spinner while FineWine works on it). Tags, location and runtime are no longer in the sidebar.
- The groups (Steam, Other, one per tag) are no longer drawn as sections. The bottom of the
  sidebar has just two buttons: **Filters** and **Settings**.
- **Filters** keeps the earlier "show groups" choices (Steam, Other, each tag; the same stored
  `hiddenGroups`), and adds a runtime, a location and "Running Only". Those three are not kept
  across launches. The icon is filled while anything is filtered. When nothing matches, the
  sidebar says so with a Clear Filters button.
- Right-clicking a prefix gives the same menu as before (rename, duplicate, Move To, snapshot,
  delete …).

### Toolbar (detail column)

From left to right, as native macOS 26 glass toolbar items:

1. A pill: **Tools** and **Add New**. Each opens a panel in the style of Spotlight, centred over
   the right side (`SpotlightPanel` in `ShellViews.swift`): a field that narrows the choices
   (Return runs the first one), the choices as a grid, Escape or a click beside it to close.
   - Tools: Wine's tools (winecfg, regedit, …), maintenance (restart Windows, update the
     prefix, shut down, force shut down) and files (C: drive, logs, collect logs). This
     replaces the old Wine Tools tab. A `finewine://show?…section=tools` link opens it.
   - Add New: a prefix, a CrossOver bottle import, a duplicate, a snapshot; an installer, a
     program, finding installed programs; a profile from the prefix, the profile manager, a
     tag; a runtime download (opens Settings) or runtime folder.
   - On Home the panel has a prefix picker for the choices that act on a prefix.
2. A round **Tags** button: the prefix's tag ticks (or, on Home, new tag and the manager).
3. A pill of icons for **Programs | Configuration | Game Files | Details** (only when a prefix
   is shown; names in tooltips and for VoiceOver).
   Game Files is always there now; it shows an empty state when a place has nothing.
4. At the right: a **search** button that opens into a field (also ⌘F). It searches what the
   right side shows: all programs on Home; a prefix's programs; its settings categories; its
   game files; its Details cards. It is cleared when the page or section changes. SwiftUI's
   `searchToolbarBehavior(.minimize)` is not available on macOS, so this is
   `ExpandingSearchField`.

### Right side

- **Home** (`HomeView`): every program in every listed prefix as one grid of icons, with no
  prefix names (user request). The prefix is in the tooltip and in the right-click menu
  ("Open “prefix”").
- **Prefix header**: the name, then the prefix's tags as pills: location (menu: Show in Finder,
  Move To, Duplicate), runtime (menu: change it in Configuration, manage runtimes), Steam,
  profile, size, running, settings not applied, and the user's tags. Shut Down and progress
  stay on the right.
- **Programs**: a grid of icons (`ProgramTile`). A click plays; a play badge shows on hover. The
  icon is the shortcut app's, else the executable's own (read once in the background and
  cached), else a placeholder. Right-click: Play, Edit…, make/show/remove the shortcut app,
  Show Program in Finder, Diagnostics (memory log, logs, collect logs), Remove from FineWine.
  With no programs: Run Installer and Find Installed.
- **Configuration**: categories on the left as in System Settings (General, Graphics,
  Performance, Appearance, Folders, Keyboard and Controllers, Advanced), with coloured icon
  tiles; the chosen category's cards on the right. Apply/Revert behave as before (floating
  buttons while something is unapplied). Search narrows the categories to those with a setting
  whose text matches (`ConfigCategory.matches`, over the strings of each category's cards).
- **Game Files**: Finder-like. Places on the left (Documents, Saved Games, AppData …, game
  install folders), a table on the right with folders that open to their files, Name / Size /
  Date Modified. Double-click edits a settings file or shows anything else in the Finder;
  right-click has Edit / Open as Text and Show in Finder.
- **Details**: also as in System Settings (`DetailsCategory`): General (name, where it is kept,
  duplicate/delete), **Storage**, Windows (what the registry reports) and Snapshots.
- **Storage** (`StorageView.swift`, measured by `PrefixStorage` in FineWineCore): a ring of the
  largest parts (seven, then "Other") with the total in the middle; hovering a part shows its
  size and share. Beside it the parts with sizes and shares; under it Total, Files, Folders,
  Largest File and Free on Drive; then every part with a bar, its file and folder counts and
  what it usually holds (Program Files, users, windows, ProgramData, and the prefix's registry
  and FineWine data beside drive_c); then the ten largest files. A folder opens to its own
  parts (path at the top to go back). Measured in the background, allocated sizes, symbolic
  links never followed (dosdevices' z: is the whole Mac); results kept while the view is open,
  with Measure Again. `PrefixStorageTests` covers the split and the links.

### FineWine's Settings window

Also as in System Settings (`SettingsCategory`): a search field and categories with coloured
icon tiles on the left (General, Appearance, Wine Runtimes, Updates, Shader Preparation, Drives
and Snapshots, Steam, Discord, Support), the chosen category's cards on the right. The search
narrows the categories by the texts of their settings. The Appearance card's own texts are
still English only (as before).

## Strings

50 new `shell.*` keys plus `shell.search` / `shell.search_clear`, in all six languages, using
each language's existing words (프리픽스, 容器, حاوية, 執行階段 …).

## Not verified

- By hand: every click path (panels, menus in pills, Filters, grid sidebar, table
  double-click), keyboard use (Escape, ⌘F, Return in the panels), VoiceOver, and right-to-left
  (Arabic) layout of the toolbar and panels.

## The Mac menu bar

Arranged as Mac apps arrange theirs (`FineWineCommands`, FineWineApp.swift). The manager window
publishes a `ShellActions` focused value (its prefix, section, layout and actions); items that
need it are greyed out when the manager is not the focused window.

| Menu | Items |
|---|---|
| FineWine | About, Check for Updates…, Settings… (⌘,), Hide, Quit |
| File | New Prefix… ⌘N, Add New… ⇧⌘N, Run Installer… ⌘O, Import CrossOver Bottle… |
| Edit | Undo/Redo, Cut/Copy/Paste, Select All, Find… ⌘F (opens the toolbar search) |
| View | Home ⌘0, Programs/Configuration/Game Files/Details ⌘1–⌘4, Prefixes as List/Grid, full screen |
| Prefix | Add Program, Find Installed Programs · Tools… ⇧⌘T, Wine Tools ▸ · Restart Windows, Update Prefix, Shut Down, Force Shut Down ⌥⇧⌘⎋ · Rename, Duplicate ⌘D, Move To ▸, Take Snapshot, Save as Profile · Show in Finder ⇧⌘R, Show C: Drive, Show Logs, Collect Logs · Delete |
| Window | Minimize/Zoom, Prefix Manager ⇧⌘0, Bottle Settings, Mod Framework (EFMI), Steam / NotProton, Metal HUD, the open windows |
| Help | Donate |

- The old custom "Tools" menu (CrossOver utility windows) moved to the Window menu; the View
  menu's sidebar toggle is replaced, since the sidebar cannot be hidden.
- Edit's text-editing submenus (Find, Spelling, Substitutions …) are replaced by one Find item:
  their own ⌘F would shadow the window search.
- Delete has no shortcut on purpose: ⌘⌫ would fire while typing in a text field.
- Every Window scene has `.commandsRemoved()`, so SwiftUI does not list them a second time in the Window menu.
- Not checked by eye.

## The menu bar panel

The panel under the menu bar icon (`MenuBarView.swift`) ends in a bar with the prominent grid
button (opens the prefix manager) on the left and, on the right, a heart button beside the gear
(Settings). Both right-hand buttons are glass buttons (`fwButton()`).

- **Heart — Support Wine** (2026-12-17): asks first in an `NSAlert`. It says FineWine is built on
  Wine, made by volunteers and contributors and helped by donations, that a donation goes to
  Wine and not to FineWine, and shows the full address that will open in the default browser.
  **Open Donation Page** opens it with `NSWorkspace.shared.open`; **Cancel** does nothing.
- The address is one constant, `WineProject.donationURL` in FineWineCore
  (`https://www.winehq.org/donate`, WineHQ's Wine Development Fund page); `Links.wineDonate`
  (Help ▸ Donate, Settings' Support row) points at it. `WineProjectTests` checks it is https on
  www.winehq.org and that the alert's strings exist in all six languages.
- Strings: `menu.support_wine`, `menu.support_wine_help`, `donate.title`, `donate.msg` (takes the
  address, wrapped in bidi isolates for Arabic), `donate.open_btn`.
- Not checked by eye; the alert has not been clicked through by hand.
