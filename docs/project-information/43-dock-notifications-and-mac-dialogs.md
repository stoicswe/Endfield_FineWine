# 43 — Dock progress, notifications, and more Mac dialogs

**Built 2026-12-01.** Two runtime patches, applied after 0107:

> [!NOTE]
> **Status (2026-12-10):** committed in `c1ad4c4` (2026-12-01, PR #138), patches 0108 and 0109.
> Since [doc 55](55-native-mac-ui-by-default.md) the settings named here are on by default and
> live in the **Troubleshooting: Mac components** group; patches 0130-0136 (doc 55) reuse the
> alert and panel machinery from this doc for more of Wine's own dialogs.

- `0108-explorerframe-winemac-taskbar-progress-on-the-dock-icon-and-balloons-as-notifications.patch`
- `0109-user32-comctl32-shlwapi-comdlg32-winemac-task-dialogs-colour-and-font-panels-as-the-mac-s.patch`

These follow on from doc 41 (Mac look, alerts) and doc 42 (Mac menus).

## 0108: the Dock and Notification Center

**Taskbar progress → Dock icon.** In Wine, `ITaskbarList3::SetProgressValue` and `SetProgressState` (in `explorerframe`) were empty placeholders. They now draw a capsule along the bottom of the program's Dock icon:

| State | How it looks |
|---|---|
| Normal | Accent colour, filled to the value |
| Error | Red |
| Paused | Yellow |
| Indeterminate | A segment moving back and forth |
| No progress | The plain icon again |

A new value switches a stopped or indeterminate bar back to normal, as on Windows. A Mac program has one Dock icon for all its windows, so `explorerframe` remembers up to 16 windows and shows whichever changed last and still has progress.

**Overlay icons → badge.** `SetOverlayIcon` puts the icon in the top-right corner, where a Mac badge goes. Removing it only counts for the window that set it.

**Balloons → notifications.** A notification area icon's balloon message (`NIF_INFO`) becomes a macOS notification. The balloon title is the notification title, and the icon's tooltip (most often the program's name) is the subtitle. Sound follows `NIIF_NOSOUND`. The icon's owner gets `NIN_BALLOONSHOW`, and `NIN_BALLOONUSERCLICK` when the notification is clicked (through the new `STATUS_ITEM_BALLOON_CLICK` event).

**Notifications come from a helper app.** macOS only lets a signed app with a bundle ID post notifications. Wine's processes don't qualify: `explorer.exe`, which owns the notification area icons, runs from the plain loader. FineWine's per-program bundles don't qualify either, because they only link to the loader, whose signature says `org.winehq.wine`. So the runtime ships `lib/wine/aarch64-unix/FineWine Notifications.app` (bundle ID `org.finewine.notifications`, display name "FineWine", FineWine's dark icon).

- It is built and signed by `scripts/lib/build-notification-helper.sh` during `package`, from `runtime-extras/notification-helper/notifier.m`.
- The driver starts it with the first notification in its arguments, and sends later ones by the distributed notification `org.finewine.notifications.post`.
- A click comes back as `org.finewine.notifications.clicked` with the notification's ID.
- The helper quits after a minute with nothing to do. Clicking an old notification starts it again.
- macOS asks once whether "FineWine" may show notifications.
- **Location matters:** macOS refuses to register the helper from `/private/tmp` ("Notifications are not allowed for this application", with no prompt). From a normal folder it works.

Balloon icons (`NIIF_USER`) are not shown.

**How it works:**
- `cocoa_shell.m` draws a `WineDockTileView` as `NSApp.dockTile.contentView`, and hands notifications to the helper. The helper uses `UNUserNotificationCenter` and shows banners even while a Windows program is frontmost.
- Two new driver calls carry the Dock changes: 9 (`DOCK_PROGRESS`, value out of 10000) and 10 (`DOCK_OVERLAY`, premultiplied pixels up to 256×256).
- `systray.c` turns balloons into notifications.

**Switch:** `FINEWINE_MAC_SHELL=0`, set by the app setting "Progress in the Dock and notifications" (capability `macShell`).

## 0109: task dialogs, SHMessageBoxCheck, Help buttons, colour and font panels

**Task dialogs** (`TaskDialogIndirect` and `TaskDialog`, comctl32 6) are shown as a Mac alert:
- The main instruction is the bold line, and the content, expanded information and footer form the text below it.
- Custom buttons (command links show their first line) and common buttons are the alert's buttons, default first.
- Radio buttons sit above the buttons, and the verification check box ("don't ask again") below them.
- The task dialog's icons map to the alert's icons, including its own `hMainIcon`. Hyperlink tags are removed.
- The button id, radio id and check box state come back exactly as from Wine's dialog.
- A task dialog with a callback, a progress bar or a timer stays Wine's, because those need a dialog window to send messages to.

**`SHMessageBoxCheck`** is an alert with "Don't show me this message again".
- As with Wine's dialog, Yes answers IDOK and No answers IDCANCEL, and the check box is remembered whichever button is pressed.
- Fix that applies to Wine's dialog too: the choice was never saved in a fresh prefix. `SHRegSetUSValueW` only opens the `DontShowMeThisDialogAgain` key and never creates it, so it is now written with `RegSetKeyValueW`.

**Message boxes with a Help button or their own icon** (`MB_HELP`, `MB_USERICON`) are now Mac alerts too. Before this patch they used Wine's dialog, whose Help button did nothing (a FIXME). Help is the alert's round "?" button. It calls the program's `MSGBOXCALLBACK`, or sends `WM_HELP` to the owner, without closing the alert.

**ChooseColor** shows the Mac colour panel, and **ChooseFont** (W and A) the Mac font panel.
- Both run modally with OK and Cancel buttons added to the panel.
- Each starts from the program's colour or font (`CC_RGBINIT`, `CF_INITTOLOGFONTSTRUCT`) and respects `CF_LIMITSIZE`.
- The result fills the `LOGFONT` (height for the DPI, weight, italic, face), `iPointSize`, `nFontType` and, with `CF_USESTYLE`, the style name. Underline and strikeout from the program's font are kept.
- **Kept as Wine's dialog:** a dialog with a hook or a template of the program's own, and a font dialog limited to fixed-pitch fonts (`CF_FIXEDPITCHONLY`), which the Mac panel cannot filter.

**How it works:**
- In `maclook.h`, the alert request gained up to 8 buttons, 8 radio buttons, a check box, a Help flag and an icon. The poll result gained the radio button, check box, Help count, and the picker's colour and font.
- New driver call 11 (`PICKER_BEGIN`) shares `ALERT_POLL` and `ALERT_END` with alerts.
- `cocoa_maclook.m` has `WineAlert` and `WinePicker` behind one protocol.
- `maclook_client.h` gained `maclook_run_alert`, `maclook_run_picker` and `maclook_icon_bits` for comctl32, shlwapi and comdlg32 (`macpicker.c`). user32 keeps its own wait loop.

**Switches:**
- `FINEWINE_NATIVE_MESSAGE_BOXES=0` turns off all alerts, task dialogs included ("Mac alerts for messages").
- `FINEWINE_NATIVE_PICKERS=0` turns off the colour and font panels ("Mac colour and font panels", capability `macPickers`).

**Test hooks:**
- `FINEWINE_ALERT_ANSWER="button,radio,checkbox"`: the alert's answer, with the default button as 0.
- `FINEWINE_PICKER_ANSWER`: the panel's answer, as `#rrggbb`, `Family,points` or `cancel`.
- `FINEWINE_PICKER_ANSWER_DELAY`: the real panel is shown for that many milliseconds first.

## Tests

`tests/runtime/mac-shell.c` (progress, balloon, demo) and `tests/runtime/mac-dialogs.c` (task dialog, message box check, Help with own icon, colour, cancel, font W and A) are step 6h of `scripts/test-finewine-runtime.sh`. The balloon check runs only with `FINEWINE_TEST_NOTIFICATIONS=1`.

Checked 2026-12-01 in a separate test runtime, on ARM64, x64 and 32-bit: every dialog check passes, the progress calls pass, and progress reaches the driver in every state (traced).

The user saw a balloon arrive in Notification Center: "Download finished" under FineWine, with the tooltip as subtitle. The trace shows the balloon reaching the driver and the program receiving `NIN_BALLOONSHOW`.

## Not verified

- **Seen on screen:** the Dock progress bar and badge, the alerts with radio buttons, check box and Help, and the colour and font panels. `mac-shell.exe demo` shows the Dock part.
- **Clicking a notification:** whether the click gets back to the program (`NIN_BALLOONUSERCLICK`).
- **The icon:** the notification helper's FineWine icon, added after the user's check.
- **The notification permission prompt,** and notifications from a program whose tray icon lives in explorer.exe (they come from explorer's bundle).
- **Real programs:** installers with taskbar progress, tray programs with balloons, and programs using task dialogs, font or colour dialogs.
- **Fonts:** whether every Mac font family the panel offers can be used in Windows under that name.
