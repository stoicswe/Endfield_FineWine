# 55 — Wine's own UI as native Mac UI, on by default

Wine's own dialogs, progress windows and built-in programs use Apple's components by default;
per-feature toggles become hidden escape hatches. Programs' and games' own UI are untouched.

> [!NOTE]
> **Status (2026-12-10):** committed in `a703721` (2026-12-07, runtime 0130-0139, app settings,
> `tests/runtime/native-wine-ui.c`), test results added in `74a7e15`. Since
> [doc 57](57-main-window-redesign.md) the Appearance card is the **Appearance** category of the
> prefix's Configuration page; the troubleshooting group is titled "Troubleshooting: Mac
> components". This doc changes the defaults described in docs
> [41](41-mac-look-for-wine-windows.md), [42](42-mac-menus.md),
> [43](43-dock-notifications-and-mac-dialogs.md) and [44](44-live-mac-controls.md).

**Built on the Wine 12.0-rc1 runtime (doc 54), uncommitted
(2026-12-07). Test results: see the end.** Everything Wine itself shows (its dialogs, its
progress windows, its built-in programs) uses Apple's own components by default. Programs' own
UI, and above all games' UI, are not touched. Earlier pieces this builds on: runtime patches
0056 (file panels), 0103 (message boxes and Mac-drawn controls), 0107 (menus), 0108 (Dock and
notifications), 0109 (task dialogs, colour and font panels) and 0110 (live controls).

## On by default, switches only as escape hatches

- Every Mac UI setting of a prefix is on, in new prefixes and in existing ones. Existing
  prefixes are switched on once: `PrefixSettings.nativeMacUIVersion` (1) records that it
  happened, so a later choice to turn one off sticks.
- The per-feature toggles moved out of the Appearance card into a collapsed **Troubleshooting**
  group under it. Only "Mac icons" (shown as "Mac-style app icons") stays in the card. The group says these are for when a
  program misbehaves.
- The runtime's `FINEWINE_*=0` variables keep working as hidden escape hatches; the app sets
  them only for a toggle that is off.
- Two new capabilities in runtime.json: `macProgress` and `macSystemFont`
  ([docs/finewine-runtime-format.md](../finewine-runtime-format.md)).

## What is native now

| Wine UI | Now | Patch | Turn off |
|---|---|---|---|
| wineboot's "configuration is being updated" window | NSPanel with FineWine's icon and an indeterminate bar | 0130 | `FINEWINE_NATIVE_PROGRESS=0` |
| IProgressDialog (browseui), used by shell operations and installers | the same Mac progress panel; Cancel works | 0131 | `FINEWINE_NATIVE_PROGRESS=0` |
| SHFileOperation confirmations (delete, overwrite, Yes to All) | NSAlert | 0132 | `FINEWINE_NATIVE_MESSAGE_BOXES=0` |
| Wine Mono / Gecko install prompt and download | NSAlert, then the progress panel | 0133 | either of the two above |
| winedbg's "Program Error" dialog | critical NSAlert (Close / Show Details) | 0134 | `FINEWINE_NATIVE_MESSAGE_BOXES=0` |
| ShellAbout | NSAlert with the program's icon | 0135 | `FINEWINE_NATIVE_MESSAGE_BOXES=0` |
| "Program is not responding" at prefix shut down (wineboot) | warning NSAlert (Cancel / Terminate) | 0136 | `FINEWINE_NATIVE_MESSAGE_BOXES=0` |
| Fonts of Wine's own dialogs and programs | the Mac's system font (SF) at 13 pt | 0137 | `FINEWINE_MAC_FONT=0` |
| Push buttons, check boxes, radio buttons and progress bars in Wine's own programs | live AppKit controls | 0138 | `FINEWINE_LIVE_CONTROLS=0` (or `FINEWINE_MAC_CONTROLS=0`) |
| Tooltips in Wine's own programs | Mac colours (light/dark) and rounded corners | 0139 | `FINEWINE_MAC_CONTROLS=0` |
| The wine glass (user32's `IDI_WINLOGO`, winecfg's icon) | FineWine's icon, made at build time by `finewine-app/scripts/make-ico.swift` | build script | — |
| Message boxes, file dialogs, SHBrowseForFolder | NSAlert / NSOpenPanel (already) | 0103, 0056 | as before |
| Menus and the menu bar | NSMenu and the Mac menu bar (already) | 0107 | as before |
| Task dialogs, colour and font dialogs | NSAlert, NSColorPanel, NSFontPanel (already) | 0109 | as before |
| Scroll bars and other controls | drawn by AppKit (already) | 0103 | as before |
| Beeps | NSBeep, the Mac's alert sound (already: winemac's beep is `NSBeep`, and alerts make their own sound) | — | — |
| Title bars of Wine's windows | Cocoa's own (already: winemac makes windows with a caption into titled NSWindows) | — | — |

The progress panel is not shown while a game has captured the displays; Wine's classic window
is shown instead.

### How the dialogs keep their texts and behaviour

Each converted dialog still exists in Wine as a Win32 resource, and its texts are translated
there. The patches read them from a hidden copy of the dialog (`maclook_dialog_texts`,
`maclook_hidden_dialog_proc` in `dlls/winemac.drv/maclook_client.h`): a dialog proc that strips
`SWP_SHOWWINDOW` in `WM_WINDOWPOSCHANGING`. So the Mac version speaks the prefix's language
without new strings in Wine. IProgressDialog keeps its Win32 window, hidden, because programs
ask for it (IOleWindow) and send it messages. A timer polls the panel's Cancel button.

### The font: Wine's components only

- In Wine's own programs only, win32u substitutes MS Shell Dlg, MS Shell Dlg 2, Tahoma and
  MS Sans Serif with "System Font" (the name macOS's SF has in FreeType), with CJK links.
  Those programs are winecfg, regedit, notepad, control, uninstaller, explorer, winefile,
  taskmgr, wordpad, winemine, progman, oleview, wineboot, winedbg and winver, and only when the
  main image is Wine's builtin one.
- In any process, a dialog whose template comes from a Wine builtin module (comdlg32, shell32
  and the like) uses the system font at 13 pt for the template's 8 pt.
- A program's own dialogs, and every font a program asks for by name, are unchanged.
  `tests/runtime/native-wine-ui.c ownfont` proves it: a program's own `DS_SETFONT`
  "MS Shell Dlg" 8 pt dialog gives the same font, the same selected face and the same
  `MapDialogRect` units with the Mac font on and off.
- The prefix-wide font change of the app's older "Mac appearance" setting (metric fonts in
  HKCU\Control Panel\Desktop\WindowMetrics, MS Shell Dlg) is gone. It changed every program's
  fonts, games included. The app now removes it from prefixes that had it
  (`MacStyle.wineFontEdits`).

## What stays classic, and why

| Wine UI | Why |
|---|---|
| FindText / ReplaceText | Modeless dialogs whose window the program owns: it runs their messages through its own loop (`IsDialogMessage`), may hook or template them, and gets FINDMSGSTRING messages from them. An NSPanel would break those programs. |
| PrintDlg / PageSetupDlg | Their results are DEVMODE/DEVNAMES for Wine's printer drivers (wineps over CUPS). NSPrintPanel/NSPageLayout give NSPrintInfo, and mapping it back is lossy (paper names, bins, duplex, driver-private DEVMODE). Programs also hook and template them. Not done this round; a candidate if someone prints from a game launcher. |
| winedbg's details window | A log view with Save As, not a dialog: the crash alert's "Show Details" opens it. |
| Common dialogs with a hook or a custom template (`OFN_ENABLEHOOK`, `CF_ENABLETEMPLATE` …) | The program puts its own controls in them; they fall back to Wine's dialogs as in 0056/0109. |
| Wine's built-in programs as wholes (winecfg, regedit, notepad …) | They stay Win32 programs. What they show is native piece by piece: Mac title bars, menu bar, controls, live controls, font, tooltips, alerts. Rewriting them in AppKit is not this work. |
| Programs' own (skinned) UI, and games | Out of scope by design: metrics, fonts and colours apply only to Wine's own components. |

## Live controls (0110) for Wine's own programs

0110 stays experimental and off for programs. What blocks it for programs:

- they draw over their controls or subclass them;
- the AppKit view sits above the Win32 surface, so anything a program paints on top is hidden;
- owner-drawn and custom-drawn buttons are not eligible anyway.

Wine's own programs do none of that. Their dialogs are plain resource dialogs with standard
controls, so 0138 turns live controls on there by default: `FINEWINE_LIVE_CONTROLS` unset
means on in Wine's programs and off elsewhere, `1` means everywhere, any other value means
nowhere. The app's experimental toggle still sets `FINEWINE_LIVE_CONTROLS=1` for every program.

Not checked by eye: tab order and keyboard focus across live controls in winecfg's tabs, and
regedit's dialogs. If one misbehaves, `FINEWINE_LIVE_CONTROLS=0` turns it off.

## Tests

- **Runtime:** `scripts/test-finewine-runtime.sh` runs `tests/runtime/native-wine-ui.c` for
  x64, ARM64 and 32-bit. It checks:
  - the IProgressDialog window stays hidden (panel), and is shown with
    `FINEWINE_NATIVE_PROGRESS=0`;
  - a delete confirmation answered Yes deletes and answered No keeps;
  - ShellAbout returns;
  - the own-dialog font is the same with the Mac font on and off;
  - shell32's own template gets "System Font", and does not with `FINEWINE_MAC_FONT=0`.
- **App:** `PrefixSettingsTests.testProgressPanelsAndSystemFontSwitches`,
  `testNativeMacUIIsTurnedOnOnceForOlderPrefixes`,
  `MacStyleTests.testStylingLeavesProgramsFontsToWine`.

## Test results (2026-12-07)

In the full runtime test run (doc 54), x64, ARM64 and 32-bit all pass "Wine's progress,
confirmations and About as Mac panels; Mac font for Wine's dialogs only":

- the IProgressDialog window stays hidden behind the Mac panel, and is shown with
  `FINEWINE_NATIVE_PROGRESS=0`;
- a delete answered Yes deletes, and answered No keeps;
- ShellAbout returns;
- a program's own "MS Shell Dlg" 8 pt dialog gives the same font, the same selected face and the
  same units (150x163 for 100x100) with the Mac font on and off;
- shell32's own template gets "System Font", and does not with `FINEWINE_MAC_FONT=0`.

The earlier Mac UI checks (message boxes, file panels, menus, Dock, task dialogs, colour and
font panels, Mac-drawn controls, live controls) and the CJK checks with the Mac dialog font also
pass. The app's Swift tests pass (69).

## Not verified

- By eye: the wineboot panel on a real prefix update, the Mono/Gecko download panel, the crash
  alert from a real crash, the end-task alert at shut down, the font in winecfg/regedit/notepad,
  the tooltips, and the FineWine icon in Wine's windows and the Dock.
- Right-to-left (Arabic) layout of the new panels.
