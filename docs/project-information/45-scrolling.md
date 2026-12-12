# 45 — Scrolling: Windows-sized wheel steps, no momentum

**Built 2026-12-04, not yet tried in a game.** Runtime patch `0115-winemac-scrolling-gives-windows-sized-wheel-steps-without-momentum.patch`, applied after 0114.

> [!NOTE]
> **Status (2026-12-10):** committed in `6e01005` (2026-12-04, PR #147) and carried onto the
> Wine 12.0-rc1 runtime ([doc 54](54-wine-12-rebase.md)). The repo records no test in Arknights
> or with a real trackpad or wheel since; the "Not verified" list below still stands.

## The report

In Arknights (the original game, Unity, through the Hypergryph Launcher), a small turn of the wheel or a short trackpad swipe scrolled much too far, and the game kept scrolling for a long time after the gesture ended. The developer has not seen it themselves yet.

## How a Mac scroll became a Windows wheel message

All of it is in `-[WineApplicationController handleScrollWheel:]` (`dlls/winemac.drv/cocoa_app.m`). It makes a `MOUSE_SCROLL` event, and `macdrv_mouse_scroll` (`mouse.c`) sends it as `MOUSEEVENTF_WHEEL` / `MOUSEEVENTF_HWHEEL` input, which becomes `WM_MOUSEWHEEL` / `WM_MOUSEHWHEEL`. The code is upstream Wine's (2013–2014, Ken Thomases). CrossOver 26.3 has exactly the same code. The only FineWine patch that touched it, 0070 (mouse look), changes the cursor position and nothing about the sizes. Patch 0012 only adds a key next to the dispatch.

| Input | Before 0115 | Windows with a mouse |
|---|---|---|
| Trackpad / Magic Mouse (`kCGScrollWheelEventIsContinuous`) | point delta × 6 per event: one WHEEL_DELTA (120) for 20 points | one WHEEL_DELTA scrolls 3 lines, about 48 px |
| ... with `UsePreciseScrolling` on (the default) | one message per Mac event, with a size that is not a multiple of 120, often 60+ messages a second | whole multiples of 120 |
| Momentum after the fingers lift (`momentumPhase` ≠ none) | passed on like any other event, for a second or more | a mouse sends none |
| Wheel with clicks | macOS's *accelerated* line delta × pixels per line (10) × 6, raised to at least 120. One click of a quick turn gave several WHEEL_DELTAs | 120 per click, whatever the speed |

So a short swipe of 150 points plus its momentum tail of a few hundred points gave the game thousands of units in dozens of messages, where Windows would give two or three steps of 120. A program that counts messages instead of adding up sizes (or rounds each one up to a notch) is worse off still. Upstream's own commit for `UsePreciseScrolling` says many programs scroll "way too far/fast or even in the opposite direction" with values that are not multiples of 120.

## What 0115 changes

1. **Momentum is dropped.** Events whose `momentumPhase` is not `NSEventPhaseNone` are ignored. New Mac driver setting `ScrollMomentum` (`HKCU\Software\Wine\Mac Driver`, or per program under `AppDefaults\<exe>\Mac Driver`): `y` passes them on again.
2. **One click is one step.** A wheel with clicks gives ±120 per event, whatever macOS's acceleration made of it. The program applies its own speed, as on Windows. This applies whether `UsePreciseScrolling` is on or off.
3. **48 points of trackpad travel make one step** (was 20).
4. **`UsePreciseScrolling` is off by default.** Trackpad movement is added up into whole steps of 120 with upstream's own accumulation: the first bit of movement gives a step at once, and what is left over is owed. A new gesture (`phase == NSEventPhaseBegan`) starts from nothing. `UsePreciseScrolling=y` brings back fractional sizes (still at 48 points a step, still without momentum).

Mouse look (0070) is unchanged apart from the same sizes.

## What others found

- Wine commit "winemac: Add a registry setting to disable high-resolution scrolling" (May 2014): the `UsePreciseScrolling` setting and why. [wine-cvs](https://www.winehq.org/pipermail/wine-cvs/2014-May/101937.html)
- Wine users list (2012): a program under Wine on the Mac never stopped scrolling until inertial scrolling was turned off in macOS. [wine-users](https://www.winehq.org/pipermail/wine-users/2012-January/101332.html)
- CodeWeavers forums: Magic Mouse and trackpad sending far too many scroll pulses to Windows programs; setting `UsePreciseScrolling` to `n` helps some programs and hurts others. [forum](https://www.codeweavers.com/support/forums/general?msg=172560&t=27), [sPlan tip](https://codeweavers.com/compatibility/crossover/tips/splan-80/trackpad-behavior-zoom-or-scroll)
- Blender on macOS: Mos (a scroll smoothing utility) turns a wheel into many small continuous events. Such tools now go the trackpad way: whole steps, no momentum. [T88295](https://developer.blender.org/T88295)

## Tests

`tests/runtime/wheel.c` (a window that logs every wheel message) with `tests/runtime/wheel-events.swift` (posts three accelerated wheel clicks, a 100-point trackpad gesture and 300 points of momentum to that one process). Expected: six steps of `v 120`. It is a step of `scripts/test-finewine-runtime.sh` and needs the Accessibility permission for the terminal; it is skipped without it.

## Not verified

- Not tried in Arknights, or any game. Not run by hand with a real trackpad or wheel.
- The wheel check in the test script has not run: the session that wrote it had no Accessibility permission.
- That macOS sends one event per wheel click. If a fast spin packs several clicks into one event, it now counts as one step (slightly less than Windows would give).
- Programs that relied on fine trackpad scrolling (Chromium launchers such as HoYoPlay, browsers) now scroll in steps of 120. Chromium smooths each step, so it should still look fine. `UsePreciseScrolling=y` per program is the way back if one does not.
