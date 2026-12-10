# The overlay shown while shaders compile

**Status (2026-11-30): built and in the packaged runtime and `finewine-app/build/FineWine.app`.
Checked with test programs (real compiles through DXMT, MoltenVK and KosmicKrisp, and injected
compiles from ARM64, x64 and 32-bit programs). Not yet seen over a real game, in a full-screen
Space, in Game Mode or on a macOS 15 Mac. The progress bar (added the same day) is built in
`build/finewine-runtime-build` and checked in a trial copy of the runtime; it is not yet in the
packaged runtime or the app.**

> [!NOTE]
> **Status (2026-12-10):** runtime 0098 and 0117 (detail levels), DXMT 0016/0019, MoltenVK
> 0008/0010, mtld3d 0002/0003 and KosmicKrisp 0025/0040 are committed, and the CI bundle check
> looks for `FWShaderOverlayProgressBar`, so the progress bar is no longer only in a trial copy.
> The overlay over a real game, in a full-screen Space and on a macOS 15 Mac is still unchecked.

## What it does

While a program compiles Metal shaders or pipelines, a small capsule appears in the top-right
corner of its window:

```text
⟳ Compiling shaders… 128 (40 waiting)
━━━━━━━━━━━━━━━━━━━━━━━━━━━━──────────
```

N is the number of Metal compiles finished so far in that process. "(M waiting)" appears only
when compiles are under way or a layer knows of more work queued. The capsule fades out 1.5 s
after the last compile and comes back with the next one. A thin progress bar under the text
shows how much of the current burst is done (see "The progress bar" below).

Decisions (user):

- ~~It **always** shows while shaders compile, with no setting.~~ Changed 2026-12-04 (user):
  the Metal HUD window of the menu bar app has a switch and a detail level for it (see
  "Detail levels" below).
- The material is Apple's Liquid Glass (`NSGlassEffectView`) on macOS 26 and later. On macOS
  15-25 it is a dark HUD `NSVisualEffectView` with rounded corners.
- A progress bar under the count (added 2026-11-30).

## Detail levels (runtime 0117, 2026-12-04)

The menu bar app's **Metal HUD…** window has a "Shader compile overlay" card: a switch and a
Compact / Detailed choice. The choice is app-wide (`ShaderOverlay` in FineWineCore, user
default `ShaderOverlayDetail`, compact when unset).

- **Compact** is the capsule described here: "Compiling shaders… N (M waiting)".
- **Detailed** counts whole pipelines when the layer reports them (KosmicKrisp, patch 0040):
  "Building pipelines… 3,412 · 6/s · 1,204 from cache · 7 in progress". The rate is over the
  last 5 s; "from cache" are pipelines Mesa's pipeline cache served whole (no NIR or MSL work),
  which a game's second start is mostly made of. With DXMT or MoltenVK, which report Metal
  compiles only: "Compiling shaders… N · r/s · M waiting".
- **Off** shows nothing; counting, the stuck guard and sleeping go on.

A program starts with `FINEWINE_SHADER_OVERLAY=off|compact|detailed` (every launch plan sets
it). The app also sets the state of the Darwin notification `finewine.shaderoverlay` (1 off,
2 compact, 3 detailed) and keeps its registration open so the system keeps the state; the
overlay reads it on every tick, so a change reaches running games at once. The block grew from
48 to 72 bytes for the pipeline counters (ABI version 1; DXMT 0019, MoltenVK 0010 and mtld3d
0003 carry the new header). `+fwoverlay` traces the capsule's text when it changes.

Why: in Death Stranding 2 the capsule only counted Metal compiles, so thousands of pipelines
coming back from the cache on a second start looked like nothing, and there was no way to
see the pipeline rate.

## How it works

Four graphics layers compile Metal shaders on the Mac side of the game's process: DXMT
(Direct3D 10/11), mtld3d (Direct3D 9), MoltenVK and KosmicKrisp (Vulkan, and through them DXVK,
Wine's vkd3d and vkd3d-proton). Each counts its compiles into one shared block of counters that
Wine's `win32u.so` exports; the Mac driver (`winemac.drv`) draws the overlay from it.

| Piece | Patch | What it does |
|---|---|---|
| Counter block and overlay | `runtime/0098` | `win32u.so` exports `finewine_shader_activity` (`include/wine/finewine_shader_activity.h`, ABI 1); `cocoa_shaderoverlay.m` shows the panel |
| Direct3D 10/11 | `dxmt/0016` | DXBC→AIR translations, and pipeline states made on DXMT's pipeline workers |
| Direct3D 9 | `mtld3d/0002` | MSL libraries and render pipelines, live and prewarm; the prewarm list as "waiting" |
| Vulkan (default) | `moltenvk/0008` | libraries, function specializations, pipeline states, the pipeline cache's background replay |
| Vulkan (second driver) | `kosmickrisp/0025` | libraries, pipeline states and render-pipeline variants; Mesa's `vk_meta` pipelines left out |

### The counter

```c
struct finewine_shader_activity {
    uint32_t version, size;
    uint64_t started, finished;   /* Metal compiles begun / ended in this process */
    int64_t  queued;              /* known work not started yet (optional) */
    uint32_t sleeping, reserved;  /* 1 = overlay idle: the next begin calls wake() */
    void   (*wake)(void);         /* set by winemac once Cocoa runs */
};
```

Every layer copies the header byte for byte (mtld3d has a Rust mirror). A layer finds the block
once with `dlsym(RTLD_DEFAULT)`; while it is missing (another Wine, an older runtime) it tries
again only every 256th call. Per compile: one atomic add before the Metal call, one load of
`sleeping`, one atomic add after. No lock, no allocation, no system call. Only the first compile
after the overlay went idle calls `wake()`, which signals a run-loop source of the overlay's own
(`CFRunLoopSourceSignal` + `CFRunLoopWakeUp`: thread-safe, allocates nothing, never blocks).

Sleep protocol (main thread, when the overlay goes idle): remember the `started` value the idle
decision was made on, set `sleeping = 1`, then read `started` again; if it moved and taking
`sleeping` back succeeds, stay awake. The basis must be the value read before the idle
decision, not a fresh read: `tests/runtime/shader-activity-protocol.c` lost 2 wakes in 10,000
rounds with a fresh read, none in 20,000 with the fixed order.

The lookup only skips calls after a lookup has failed. An earlier draft skipped calls while the
first lookup was in progress, so a compile on a second thread at that moment went uncounted
(DXMT counted 4 of 5 in about half the runs); fixed in all copies before release.

### What counts

N counts **Metal objects**, not Direct3D or Vulkan pipelines:

- DXMT: about 3 per Direct3D 11 draw pipeline (vertex shader, pixel shader, pipeline state).
  A DXMT shader-cache hit skips the translation, but the pipeline state still counts.
- mtld3d: libraries plus pipelines, as its own "pre-warmed" log lines count them.
- MoltenVK: a graphics pipeline is 3, plus 1-2 for each stage with specialization constants. A
  pipeline already in MoltenVK's caches still counts its pipeline state and specializations,
  because MoltenVK calls Metal for them again (Metal's own cache makes them quick).
- KosmicKrisp: a graphics pipeline is 3; one found in Mesa's pipeline cache counts nothing.

Not counted: cache hits and precompiled metallib loads; each layer's own helper pipelines
(DXMT's clear, copy and presenter pipelines; mtld3d's present, blit, clear and upload
pipelines; MoltenVK's support shaders and watermark; KosmicKrisp's `vk_meta`, its own kernels
and device generated commands).

### The panel

- A borderless, non-activating `NSPanel` that ignores the mouse and can never become key or
  main. It is never ordered with `makeKeyAndOrderFront`.
- A child window of the target window, at the target's level, re-added on top when Wine
  re-orders its own child windows. Collection behaviour: full-screen auxiliary, transient,
  ignores cycle.
- Target window, chosen again on every tick: this process's frontmost visible, on-screen,
  top-level Wine window that has a Metal view (and room for the capsule); otherwise its
  frontmost one of at least 320x200 (mtld3d's prewarm, early compiles). Topmost windows are
  allowed (exclusive full-screen games make them).
- Top-right inside the part of the content area that is on the window's screen, 16 pt in,
  below the camera housing in full screen; top-left when the Metal HUD is shown. Wine places
  windows anywhere (a 1920x1080 window on a 1470-point display, one moved partly off the
  screen), and `constrainFrameRect:` only keeps the title bar below the menu bar, so the
  window's own corner can be off screen. When too little of the window is on its screen for the
  capsule, it goes in that corner of the screen's visible frame instead.
- Capsule 36 pt high (corner radius 18): a 16 pt row with the spinner and
  `monospacedDigitSystemFont` 12 medium in `labelColor`, and 5 pt under it the progress bar.
  English only.
- Liquid Glass: `NSGlassEffectView`, style regular, corner radius 18, no tint, under
  `@available(macOS 26.0, *)` (weak-linked; the runtime's minimum is macOS 15.0). The loader
  binaries record SDK 27.3 and have no `NSDesignRequiresCompatibility`, so macOS draws the real
  Liquid Glass.
- Full-screen transitions: the panel is taken off as soon as the window starts entering or
  leaving full screen, and put back on the next tick after it is done.
- Cost: nothing between bursts (no timer, window, observer or animation). During a burst a
  10 Hz main-thread timer, which sets frame, level and text only when they change.

### The progress bar

3 pt high, as wide as the spinner-and-text row, rounded: a track in `labelColor` at 28 % (20 % was too faint
over bright frames) and a fill in `controlAccentColor`. The colours are resolved for the appearance the material gives
the bar (light or dark glass over a bright or a dark frame; dark on the macOS 15 material), so
it reads over both. It is a small view with two Core Animation layers of its own
(`FWShaderOverlayProgressBar`), not an `NSProgressIndicator`: each change is one 0.15 s
animation that the window server runs, set on the existing 0.1 s tick only. The indeterminate
state is a short piece of the fill sliding across the track, also run by the window server;
going into it drops any width animation still running. Coming out of it, the fill grows from
the width the bar last showed as determinate, not from the sliding piece's width.

The overlay takes the compile counters as they stand when it starts (a program may compile
before Cocoa is up), so the first burst counts only what comes after; otherwise its first tick
would count all earlier compiles as done and the bar would start near full.

What it shows, within one burst:

```text
done  = finished - finished when the burst began
total = done + compiling + waiting        (waiting = max(queued, 0))
```

Compiles and queued work the stuck guard gave up on are left out of both. The value is
done / total, with these rules:

- **Never back.** When more work turns up, done / total falls. Then the bar stays where it
  is, and the rest of the bar stands for the work left at that moment: from there it moves on
  as that work is done (value = held + (1 - held) × share of the new remainder done), and is
  full exactly when all of it is. So it never jumps back, and it does not stand still until
  the plain share catches up. When no layer reports a queue (DXMT, KosmicKrisp, MoltenVK
  outside its cache replay), total is only what is done or in flight, so the bar runs ahead
  and slows as it nears the end; it is a sign of progress, not an estimate of time.
- **Unknown is indeterminate.** With nothing compiling and nothing known to be waiting, how
  much is left cannot be told, and the bar would otherwise read 100 %. One such tick holds the
  bar where it is (compiles often follow each other with a gap); two in a row (0.2 s) make it
  indeterminate. It turns determinate again with the next compile.
- **Full, then gone.** When the idle delay (1.5 s) has passed, the bar is filled to 100 %,
  held 0.35 s, and then the capsule fades out (0.3 s). So the capsule goes about 2.2-2.6 s after
  the last compile instead of 1.8-1.9 s.
- **Per burst.** A new burst starts the bar from empty. New work while the bar is full or
  fading also starts it from empty, counting from the compiles done when it was filled.
- Between bursts the bar has no animations: they are removed, and the bar reset, when the
  capsule hides.

Debugging: `WINEDEBUG=+fwoverlay` prints `shown over window … started … finished …`,
`bar full, finished …`, `hidden after … ms, finished …`, `burst with no window` and
`stuck: …`.

Stuck guard: compiles that began and never ended (or a queue that never empties), with nothing
changing for 60 s, stop keeping the capsule up. What the guard gave up on is let go of again as
compiles end and the queue drains, whichever compile or item ended: any end after the guard
fired is taken to be a stuck one. So a compile that begins after a stuck one is never hidden
behind it, even when the stuck one ends first; at worst the capsule stays up longer for a stuck
compile, until the guard fires again. A single real compile that takes more than 60 s with
nothing else moving is also given up on (the capsule goes while it still runs).

`FINEWINE_TEST_OVERLAY_FALLBACK_MATERIAL=1` forces the macOS 15 material for tests; it cannot
hide the overlay.

## What to expect

- **MoltenVK's background replay counts as compiling.** Endfield replays its large pipeline
  cache on MoltenVK's worker threads after start; the capsule can stay up for many minutes
  while that runs.
- Launchers: a Chromium/CEF launcher whose GPU process renders for another process's window
  shows nothing; one that renders in its own process shows the capsule while it compiles.
- The capsule is in macOS screenshots and screen recordings while it is up, never in pictures a
  game takes of its own swap chain.
- Console programs, compute-only programs and off-screen renderers never show it (they have no
  visible Wine window); their compiles are still counted.

## Tests

In `scripts/test-finewine-runtime.sh` (section 6e):

- `tests/runtime/shader-activity-protocol.c`: the sleep and wake protocol, 20,000 rounds, no
  lost wake.
- `tests/moltenvk/shader-activity.c`: native, no Wine. What MoltenVK and KosmicKrisp count step
  by step (compute, specialization constants, graphics, render-pipeline variants, cache hits,
  their own clears/blits/resolves at 0), and that both run unchanged without the block.
- `tests/runtime/shader-overlay.c` with `shader-overlay-driver.m` (injected with
  `DYLD_INSERT_LIBRARIES`): ARM64, x64 and 32-bit windows; checks nothing shows before the
  first compile, the material, text, position, child-window level, focus, the progress bar
  (under the text and inside the capsule, sampled every 50 ms through a burst: determinate,
  advancing, never back, within 0.15 of the share done; indeterminate 0.4 s after the burst;
  full before the capsule goes; empty at the start of the next burst), fade-out between 1.5 and
  3.0 s, wake-up after sleep; the macOS 15 material forced; a console program gets no
  panel; a window moved partly past the screen's right edge (the capsule over its part on the
  screen) and mostly past it (the capsule in the screen's corner). By hand only, about 80 s:
  `FW_OVERLAY_TEST_MODE=stuck` with `shader-overlay.exe stuck <done file> 120` (a compile that
  begins after the stuck guard fired keeps the capsule up after the stuck one ends).
- `tests/runtime/shader-overlay-compile.c`: real compiles. Direct3D 11 through DXMT (20 rounds
  of distinct shaders), Vulkan compute pipelines through MoltenVK and KosmicKrisp (20
  specialization constants), and Vulkan in a console program. Checked through the
  `+fwoverlay` trace: shown, count risen, hidden.

## Not verified yet

- The progress bar over a real game, and the indeterminate state as a player sees it with a
  layer that reports no queue (checked only with the test programs: the injected compiles,
  and DXMT and MoltenVK real compiles through the `+fwoverlay` trace). Looked at in a
  screenshot over the test window's blue and over a near-white window, on glass and on the
  forced macOS 15 material.

- Over a real game, in a full-screen Space, in Game Mode and in captured-display mode
  (`FINEWINE_TEST_FULLSCREEN=1` was not run).
- On a real macOS 15-25 Mac (the fallback material was forced on macOS 27).
- How the glass looks over a live game, and whether glass in a panel that is never key looks
  "inactive".
- DXMT's tessellation and geometry translation thunks and its mesh pipeline-state hook: wrapped
  like the tested ones, never exercised.
- KosmicKrisp's guard for render-pipeline variants of `vk_meta` shaders could not be triggered.
