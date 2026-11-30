# The overlay shown while shaders compile

**Status (2026-11-30): built and in the packaged runtime and `finewine-app/build/FineWine.app`.
Checked with test programs (real compiles through DXMT, MoltenVK and KosmicKrisp, and injected
compiles from ARM64, x64 and 32-bit programs). Not yet seen over a real game, in a full-screen
Space, in Game Mode or on a macOS 15 Mac.**

## What it does

While a program compiles Metal shaders or pipelines, a small capsule appears in the top-right
corner of its window:

    ⟳ Compiling shaders… 128 (40 waiting)

N is the number of Metal compiles finished so far in that process. "(M waiting)" appears only
when compiles are under way or a layer knows of more work queued. The capsule fades out 1.5 s
after the last compile and comes back with the next one.

Decisions (user):

- It **always** shows while shaders compile. There is no setting, no switch in the app, no
  prefix setting and no environment variable to turn it off. The app is unchanged.
- The material is Apple's Liquid Glass (`NSGlassEffectView`) on macOS 26 and later. On macOS
  15-25 it is a dark HUD `NSVisualEffectView` with rounded corners.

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
- Top-right inside the content area, 16 pt in, below the camera housing in full screen;
  top-left when the Metal HUD is shown.
- Capsule 28 pt high, spinner plus `monospacedDigitSystemFont` 12 medium in `labelColor`.
  English only.
- Liquid Glass: `NSGlassEffectView`, style regular, corner radius 14, no tint, under
  `@available(macOS 26.0, *)` (weak-linked; the runtime's minimum is macOS 15.0). The loader
  binaries record SDK 27.3 and have no `NSDesignRequiresCompatibility`, so macOS draws the real
  Liquid Glass.
- Full-screen transitions: the panel is taken off as soon as the window starts entering or
  leaving full screen, and put back on the next tick after it is done.
- Cost: nothing between bursts (no timer, window, observer or animation). During a burst a
  10 Hz main-thread timer, which sets frame, level and text only when they change.

Debugging: `WINEDEBUG=+fwoverlay` prints `shown over window … started … finished …`,
`hidden after … ms, finished …`, `burst with no window` and `stuck: …` (a burst with no change
for 60 s is hidden). `FINEWINE_TEST_OVERLAY_FALLBACK_MATERIAL=1` forces the macOS 15 material
for tests; it cannot hide the overlay.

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
  first compile, the material, text, position, child-window level, focus, fade-out between
  1.5 and 3.0 s, wake-up after sleep; the macOS 15 material forced; a console program gets no
  panel.
- `tests/runtime/shader-overlay-compile.c`: real compiles. Direct3D 11 through DXMT (20 rounds
  of distinct shaders), Vulkan compute pipelines through MoltenVK and KosmicKrisp (20
  specialization constants), and Vulkan in a console program. Checked through the
  `+fwoverlay` trace: shown, count risen, hidden.

## Not verified yet

- Over a real game, in a full-screen Space, in Game Mode and in captured-display mode
  (`FINEWINE_TEST_FULLSCREEN=1` was not run).
- On a real macOS 15-25 Mac (the fallback material was forced on macOS 27).
- How the glass looks over a live game, and whether glass in a panel that is never key looks
  "inactive".
- DXMT's tessellation and geometry translation thunks and its mesh pipeline-state hook: wrapped
  like the tested ones, never exercised.
- KosmicKrisp's guard for render-pipeline variants of `vk_meta` shaders could not be triggered.
