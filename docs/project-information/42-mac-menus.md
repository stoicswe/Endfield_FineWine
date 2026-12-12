# 42 — Windows menus shown as Mac menus

**Built 2026-12-01.** Runtime patch `0107-win32u-winemac-windows-menus-shown-as-mac-menus.patch`.

> [!NOTE]
> **Status (2026-12-10):** committed in `c1ad4c4` (2026-12-01, PR #138), patches 0107 and 0112.
> Since [doc 55](55-native-mac-ui-by-default.md) "Mac menus" and "Menus in the Mac menu bar" are
> on by default and live in the **Troubleshooting: Mac components** group. There is no app
> setting for `FINEWINE_MAC_DROPDOWNS`; it is an environment switch only.

Before this patch, Wine drew its own menus: grey Windows-style pop-ups, and menu bars inside each window. Now both are real macOS menus:

- **Pop-up menus** (`TrackPopupMenu`): right-click menus, tray icon menus, a window's system menu. They are `NSMenu`s, with the Mac's look, type-to-select, scrolling, Mac submenus, icons, check marks and radio dots, and keyboard shortcuts shown on the right.
- **Menu bars**: a top-level window's menu bar moves into the Mac's menu bar while that window, or a window it owns, is the key window. Its menus go between the application menu and the Window menu, and the window no longer keeps room for a bar of its own.
- **Merged menus**: a program menu with the same name as one of FineWine's own (View) takes its place. FineWine's menu is hidden, and its items (Show Metal HUD, MetalFX Upscaling) are added at the bottom of the program's menu, after a separator. Their shortcuts still work: the program's menu answers them, because macOS ignores shortcuts in a hidden menu. The Mac Window menu is never merged, since it holds macOS's window list.

## Combo box lists (runtime patch 0112)

A drop-down list (a combo box's list, in `user32` and in `comctl32` 6) opens as a Mac menu:

- It goes through `TrackPopupMenuEx`, so with the Mac menus on it is an `NSMenu`.
- It is at least as wide as the combo box, which is passed as `TPMPARAMS.rcExclude`. The native-menu driver call gained that rectangle (`native_menu_popup_params.exclude`).
- It opens **over** the box with the ticked item where the box's text is, as a Mac pop-up button's menu does.
- The choice goes through the list's `LBN_SELCHANGE`, as a click in Wine's list does, so the box updates and its parent gets `CBN_SELCHANGE`, `CBN_SELENDOK` and `CBN_CLOSEUP`. Escape or a click elsewhere rolls it up with `CBN_SELENDCANCEL`.
- **Kept as Wine's list:** owner-drawn lists without strings, and lists of more than 1000 items.
- **Switches:** it goes with "Mac menus" (`FINEWINE_MAC_MENUS`); `FINEWINE_MAC_DROPDOWNS=0` turns off only this.

Two things made it close straight away, both now fixed:

- **The mouse-up of the opening click.** A drop-down opens on mouse-down, and macOS took the release, on the box rather than on the menu, as a dismissal. So the menu now opens over the box, and a release from before the menu opened is discarded.
- **The combo box's mouse capture.** Losing it ended the menu, as `WM_CANCELMODE` does. The combo box now lets go of the mouse before the menu opens, as a Windows menu takes it.

`tests/runtime/native-menus.c combo` checks that answering the menu with its third item selects it, with `CBN_SELCHANGE`. The user checked it by hand in winecfg (Windows Version): it opens, stays open, the choice sets, and Escape cancels.

## What the program sees

The program gets the same messages as with Wine's menus:

- `WM_ENTERMENULOOP`, `WM_INITMENU` and `WM_INITMENUPOPUP` when a menu opens.
- `WM_MENUSELECT` as items are highlighted (pop-ups only).
- `WM_COMMAND`, `WM_SYSCOMMAND` or `WM_MENUCOMMAND` (`MNS_NOTIFYBYPOS`) for the chosen item, or the id itself with `TPM_RETURNCMD`.
- `WM_UNINITMENUPOPUP` and `WM_EXITMENULOOP` when it closes.

Two things differ:

- A Mac menu is built whole before it is shown, so every submenu gets its `WM_INITMENUPOPUP` when the menu opens, not when that submenu is opened. This goes six levels deep, up to 4000 items.
- Keyboard shortcuts in the menu bar are only shown. The keys still go to the window, which handles them through its accelerators as on Windows (the menus' `menuHasKeyEquivalent:` returns NO). Alt and F10 no longer open the menu bar, since it is not in the window. Alt+Space still opens the system menu.

**Kept as Wine's menus:**
- A pop-up menu with an owner-drawn item (`MF_OWNERDRAW`) or an item that is a bitmap (`MF_BITMAP`). In a menu bar, such items are left out instead.
- Any menu while a game has captured the displays.
- Pop-ups with `FINEWINE_MAC_MENUS=0`. That setting also covers menu bars.
- Menu bars with `FINEWINE_MAC_MENU_BAR=0`.

## How it works

**win32u** (`menu.c`):
- `NtUserTrackPopupMenuEx` runs the usual set-up, then `track_native_popup`. That function:
  1. Copies the menu tree, sending `WM_INITMENUPOPUP` to each submenu first.
  2. Calls the new user-driver entry `pNativeMenu` with `NATIVE_MENU_POPUP_BEGIN`, `_POLL` and `_END` (types in `wine/gdi_driver.h`; driver version 111 → 112 on Wine 11.21; on Wine 12.0-rc1, where patch 0061 already takes it to 112, 112 → 113).
  3. Polls every 40 ms while it dispatches messages.
  4. Carries out the chosen item the way `exec_focused_item` does.
- `EndMenu` (`WM_CANCELMODE`) and `WM_QUIT` close the menu.
- For menu bars:
  - `get_menu_bar_height` returns 0 and tells the driver the bar may have changed. `has_menu` (which decides painting and hit testing) and `adjust_window_rect` treat the bar as absent.
  - `SetMenu(NULL)` tells the driver directly.
  - Keyboard menu tracking skips a bar that is not in the window.
  - Five functions are exported for the driver: `__wine_native_menu_bar`, `_open`, `_close`, `_command` and `_free`.

**winemac**:
- `nativemenu.c` (Unix side) copies win32u's description into plain C (`struct macdrv_menu` in `macdrv_cocoa.h`, which owns its strings and icons) and converts points to Cocoa coordinates.
  - It gives a window its bar the first time the window is shown (`macdrv_WindowPosChanged`), and again whenever the bar changes. A hash of the bar's items avoids sending the same bar again.
  - It answers `QUERY_MENU_OPEN` on the window's thread and handles the new `MENU_COMMAND` and `MENU_CLOSED` events.
- `cocoa_nativemenu.m` (Objective-C side):
  - `WineNativeMenu` runs a pop-up with `popUpMenuPositioningItem:atLocation:inView:`, from the run loop, as the alerts do. It handles the `TPM_*ALIGN` flags.
  - `WineMenuBar` is attached to each `WineWindow` and holds its top-level menus. `macdrv_update_menu_bar` puts the menus of the front window (or its owner's) into the main menu. It runs when a window becomes or stops being key, when a window's bar changes, and when the main menu is first made.
  - "Front window" means `keyWindow`, else `mainWindow`, else the controller's `frontWineWindow`. Cocoa sometimes reports no key window while a Wine window is in front; the demo showed this.
  - When a top-level menu is about to open, it asks the window's thread for that menu's items, waiting up to 1 second. If the program doesn't answer in time, the menu says "The program is not responding".

## Switches and test hooks

| Variable | Effect | Set by FineWine when |
|---|---|---|
| `FINEWINE_MAC_MENUS=0` | Wine's own menus, pop-ups and bars | "Mac menus" is off (capability `macMenus`) |
| `FINEWINE_MAC_MENU_BAR=0` | Menu bars stay in their windows; pop-ups are still Mac menus | "Menus in the Mac menu bar" is off |
| `FINEWINE_MENU_ANSWER=<path>` | For tests: no pop-up is shown, and the item at that position answers. Separators count, `/` goes into a submenu (`3/1`), or use `cancel` | never |
| `FINEWINE_MENU_ANSWER_DELAY=<ms>` | For tests: the real pop-up is open that long first | never |

## Tests

`tests/runtime/native-menus.c` checks pop-ups (an item, a submenu item, a disabled item, cancel, `WM_COMMAND`, two `WM_INITMENUPOPUP`s) and the menu bar (client area and `AdjustWindowRect` as for a window without a menu, and the off switch). `scripts/test-finewine-runtime.sh` runs it as step 6g.

Checked 2026-12-01 in a separate test runtime, on ARM64, x64 and 32-bit: all pop-up and menu-bar checks pass, and the off switch works.

Checked by hand by the user with `native-menus.exe demo` (a window with File, Edit and View, and a right-click menu):

- The pop-up looks native: glass, ⌃O, tick, submenu arrow, greyed item.
- File, Edit and View sit in the Mac menu bar, with the program's View merged into FineWine's.
- The bar's submenus were filled by the program when opened, which is the `QUERY_MENU_OPEN` path.
- Choosing File → New in the Mac menu bar reached the program as `WM_COMMAND` 301, through the `MENU_COMMAND` event.

The first demo build showed the menu bar empty, because only `keyWindow` was used; that is now fixed.

## Not verified

- **Clicking a pop-up item by hand.** A pop-up's choice was only checked with `FINEWINE_MENU_ANSWER`, which goes through the same path.
- **Real programs:** Notepad, regedit, tray icon menus, a program's system menu.
- **The menu bar with owned windows and dialogs** (whose menus stay up).
- **Windows with very wide menu bars.**
