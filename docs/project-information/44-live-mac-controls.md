# 44 — Live AppKit controls over Win32 controls (experimental)

**Built 2026-12-01.** Runtime patch `0110-user32-comctl32-winemac-live-appkit-controls-over-win32-controls-experimental.patch`, applied after 0109. **Off by default:** the prefix setting "Live Mac controls (experimental)" sets `FINEWINE_LIVE_CONTROLS=1`, and only when "Match macOS" is also on.

> [!NOTE]
> **Status (2026-12-10):** committed in `c1ad4c4` (2026-12-01, PR #138). Still experimental and
> off for programs. Since [doc 55](55-native-mac-ui-by-default.md) (runtime patch 0138) live
> controls are **on by default in Wine's own programs** (winecfg, regedit …): with
> `FINEWINE_LIVE_CONTROLS` unset they are on there and off elsewhere, `1` means everywhere, any
> other value means nowhere. The app toggle is in the **Troubleshooting: Mac components** group.

Doc 41 (patch 0103) draws Wine's controls with AppKit into bitmaps. That gives the Mac's look, but nothing that needs a live view: Liquid Glass refraction, button press animations, the sweeping indeterminate bar. This patch goes one step further. Each supported control gets a real AppKit control placed over it in its window:

| Win32 control | AppKit control |
|---|---|
| Push button | `NSButton`, push bezel; the default button in the accent colour |
| Check box (2- and 3-state) | `NSButton` check box |
| Radio button | `NSButton` radio button |
| Progress bar (horizontal) | `NSProgressIndicator`; a marquee bar animates as a native indeterminate bar |
| Trackbar (slider) | `NSSlider`, horizontal or vertical, with tick marks (up to 50) |

**The AppKit controls only show.** Their container's `hitTest:` returns nil, so every click and key still reaches the Win32 control underneath. Focus, tab order, accelerators, `BN_CLICKED` and `WM_HSCROLL` work exactly as before. Whenever the Win32 control repaints, it reports its state (pressed, checked, value, focus, disabled, default) and the AppKit control follows. Keyboard focus shows as a focus ring drawn by the container, because the AppKit control is never the first responder.

## When a control stays drawn

A control keeps the drawn look of doc 41 when any of these is true:

- **Kind:** it is another kind of button (group box, owner-drawn, split button, command link), or has `BS_PUSHLIKE`, `BS_BITMAP`, `BS_ICON`, `BS_MULTILINE`, `BS_FLAT` or `BS_LEFTTEXT`. Progress bars that are vertical or use the program's own colours stay drawn. So do trackbars without a thumb or with a selection range.
- **Subclassed:** the program has subclassed the control, meaning its window procedure is not the class's. The program may draw on it.
- **Position:** it is hidden, sticks out of any window it is in (even by a pixel), or is in a window that scrolls.

## How it works

- **`maclook_client.h`** has `maclook_live_control`. It sends the control's state through the new driver call 12 (`LIVE_CONTROL`). When the driver accepts, the control only fills its background (the parent's `WM_CTLCOLORBTN` or `WM_CTLCOLORSTATIC` brush) and skips its own drawing.
- **Where it is called:** `user32` `button.c` (classic buttons) and `comctl32_v6` `button.c` (themed), in both the paint dispatcher and `WM_PAINT`; `comctl32` `progress.c` (`PROGRESS_Draw`); and `trackbar.c` (`TRACKBAR_Refresh`).
- **`livecontrols.c`** (driver, Unix side) keeps up to 256 live controls. It checks where each control is (visibility, containment, scrolling parents) and places its view in raw screen coordinates. It answers unchanged repaints at once without bothering the main thread (a marquee bar repaints about 30 times a second). `macdrv_WindowPosChanged` updates every live view in the same top-level window, also for child windows that have no driver data. `macdrv_DestroyWindow` removes them.
- **`cocoa_livecontrols.m`**: `WineLiveControlView` sits in the window's content view above Wine's drawing. It takes the appearance of the program's colours (dark when the prefix's `ButtonFace` is dark), not of the window's frame, so a light program in dark mode gets light controls.
- **Marquee bars:** the indeterminate animation is started again once the view is in an on-screen window. Started before that, it did not run inside Wine's windows, though it does in a standalone app.

## Tests

`scripts/test-finewine-runtime.sh` step 6i shows the controls window of `tests/runtime/mac-look.c` with the switch on. The driver's trace must show push buttons, check boxes, radio buttons and a progress bar going live, and nothing going live without the switch.

`mac-look.exe demo` (with `FINEWINE_LIVE_CONTROLS=1`) is a window to try by hand. The user checked it on 2026-12-01:

- Every control in it was live, in the right appearance.
- The marquee bar animated, after the fix above.
- The focus ring followed Tab.
- Clicking a three-state check box moved it on, with the live box following.

## Checked by hand afterwards (2026-12-01)

- **Moving, hiding and dragging:** in the demo, a control moved by `SetWindowPos` followed (18 updates), the controls of a hidden tab page went away and came back (8 hidden), and slider drags were followed (82 updates).
- **Dark colours:** the live controls took the dark appearance. This also showed that tab controls looked out of place, which led to runtime patch 0111.
- **Retina mode:** Wine's window was exactly twice the pixels (1040 × 1520 for 520 × 760), and every live control sat on its control.
- **winecfg:** live buttons sat beside drawn lists and combo boxes. This led to patch 0112 (combo box lists as Mac menus).
- **Test runtimes:** a `win32u.so` or `winemac.so` copied in from the build folder lacks the `@loader_path/../..` search path that packaging adds, and Wine then finds no FreeType. Add it, and re-sign, when testing by hand.

## Not verified

- **Speed:** many controls at once.
- **Real programs.**
- **Known limit:** anything a program draws over its own controls is hidden under the AppKit control. Subclassed controls are excluded for this reason, but a program can still paint over a control from its parent window.
