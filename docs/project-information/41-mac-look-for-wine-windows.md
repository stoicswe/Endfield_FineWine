# 41 — Wine's own windows drawn as a Mac's

**Built 2026-12-01.** Runtime patch `0103-user32-uxtheme-comctl32-winemac-message-boxes-and-controls-drawn-as-the-mac-s.patch`.

> [!NOTE]
> **Status (2026-12-10):** committed in `c1ad4c4` (2026-12-01, PR #138), patches 0103 and 0111.
> Since [doc 55](55-native-mac-ui-by-default.md) (2026-12-07) every Mac UI setting is on by
> default, also in older prefixes (turned on once); "Match macOS" and "Mac alerts for messages"
> now sit in the collapsed **Troubleshooting: Mac components** group of the Appearance settings.
> The prefix-wide font change of the older "Match macOS" styling is gone (doc 55). On the
> Wine 12.0-rc1 runtime the patch numbers are unchanged ([doc 54](54-wine-12-rebase.md)).

Wine's title bars are already macOS's own. What was inside them was Windows: grey 3D buttons, blocky progress bars, Windows message boxes. Before this patch, FineWine could only recolour them ("Match macOS": the Mac's colours, accent colour and font). This patch changes how they are drawn. It only covers Wine's controls. Programs that draw their own interface (installer skins, Chromium/Electron launchers, Qt, games) look the same as before.

## What changes

| Piece | Before | Now |
|---|---|---|
| Message boxes (`MessageBox*`) | Wine's dialog | An `NSAlert`: Mac buttons, Return and Escape, caution or critical icon, always in front of the program's windows |
| Push buttons, check boxes, radio buttons | Windows' theme (light only) or classic 3D | Real `NSButton`s, drawn by AppKit; the default button is in the accent colour |
| Group boxes, text fields, combo boxes | Windows' theme | `NSBox`, `NSTextField` bezel, a Mac combo button |
| Progress bars | Blue blocks | A thin Mac capsule in the accent colour, classic and themed |
| Scroll bars | Windows' theme | A legacy Mac scroller: plain track, capsule thumb, small chevrons |
| Sliders, up-down controls | Windows' theme | Mac track and knob, Mac stepper halves |
| Dark appearance | Theme turned off, so classic controls in dark colours | The Mac-drawn classes are themed in dark; all other classes stay classic in the dark colours |

## How it works

**The Mac driver** (`dlls/winemac.drv/cocoa_maclook.m`, interface in `maclook.h`) adds four Unix calls (numbers 5 to 8, after the file panels' 2 to 4):

- `alert_begin` / `alert_poll` / `alert_end`: the same pattern as the file panels (doc 32). The alert runs modally on the main thread. The Windows thread polls every 40 ms and keeps handling its messages.
- `draw_control`: draws one part (`MACDRV_CONTROL_*`) into the caller's 32-bit pixels at the caller's scale (DPI / 96), in light or dark. Wherever AppKit has the control, the real control is drawn, using `cacheDisplayInRect:` into a bitmap of exactly that many pixels. Parts AppKit only draws as part of a larger whole are drawn by hand in the same colours: scroll thumb and track, slider knob, half a stepper, the combo button, and progress track and fill (so a bar can be drawn in pieces). A test on macOS 27 showed that the legacy `NSScroller` draws nothing offscreen, which is why scroll bars are drawn by hand.

**The Windows side** (`maclook_client.h`, included by user32, uxtheme and comctl32) finds winemac.so by the driver's module handle, as comdlg32 does. It keeps the last 96 parts it drew, by kind, state, size and scale, and alpha-blends them onto the DC. Whether to draw dark is read from the prefix's `ButtonFace` colour, which is what FineWine sets for the Mac's dark appearance.

**user32**: `MessageBoxIndirectW` tries the alert first. The default button (`MB_DEFBUTTONn`) comes first in the alert, with the others after it in Windows order. Escape answers Cancel, or OK when OK is the only button. `MB_HELP` and `MB_USERICON` keep Wine's dialog. Classic push buttons, check boxes and radio buttons (programs without comctl32 6) are drawn by AppKit too. A disabled label is drawn flat in the Mac's disabled colour, not embossed.

**uxtheme** (`macdraw.c`): Wine's built-in `aero.msstyles` stays the theme, for sizes, margins and fonts. `DrawThemeBackgroundEx` asks the Mac side first for the classes Button, Progress, ScrollBar, TrackBar, ComboBox, Edit and Spin. `GetThemeColor(TMT_TEXTCOLOR)` gives the Mac's label colours: white on the default button, grey when disabled. `IsThemeBackgroundPartiallyTransparent` says yes for these parts, so the parent's background shows around their rounded shapes. A scroll bar control's track is the Mac track, not the parent's `WM_CTLCOLORSCROLLBAR` brush. In the dark appearance, `OpenThemeData` gives no theme for any other class, because aero has no dark version. The theme is turned on even when the prefix says `ThemeActive=0`, since FineWine's "Match macOS" sets that in dark mode.

**comctl32**: a progress bar that is not themed and keeps the default colours gets the parent's background (`WM_CTLCOLORSTATIC`), a Mac track and a smooth Mac bar (no blocks). A program that set its own bar or background colour keeps them.

## Tab controls (runtime patch 0111)

Tab controls were added later to the classes drawn here, with class `Tab`:

- **Tabs:** a Mac segmented control. That is a grey track rounded at the ends of each row, with the selected tab raised as a pill (`MACDRV_CONTROL_TAB_ITEM` with `_FIRST` and `_LAST`).
- **Pane:** a plain rounded border (`_TAB_PANE`).
- **Page bodies:** the window colour (`_TAB_BODY`).
- **Tab labels:** the Mac's label colour. This also fixes a Wine bug: with a theme, the tab control never set a text colour, so its labels took whatever colour the DC last had (black on dark).
- **Hover:** tabs are drawn over the window colour, because Wine redraws a hovered tab on its own without clearing under it, and the translucent shapes piled up.

Before this patch, in the dark appearance, tab controls fell back to classic dark 3D frames.

## Switches

| Variable | Effect | Set by FineWine when |
|---|---|---|
| `FINEWINE_MAC_CONTROLS=0` | Controls are drawn by Wine's theme or the classic way again | "Match macOS" is off (capability `macControls`) |
| `FINEWINE_NATIVE_MESSAGE_BOXES=0` | Wine's message box dialog | "Mac alerts for messages" is off (capability `macMessageBoxes`, new prefix setting `macMessageBoxes`, on by default) |
| `FINEWINE_ALERT_ANSWER=<n>` | For tests: no alert is shown and button *n* answers (the default button is 0) | never |
| `FINEWINE_ALERT_ANSWER_DELAY=<ms>` | For tests: a real alert is on screen for that long first | never |

## Tests

`tests/runtime/mac-look.c` checks two things, and `scripts/test-finewine-runtime.sh` step 6f runs it:

- Message boxes: the answer mapping for OK, Yes/No with the second button as default, Yes/No/Cancel and Abort/Retry/Ignore, on ARM64, x64 and 32-bit.
- Controls: a window of controls, classic and with comctl32 6, on ARM64 and x64. The default push button must be in the accent colour, and with `FINEWINE_MAC_CONTROLS=0` it must not be. The program also writes the window's pixels to a `.bmp`.

Checked by hand on 2026-12-01: those captures in light and dark on ARM64, x64 and 32-bit, and a real alert on screen (looked at by the user).

## Not verified

- Clicking in a real alert, and an alert over a full-screen game or in a captured-display mode (no alert is shown then; Wine's dialog is used).
- Real programs: winecfg and regedit, and installers that use standard controls. The Paradox Launcher installer draws its own skin, but its progress bar is a standard one.
- Very long message text. `NSAlert` grows with the text and does not scroll.
- Switching between light and dark while a program runs. Parts already cached keep the old appearance until the program restarts; colours follow when FineWine refreshes the prefix.
- Hot (hover) states. A Mac control has no hover look, so they draw as normal.
