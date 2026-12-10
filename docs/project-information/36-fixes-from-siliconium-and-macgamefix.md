# Fixes taken over from Siliconium and MacGameFix

Status on 2026-11-28: **built and tested with the runtime's test programs; not tried with any
game.** (Later rounds the same day: patches 0073 to 0090, DXMT 0010 to 0014, mtld3d, FFmpeg, Ogg, GLDirect, DualSense, the dialog answerer.)

> [!NOTE]
> **Status (2026-12-10):** everything here is committed. Changed since: mtld3d is now release
> v0.18.0 (`MTLD3D_VERSION` in `finewine-sources.lock`) with `patches/mtld3d` 0001–0003;
> `gl-on-d3d9.c`, `media-vp9.c` and the dialog answerer check are now in
> `scripts/test-finewine-runtime.sh`, so the "not run yet" lines in the GLDirect and answerer
> sections are older than their own status lines; the VP9 transform and `.webm` handler named as
> missing under "Windows Media and VP9 video" are runtime 0083; `FINEWINE_STEAM_OVERLAY` is in
> the Steam bridge source (`runtime-extras/steam-bridge/lsteamclient/unixlib.cpp`). No fix on this
> page is recorded as tried with a game.

**Contents:** [Can Call of Duty run?](#can-call-of-duty-run) ·
[Always-on fixes 0062–0069](#fixes-that-are-always-on-runtime-patches-0062-to-0069) ·
[0073–0082, DXMT 0010–0014](#more-fixes-that-are-always-on-runtime-patches-0073-to-0082-dxmt-patches-0010-to-0014) ·
[DualSense](#dualsense-controllers-runtime-patches-0084-to-0088) ·
[VP9 and WebM](#vp9-and-webm-in-media-foundation-runtime-patch-0083-ogg) ·
[New prefix settings](#new-prefix-settings) ·
[mtld3d](#direct3d-9-straight-to-metal-mtld3d) · [Tests](#tests) ·
[GLDirect](#opengl-games-through-direct3d-9-gldirect) ·
[Windows Media and VP9 (FFmpeg)](#windows-media-and-vp9-video-ffmpeg) ·
[Start-up questions](#call-of-dutys-start-up-questions-app-dialog-answerer) ·
[Starting Wine ahead of time](#starting-wine-ahead-of-time-app) ·
[Infinite Warfare](#call-of-duty-infinite-warfare-runtime-patches-0091-to-0094-fex-patch-0016) ·
[Still to do](#still-to-do) · [Left out](#left-out)

Two other projects run Windows games on Apple silicon and publish their fixes:

- [Siliconium](https://github.com/sirdankdabs/siliconium) (MIT): Call of Duty games, on its
  own x86-64 Wine under Rosetta 2.
- [MacGameFix](https://github.com/MathiasKowoll/MacGameFix) (GPL-3): per-game fixes for
  CrossOver and Steam Play tools, and patched Wine modules for DualSense controllers.

Neither one's Wine can be used as it is: both are x86-64 builds for Rosetta, and FineWine is
ARM64 Wine with FEX. What carries over is their source patches and what they found. This page
lists what was taken over, what is still to do, and what was left out on purpose.

## Can Call of Duty run?

The older games, up to Black Ops 4 (2018), are what Siliconium runs. Call of Duty from 2019
onwards (Modern Warfare 2019 and later, Warzone) has Ricochet, an anti-cheat that runs in the
Windows kernel. That cannot work under Wine, here or anywhere else, and Siliconium does not
attempt those games either.

## Fixes that are always on (runtime patches 0062 to 0069)

| Patch | What was wrong | Found by |
|---|---|---|
| 0062 | A relative timer set close to -MAXLONGLONG overflowed in wineserver (Forza Horizon 6: 88,000 timer requests a second) | MacGameFix |
| 0062 | The status of an asynchronous request was written and read with ARM64 instructions that fault across a 16-byte boundary, where an x64 program under FEX can put it | MacGameFix (the write), FineWine (the reads) |
| 0062 | Two threads calling FlushProcessWriteBuffers at once could hang on macOS (Black Ops III Mod Tools, the Concurrency Runtime) | Siliconium |
| 0063 | IPv4 socket options on a dual-stack IPv6 socket failed on macOS (Forza Horizon 6 online) | MacGameFix |
| 0064 | CredEnumerateW failed when the Mac's keychain had nothing to add, so Xbox sign-in was asked for at every start (Forza Horizon 6) | MacGameFix |
| 0065 | SetThreadIdealProcessorEx, FindPackagesByPackageFamily, GetPointerDevice and a device's enumerator name were missing (Embree, EA SPORTS FC 27, 2XKO) | Siliconium, MacGameFix |
| 0066 | DirectWrite font sets could not be searched by family, and Direct Manipulation could not be set up (GPUI programs: Zed, the Swofty launcher) | MacGameFix |
| 0067 | The media source's video frames had no 2D buffer (METAL GEAR SOLID: Peace Walker) | MacGameFix |
| 0068 | A D3D9Ex request for a shared resource returned success and no handle (Nioh, Nioh 2, Persona 5 Strikers) | MacGameFix |
| 0069 | Controller rumble held up controller input (the rumble report was written under xinput's lock) | Siliconium |

Each patch's description says what changed in detail. Two have a switch to put the old
behaviour back: `FINEWINE_DUALSTACK_IPV4_OPTIONS=0` (0063) and `FINEWINE_D3D9_SHARED_FAIL=0`
(0068, for programs that ask for a shared handle they never use and fail without one).

Siliconium also builds Wine's 32-bit DirectSound mixer with SSE2 maths (7 times faster for
it). Nothing to take over there: Wine 11.21 builds its 32-bit modules with clang and `-msse2`,
and clang then does their floating-point arithmetic with SSE already (checked in the built
`dsound.dll` and `ucrtbase.dll`). The gain was in Siliconium's own build, which did not.

## More fixes that are always on (runtime patches 0073 to 0082, DXMT patches 0010 to 0014)

| Patch | What was wrong | Found by |
|---|---|---|
| 0073 | A GPU's 32-bit memory size in the registry was cut with the Mac's 64-bit ULONG_MAX: 0 for an exact multiple of 4 GB, too small above 4 GB (Battle.net, Black Ops 4) | Siliconium |
| 0074 | 16bppGray lost its low 8 bits converted to 64bppRGBA, and the support check did not ask the conversion it goes through (Black Ops III Mod Tools) | Siliconium |
| 0075 | InternetGetConnectedState scanned every network adapter on each call, about 10 ms on a Mac (Call of Duty: WWII online at 38 FPS against 65 offline) | Siliconium |
| 0076 | A window a game minimized before it was first active stayed minimized when the user switched to it, and a related activation fault (`FINEWINE_ACTIVATION_FIXES=0` turns both off) | Siliconium |
| 0078, 0079 | Audio outputs were not listed through SetupAPI with their container, and XAudio2 always played on the default output (DualSense games find the pad's output that way) | MacGameFix |
| 0080 | A wired DualSense and its audio output had nothing in common, so games could not find the haptics output | MacGameFix |
| 0081 | `QueryVideoMemoryInfo` accepted any node (an Unreal freeze), `D3D_FEATURE_LEVEL_1_0_CORE` was refused, Direct3D 12 resources had no destruction notifier | MacGameFix |
| 0082 | The Windows Media reader's samples gave no length through `INSSBuffer::GetLength` | FineWine, while testing the FFmpeg decoders |
| DXMT 0010 | Tessellation of quads could make one workload more than there was room for (Advanced Warfare, Infinite Warfare, WWII) | Siliconium |
| DXMT 0011 | A three-float typed buffer view read one float per element (Mortal Kombat 11's faces) | MacGameFix |
| DXMT 0012 | A texture asked for with 8 samples failed instead of getting the most the GPU has (Black Ops III) | Siliconium |
| DXMT 0013 | A render target larger than the depth buffer was refused, and the old targets stayed bound (Black Ops III) | Siliconium |
| DXMT 0014 | God of War's depth prepass and main pass computed depth differently (white specks) | MacGameFix |

MacGameFix's other Direct3D 12 and display cases were checked against this Wine and are not
bugs here (monitor enumeration, a root signature without RTS0), or belong to D3DMetal. The
rest of the DualSense series is in runtime patches 0084 to 0088, below.

## DualSense controllers (runtime patches 0084 to 0088)

The rest of MacGameFix's series, with its options as the prefix settings in the new
"DualSense controller" card (variables `FINEWINE_DS_*`, set for the whole prefix; a program's
own variables may not set them, because the HID side and the audio side must agree):

- a Bluetooth DualSense shown to games as the same pad on a cable, with its haptics sent over
  Bluetooth (0084);
- XInput rumble, or the pad as an XInput controller, and trigger effects for games that set
  none (0085); effects in place of the game's own, and rumble flag 0x02 (0088);
- a DualSense Edge shown as a DualSense, also by its audio device's name (0086);
- a DualSense shown as a DualShock 4, for games whose Sony code knows only that (0087).

All off by default, except an improved rumble emulation for old-style rumble on a wired pad
(on; "Improved rumble" turns it off). **Not tried with a controller:** none was connected.

## VP9 and WebM in Media Foundation (runtime patch 0083), Ogg

A VP9 decoder transform (`CLSID_MSVPxDecoder`) and `.webm`/`.mkv` byte stream handlers are
registered, for games that ask before they play (Ninja Gaiden 4). Not for 32-bit programs:
there the decoder transforms give no frames yet. Ogg, Vorbis and Theora come from libogg
1.3.6, libvorbis 1.3.7 and libtheora 1.2.0 (xiph.org, pinned in `finewine-sources.lock`) with
GStreamer's own plugins.

## New prefix settings

| Setting | Default | Variable | Patch |
|---|---|---|---|
| Raw mouse movement | off | `FINEWINE_RAW_MOUSE=1` | 0070 |
| Faster x87 maths | off | `FEX_X87REDUCEDPRECISION=1` | FEX's own option |
| Match the audio device's buffer | on | `FINEWINE_AUDIO_DEVICE_PERIOD=0` turns it off | 0072 |
| Restore game brightness after switching apps | on | `FINEWINE_RESTORE_GAMMA=0` turns it off | 0071 |
| Full screen at the display's own resolution | off | `FINEWINE_NATIVE_DISPLAY_MODE=1` | 0077 |
| Direct3D 9 and older: WineD3D, DXVK or mtld3d | WineD3D | `lib/dxvk` or `lib/mtld3d` on `WINEDLLPATH` | see below |
| Start Wine ahead of time | off | none (the app starts `wineserver -p120`) | none, see below |

- **Raw mouse movement.** While a game hides the cursor to aim, the mouse is detached from
  it and every movement goes to the game as a delta; the cursor is not warped back to the
  centre each time, and AppKit's merging of mouse moves is off. Without it, a 1000 Hz mouse
  stuttered. Two parts of patch 0070 are always on, as plain fixes: a click no longer moves
  the cursor back to where it was before the game last moved it (the view jumped when aiming
  and firing together), and on macOS 26 an invisible cursor replaces hiding it, which had
  lowered the frame rate with a fast mouse.
- **Faster x87 maths.** FEX's reduced-precision mode: x87 arithmetic with 64 bits instead of
  80. This is FEX's counterpart to Siliconium's x87sidecar, which speeds up Rosetta's x87 path
  and cannot work with FEX. Older 32-bit games (classic Call of Duty) use the x87 unit a lot.
- **Match the audio device's buffer.** Wine 11.21 already asks the device for blocks of its
  own size for a stream at the device's sample rate, so Siliconium's fix was mostly there.
  What was left: a stream at another rate asked for the wrong size, and a stream that moved to
  other headphones (patch 0041) kept the old device's size. Whether this removes the crackling
  that was reported with Bluetooth headphones has not been heard on real hardware.
- **Restore game brightness.** The last gamma ramp the game set is applied again when it comes
  back to the front. Call of Duty came back at half brightness after Command-Tab.
- **Full screen at the display's own resolution.** On a scaled Retina desktop macOS draws
  everything at twice the size and shrinks it; Siliconium measured about half the frame rate
  (Black Ops 75 against 153 FPS). While a game is full screen and active, the display is
  switched to the unscaled mode of the same size at the same refresh rate, and back when the
  game leaves full screen or the user switches away; the switch is made for this process only
  (`kCGConfigureForAppOnly`), which macOS undoes when the process ends, also if it crashes
  (not tried). Nothing happens on a display that
  has no such mode. Not tried by hand: switching the display mode is not done in tests.
- **Direct3D 9 and older.** The earlier switch "Direct3D 9 and older on Vulkan" is now a choice
  of three; a prefix that had DXVK keeps it.

## Direct3D 9 straight to Metal (mtld3d)

[mtld3d](https://github.com/athei/mtld3d) (Zlib licence) translates Direct3D 9 to Metal
itself, with no OpenGL or Vulkan in between. Siliconium measured 150 to 160 frames a second
with it in the classic Call of Duty games. It is made for an ARM64 Wine that runs x64 code
through FEX, as FineWine's is.

- **Where it comes from.** Its Windows side comes from the project's release v0.15.5, as it
  is: building it needs Microsoft's MSVC runtime and Windows SDK, which the FineWine build does
  not use. `finewine-sources.lock` pins the release by tag, checksum and the commit its tag
  points at (`MTLD3D_*`), and `scripts/build-mtld3d.sh` checks them.
- **Its Mac side is built here.** A 32-bit program's memory is a 4 GB window high in the
  address space in a FineWine runtime (runtime patch 0043), and the release's Mac side used
  the 32-bit addresses it is handed without the window's base: a 32-bit program hung in its
  first call. `patches/mtld3d/0001` adds the base where the Mac side reads or writes the
  program's memory, as DXMT patch 0008 does for DXMT. Built with Homebrew's Rust from the
  same commit; the crates come from crates.io, pinned by the project's `Cargo.lock`.
- **Where it is in the runtime.** Only its `d3d9.dll` is in `lib/mtld3d`, which the setting puts
  on `WINEDLLPATH`. `mtld3d.dll` and `mtld3d.so`, which `d3d9.dll` calls, are with Wine's own
  libraries: Wine loads them only when the prefix has a marker for them, and it makes the
  markers for what is in `lib/wine` when it sets a prefix up or updates it (it updates by itself
  after the runtime changed). From `lib/mtld3d` alone a prefix made earlier failed with
  "mtld3d.dll not found".
- **In the app**, it is the third choice for "Direct3D 9 and older". Its logs go to the
  prefix (`.finewine-mtld3d-logs`). Its shader cache stays beside the game's program
  (`mtld3d_shaders.bin`): mtld3d has no setting to move it. Clearing shader caches removes it.
- **Checked:** `tests/runtime/d3d9-draw.c` draws and presents through mtld3d as x64 and as a
  32-bit program, and mtld3d's own log shows it drew; clears, texture formats and resource
  churn were also run by hand for both. **Not checked:** any game.


## Tests

`scripts/test-finewine-runtime.sh` runs, for these patches:

- `flush-buffers.c`: concurrent flushes with a watchdog, an OVERLAPPED across a 16-byte
  boundary, a timer set as far ahead as possible (x64 and 32-bit).
- `dualstack-sockopt.c`: the four options on a dual-stack socket, with and without the switch.
- `cred-enumerate.c`, `missing-functions.c`, `dwrite-matching.c`.
- `media-2d-buffer.c`: NV12 and I420 frames from the media source (ARM64 and x64).
- `xinput-rumble.c`: return codes without a controller.
- `audio-period.c`: a stream's period and buffer at the device's rate and at another rate;
  only silence is played.
- `x87-precision.c`: 80-bit x87 arithmetic, and 64-bit with the setting (x64 and 32-bit).
- `gpu-memory-size.c`, `wic-64bpp.c`, `netstate.c` (also that the answer is kept),
  `audio-endpoints.c` (plays nothing), `d3d12-guards.c` (ARM64 and x64, with and without DXMT).
- `d3d9-draw.c` through mtld3d, x64 and 32-bit, with mtld3d's log as proof that it drew.
- `media-wm.c`: WMV and WebM clips through Media Foundation, IWMSyncReader and the WMV and
  WMA decoder DMOs (ARM64 and x64).
- `gl-on-d3d9.c`: on Wine's OpenGL, and through GLDirect on DXVK (32-bit).
- `media-vp9.c`: the VP9 decoder transform and the `.webm`/`.mkv` handlers (ARM64 and x64; none
  for 32-bit); `media-wm.c` with a `.ogg` and a `.ogv` made by `make-ogg.c`.
- `dialog-answerer.c`: the answers to Call of Duty's start-up questions, in an x64 program.

Not covered by any test: raw mouse movement and gamma (both need real input and a display),
rumble on a real controller, the d3d9 change (needs a window and a GPU), and every game named
above.

## OpenGL games through Direct3D 9 (GLDirect)

Status on 2026-11-28: **draws in `tests/runtime/gl-on-d3d9.c` through DXVK since runtime patch
0090; offered per program in the app; not tried with a game.** "What is missing in Wine" below
says what 0090 had to add.

Old OpenGL games such as Call of Duty (2003) and United Offensive are slow on Apple's OpenGL,
which waits for the GPU at each of the many small vertex-buffer updates such a game makes in
a frame. GLDirect 5 is an `opengl32.dll` that runs a program's OpenGL 1.x on Direct3D 9 (Mesa
6.0 inside). With DXVK's Direct3D 9 in the same process that becomes Vulkan and Metal.
Siliconium measured Call of Duty's timedemo at about 44 frames a second on Apple's OpenGL and
about 150 through GLDirect and DXVK, on an M1 Pro at 2560x1440.

### Build

`scripts/build-gldirect.sh` (steps `fetch`, `source`, `apply`, `build`, `install`).
`scripts/build-finewine.sh` runs it after DXVK, so a full runtime build has it; it is not
yet in that script's list of parts that must be there, because the app does not offer it.

- Source: github.com/MrRendroc/gldirect at the commit in `finewine-sources.lock`
  (`GLDIRECT_COMMIT`). `fetch` clones it into `build/gldirect-download/gldirect` when there
  is no clone yet and checks out that commit; `source` checks the commit and builds from a
  copy of it.
- `patches/gldirect/0001`: Siliconium's patch, unchanged, with a header naming its origin.
  It ports GLDirect to mingw and adds S3TC textures, a cache of compiled effects, effects
  compiled on a worker thread, and the GL alpha test, GL fog and GL's directional lights done
  in the generated shaders (through DXVK the Direct3D versions of these drew foliage without
  branches and distant scenery without fog).
- Siliconium's gcc flags, file lists (`gld9.vcxproj` and `MesaLib.vcxproj`, Release|Win32, read
  from the project files) and link line, with llvm-mingw's clang. Clang needs one flag more,
  `-Wno-error=incompatible-pointer-types` (a `GLD_4D_VERTEX **` passed as `void **` in two
  files), and no source changes, so there is no FineWine patch.
- `__DATE__` and `__TIME__` (in the renderer string) come from the pinned commit's date
  through `SOURCE_DATE_EPOCH`, so the same source gives the same DLL.
- The result has the same 447 exports and the same imports as Siliconium's own build. It
  links `d3dx9_43`; `d3d9.dll` and `d3dcompiler_43.dll` are loaded when needed.

`install` puts `opengl32.dll` and `gldirect.ini` in `lib/gldirect/i386-windows` and the
licences in `lib/gldirect/LICENSE.txt`, and adds a `gldirect` entry to `runtime.json`'s
graphics list: `{"dllPath": "lib/gldirect/i386-windows", "overrides": {}}`. It has the usual
two fields because the app reads every graphics entry that way. Here `dllPath` is the folder
to copy from, never one for `WINEDLLPATH`, and `overrides` stays empty: `opengl32=n,b` is set
by the app for the chosen program only (see `docs/finewine-runtime-format.md`).

Licences: GLDirect (SciTech Software), Mesa 6.0 and Siliconium's changes are all MIT. The
three notices are in `runtime-extras/gldirect/LICENSE.txt`, which the install copies.

### What is missing in Wine (fixed by runtime patch 0090)

Patch 0090 teaches vkd3d-shader's fx_2_0 writer shaders compiled in a pass (or taken from a
shader parameter or a constant array element of the right kind), sampler parameters with their
states, and the `Sampler[n]`/`Texture` states. Still not written: numeric states set from
parameters or expressions (preshaders). What was found before it:

GLDirect writes a Direct3D effect (HLSL text) for every OpenGL state it meets and builds it
with `D3DXCreateEffect`. Siliconium's cache instead compiles it with `D3DCompile(..., "fx_2_0")`
from `d3dcompiler_43` and builds the effect from the binary. In Wine both end in vkd3d-shader's
effect writer, and in Wine 11.21 (vkd3d 2.1) that writer cannot produce what GLDirect needs:

- a pass's `VertexShader = compile vs_2_0 VS();` and `PixelShader = ...`: only constant
  state values are written (`write_fx_2_state_assignment` in `libs/vkd3d/libs/vkd3d-shader/fx.c`);
- any `sampler` variable: "Writing fx_2_0 sampler objects initializers is not implemented",
  even without a `sampler_state` block (`write_fx_2_object_initializer`);
- `Sampler[0] = (Sampler0);` in a pass: not a known state name.

Each of these stops the compile. Checked by building that vkd3d-shader on the Mac and
compiling effects shaped like GLDirect's: an untextured one, a textured one with
`sampler_state`, and two textured ones without it all fail. GLDirect then falls back to its
default effect, which has a `compile` pass too and fails the same way, and draws nothing.
Reading a binary fx_2_0 effect is fine in Wine's d3dx9 (`d3dx9_effect_init_from_binary`).
CrossOver 26.3's vkd3d 1.18 cannot write state assignments at all. How Siliconium's effects
compile is not clear from its sources; a Microsoft `d3dcompiler_43.dll` in its prefix would
explain it, but nothing in its scripts installs one.

Two ways to make it draw:

1. **Teach vkd3d-shader's fx_2_0 writer** the three things above: a shader compiled in a pass
   (an anonymous shader object, as the fx_4 writer already does), sampler objects with their
   `Texture` state, and the `Sampler[n]` pass state. A FineWine runtime patch on
   `libs/vkd3d`; only Windows-side modules change (`d3dcompiler_*`, `d3dx9_*`). This is the
   way that needs nothing from outside.
2. Microsoft's `d3dcompiler_43.dll` (DirectX June 2010 redistributable), beside the game with
   `d3dcompiler_43=n`, and `GLD_SHADER_CACHE` set: GLDirect compiles with it and Wine's d3dx9
   builds the effect from the binary. This needs a download and Microsoft's licence, so it
   is for a quick check by hand, not for shipping.

### How the app should turn it on

A per-game choice ("OpenGL through Direct3D 9") for 32-bit OpenGL programs, offered only when
`runtime.json` has the `gldirect` entry and `dxvk-d3d9`:

- **Copy `opengl32.dll` and `gldirect.ini` beside the program** that loads OpenGL (for Call
  of Duty, the game's folder) and remove them again when the choice is turned off, only if
  they are still the runtime's (compare the files). Nowhere else works: Wine never takes a
  native DLL from WINEDLLPATH (only files marked as builtins load from there), and a copy in
  `syswow64` would replace Wine's own `opengl32` for every program in the prefix. GLDirect
  also refuses to start from the system folder: it then looks for a registry configuration
  that this build does not have and shows "GLDirect has not been configured".
- **`opengl32=n,b`** for that program: `WINEDLLOVERRIDES` for the launch, or
  `HKCU\Software\Wine\AppDefaults\<exe>\DllOverrides` `opengl32=native` as Siliconium does.
  Programs without the file beside them still get Wine's OpenGL.
- **DXVK's Direct3D 9 in the same process**, as with the choice "DXVK (Vulkan)" of the setting
  "Direct3D 9 and older" (`LaunchPlan.swift`, `direct3D9Backend`: `lib/dxvk` first on WINEDLLPATH,
  `FINEWINE_DXVK_FEATURES=1`, `DXVK_LOG_LEVEL=none`, `DXVK_STATE_CACHE_PATH`). It has to be
  on whenever GLDirect is: a process has one `opengl32` module, so Wine's own Direct3D 9
  would run its OpenGL renderer on GLDirect.
- **`WINE_D3D_CONFIG=renderer=no3d`** (or `AppDefaults\<exe>\Direct3D` `renderer=no3d`):
  Call of Duty asks DirectDraw for the amount of video memory, and Wine's DirectDraw would
  otherwise start WineD3D's OpenGL renderer, on GLDirect, in the same process.
- `gldirect.ini` (read from GLDirect's own folder; without it GLDirect will not start):
  no splash screen, no log file (it writes `gldirect.log` beside itself by default), no wait
  for the display refresh, full-screen blits instead of flips, single-threaded Mesa.
  These are Siliconium's settings.
- Environment, all optional: `GLD_SHADER_CACHE=<Windows path>` keeps compiled effects
  between starts (Siliconium uses one folder for Call of Duty and United Offensive; in
  FineWine it belongs in the prefix next to DXVK's cache, so that it can be cleared with it);
  `GLD_ASYNC_EFFECTS=1` compiles new effects on a worker thread (needs the cache; worst frame
  220 to 37 ms for Siliconium); `GLD_CINEMATIC_FIX=1` keeps Call of Duty's intro movies
  visible on displays that are not 4:3. `GLD_SHADER_ALPHATEST=0`, `GLD_SHADER_FOG=0` and
  `GLD_LIGHT_EYEDIR=0` put GLDirect's old behaviour back.

### Test

`tests/runtime/gl-on-d3d9.c`, a 32-bit OpenGL 1.1 program: a small window, a WGL context, a
blue clear, one triangle with a texture (opaque red and transparent green halves), linear fog
and an alpha test, read back with `glReadPixels` before the swap. It prints
`gl-on-d3d9: ok <GL_RENDERER>`; GLDirect's renderer string starts with "GLDirect". It shows
one cleared frame first, so that the window is ready before the frame that is read back.

It has not been run yet, and it is not in `scripts/test-finewine-runtime.sh` yet. It is meant
to run twice: on Wine's own OpenGL as a real check, which also checks the test itself, and
with GLDirect and DXVK as a note only. That second run is expected to fail until Wine can
compile GLDirect's effects (the clear should come through, the triangle not), so it must not
fail the suite; nor should a runtime without `lib/gldirect`.

## Windows Media and VP9 video (FFmpeg)

Status on 2026-11-28: **built into the dependencies and checked with GStreamer on its own;
not yet run with Wine or a game.** MacGameFix found that games' WMV and VP9 videos fail on
CrossOver for want of a decoder: Nioh's WMV3 decoder DMO does not even construct without
GStreamer's libav plugin. MacGameFix links its own small FFmpeg into a Windows DLL; FineWine
gives the decoders to Wine's GStreamer instead, so every path Wine already has (Media
Foundation's source reader and decoders, DirectShow, wmvcore's WM reader) gets them at once.
Those paths reach GStreamer two ways (page 34): the readers decode inside the media source
with decodebin, while a game's own graph, as in Nioh, uses the WMV and WMA decoder DMOs,
which go through wg_transform and take the first element that fits, with no fallback.

- FFmpeg 6.1.6, LGPL 2.1, shared, with only the decoders games use: WMV1/2/3, VC-1, WMA 1/2,
  Pro, Lossless and Voice, VP8, VP9, Opus, MPEG-1/2, MPEG-4 Part 2, MS MPEG-4 v1-v3, H.263,
  ADPCM and PCM (MacGameFix's list, and the AVI codecs older games use), and Indeo 2-5,
  Cinepak, Microsoft Video 1 and RLE and GSM for late-1990s AVI cutscenes. MS and IMA ADPCM
  are decoded by GStreamer's own adpcmdec: FFmpeg's IMA decoder cannot open what avidemux
  gives it. Not 9.0.2 as
  MacGameFix uses: CrossOver's gst-libav 1.24.4 does not build against FFmpeg 7 or newer.
- gst-libav 1.24.4 and asfdemux from gst-plugins-ugly 1.24.4, from CrossOver's archive.
- macOS keeps H.264, HEVC and AAC: this FFmpeg has no decoder for them.
- Ogg, Vorbis and Theora (older games' `.ogg` music and `.ogv` cutscenes): GStreamer's own
  oggdemux, vorbisdec and theoradec from gst-plugins-base, on libogg 1.3.6, libvorbis 1.3.7
  and libtheora 1.2.0 (BSD-style licences), the newest stable releases on 2026-11-28. They are
  not in CrossOver's archive, so they come from Xiph.org's release archives
  (downloads.xiph.org/releases), pinned in `finewine-sources.lock` by version and checksum
  (`LIBOGG_*`, `LIBVORBIS_*`, `LIBTHEORA_*`; the checksums matched Xiph.org's SHA256SUMS
  files). Shared libraries, like the rest; libvorbis's configure has `-force_cpusubtype_ALL`
  taken out before it runs (today's linker refuses it), and no source file is changed.
  Their decoders have rank primary, and gst-libav offers none for Vorbis or Theora, so
  nothing competes. The plugins also bring GStreamer's Vorbis and Theora encoders, which
  gst-plugins-base builds together with the decoders. No Wine change: Media Foundation's
  resolver should fall back to the GStreamer media source for `.ogg` and `.ogv`, which have
  no handler of their own (read in Wine 11.21's code, not yet run under Wine). DirectShow
  was not checked.
- Licence texts of every bundled library (libogg, libvorbis and libtheora included, with
  libtheora's statement from On2 about VP3), a `SOURCES.txt` with each source archive, its
  address and checksum, and FFmpeg's configure line go with the runtime
  (`share/finewine/licenses`). The archives themselves are not attached to releases yet.
- Packaging refuses a runtime whose Mac-side files still name Homebrew or the build folder.
  The current winedmo.so is linked to Homebrew's FFmpeg, so Wine is configured and built
  again first.

Page 34 ("Media playback") has the table of what plays. Still missing from what MacGameFix
found: a VP9 decoder transform registered with Media Foundation and a `.webm` handler, which
games that ask before they play need.

Test: `tests/runtime/media-wm.c`, a WMV (WMV2, WMA2) and a WebM (VP9, Opus) made with
Homebrew's ffmpeg in the suite, through Media Foundation's source reader and IWMSyncReader,
and the WMV's compressed samples through the WMV and WMA decoder DMOs, the path Nioh takes.
Each run has a 90-second limit, so a stalled pipeline cannot hang the suite.

Ogg test: the same program's Media Foundation way reads a `.ogg` (Vorbis) and a `.ogv` (Theora
and Vorbis), for ARM64 and x64. Homebrew's ffmpeg cannot make the `.ogv`: it is built without
libtheora and libvorbis, has no Theora encoder at all, and its own Vorbis encoder is
experimental. So `tests/runtime/make-ogg.c`, a small Mac program, makes both files with the
GStreamer of `build/finewine-deps` (its Theora and Vorbis encoders, fed through appsrc). Run
natively, the files decode through oggdemux, theoradec and vorbisdec (60 frames, 88 audio
buffers); they have not been read under Wine yet.

## Call of Duty's start-up questions (app, dialog answerer)

Status on 2026-11-28: **built; the unit tests and `tests/runtime/dialog-answerer.c` pass (an x64
program inside Wine); not tried with a game.**

Call of Duty games up to WWII ask in Windows message boxes, before they read their settings,
"Set Optimal Settings?" (or "Recommended Settings Updated") and, after a start that did not end
normally, "Run In Safe Mode?". Either "Yes" replaces the player's video settings, and each box
waits for a click. Black Ops 4 also asks "Minimum System Requirements Warning" when it reads
the graphics memory too low (patch 0073 fixed the cause here).

Siliconium does two things. It answers the boxes with small helpers (`dialog-guard.c`,
`bnet-guard.c`), and its launch script also removes the games' "did not quit properly"
markers (`__<exe>`, `BlackOps3.start`, `BlackOps4.start`), passes `+set com_recommendedSet 1`
and writes empty `configure*.cfg` files for some games. Those are per-game edits of the game's
own folder and command line, made before each start, and Siliconium keeps the helper anyway for
what they do not cover (other games, the hardware check). FineWine does only the helper:

- `runtime-extras/dialog-answerer/dialog-answerer.c`, FineWine's own program after Siliconium's
  two. It watches the programs named on its command line, finds their visible dialog boxes
  (`#32770`), reads the title without sending the box a message, and presses the box's own
  button with `WM_COMMAND` (`SendMessageTimeout`, 2 s; a box whose game did not take the answer
  in time is tried again on the next round): "No" for the safe-mode and
  optimal-settings titles (Siliconium's list, eight languages), "Yes" for "Minimum System
  Requirements". Nothing outside those programs' boxes is touched, and nothing on the Mac.
  Each answer is written to its log, with the box's text. It ends 10 seconds after the last of
  the programs has gone (a game that starts itself again through Steam is still watched), or
  after 5 minutes when none appeared.
- `scripts/build-dialog-answerer.sh <runtime>` builds it for aarch64, x86_64 and i386 into
  `lib/finewine/dialog-answerer/<arch>-windows/finewine-dialog-answerer.exe`, with its licence
  notice (Siliconium's MIT notice). `scripts/build-finewine-runtime.sh package` runs it.
- `GameFixes.startupDialogExecutables`: the Steam app ids and programs, from Siliconium's game
  table (Call of Duty, United Offensive, 2, 4, World at War, MW2, MW3, Black Ops, Black Ops II,
  Ghosts, Advanced Warfare, Black Ops III, Infinite Warfare, WWII; 22 app ids). It is part of
  the prefix setting "Known fixes for games".
- The app starts the answerer (the ARM64 build first: no x64 emulator needed) beside such a game,
  when it starts the game itself and when Steam does (`runForSteam`, where it is ended with the
  game so that Steam is not kept waiting, unless it has ended by itself already: its pid could
  belong to another process by then). It is not listed among a prefix's running programs.

Not done: Black Ops 4 is started by Battle.net, which has no Steam app id, so no fix entry
starts the answerer for it; the "Yes" answer is there for when that is wired up.

Test: `tests/runtime/dialog-answerer.c`, an x64 program that shows the three questions and a
fourth box that must be left alone (Yes, No and Cancel; its watchdog presses Cancel, so a Yes
or a No from the answerer shows), each with a watchdog that presses the wrong answer if the
answerer missed it. Not run yet; for `scripts/test-finewine-runtime.sh`.

## Starting Wine ahead of time (app)

Siliconium starts `wineserver -p 120` and `wine cmd /c exit` when its app opens, about 4 s faster
starts under Rosetta. Measured first with FineWine's runtime on the development Mac (Apple silicon),
`wine cmd /c exit` in a fresh prefix, `WINEDEBUG=-all`, three runs each:

| State before the start | Times (s) | Mean |
|---|---|---|
| Nothing running (`wineserver -k` before each) | 3.15, 2.10, 3.82 | 3.02 s |
| Only `wineserver -p120` running | 2.18, 2.42, 3.93 | 2.85 s |
| `wineserver -p120`, then one `wine cmd /c exit` (Siliconium's way) | 0.27, 0.27, 0.24 | 0.26 s |
| Another Wine program alive in the prefix | 0.27, 0.27, 0.27 | 0.27 s |

The server alone saves almost nothing: the time goes into Wine's own background processes
(services, plugplay, winedevice, svchost), which a server set to stay keeps after the last
program closed. Those use about 120 MB (resident) while they wait, and no CPU to speak of.
`wineserver -p120` itself returns in 5 ms.

These are times of Wine itself with an empty program; no game and no start through the app was
timed.

So the app does it, as the prefix setting **Start Wine ahead of time**. It is off by default
until it has been tried by hand in the app (see "Still to do").

- When a prefix has been selected for 1.5 s and nothing runs in it: `wineserver -p120`, then
  `wine cmd /c exit` (Wine Mono and Gecko offers off, as for an update), run to its end. Not for
  a prefix on an external drive: Wine keeps files in the prefix open, and a drive in use cannot
  be ejected. There Wine stays ready only after a program the user started (below), so a drive
  can need up to two minutes after the last program, or Stop, before it can be ejected.
- When a program is started: `wineserver -p120` first (it changes nothing when a server runs),
  so Wine stays ready for two minutes after the program, for a game that starts itself again
  or a launcher's game.
- The server started ahead of time has the prefix's environment. Wine's server reads
  `WINEMSYNC` and `WINEMSYNC_QLIMIT`, and a program that does not agree with it cannot start
  ("Server is running with WINEMSYNC but this process is not"). A program with its own values
  for them therefore ends idle Wine first and starts without `-p120`, with a server of its own
  that ends a few seconds after it, as before.
- Never for a prefix Steam made: Steam waits for the prefix's server to end (`wineserver -w`)
  before it counts a game as closed.
- A prefix with only Wine's background processes left is not shown as running, so Move,
  snapshots and Delete stay available; they end Wine first as before (`prepareForCopy`,
  `wineserver -k`, which saves the registry and waits for the server to end). Duplicate now does
  the same when no program runs: the server writes the registry out only now and then, and a
  copy would otherwise have an old one. Force shut down and Stop are unchanged.
- While a prefix is moved, snapshotted, restored, duplicated or deleted, Wine is not started
  ahead of time in it (`WineAheadGate`). A start that is already under way is finished before
  the work begins, so the work's own ending of Wine catches all of it; a start still waiting
  for its 1.5 s is cancelled when any work on the prefix begins.
- Apply ends Wine started ahead of time first, with the runtime it runs on (its background
  processes keep the settings they started with, and a server of another runtime cannot serve
  the new one's programs), and starts it again afterwards when the prefix is still selected.
  When the runtime changes it ends idle Wine in any case, also Wine left from before FineWine
  was opened again.
- Removing a runtime ends idle Wine in the prefixes that use it, and regenerating a runtime
  ends idle Wine in every prefix first: a server running on old files would outlive them. An
  app update that replaces the built-in runtime goes through quitting, which ends Wine only in
  the prefixes FineWine warmed in that run (not checked).
- Quitting FineWine ends it in the prefixes where no program runs.
- The server is started with its output to /dev/null: it keeps the standard error it is given,
  and the app would otherwise wait on that pipe until the server ended (`LaunchPlan.discardsOutput`).

Not checked by hand in the app: the timing of a real game start, the Running badge, Apply,
quitting, a move right after a game, a program with `WINEMSYNC=0`, duplicating, a prefix on an
external drive, and removing or regenerating a runtime. Quitting with a program open now always waits the
five seconds of grace before Wine is ended with `wineserver -k`, because the server stays.

## Call of Duty: Infinite Warfare (runtime patches 0091 to 0094, FEX patch 0016)

**Found while getting the Steam version of Infinite Warfare to start. It does not play yet: as of
the last test it quit about a second after its first frame, before 0094.** Each of these makes
FineWine behave as Windows does; none of them works around the game's copy protection.

- **0091, the program's own address range.** `iw7_ship.exe` has no relocations and must load at
  0x140000000. macOS's allocator sometimes put a small block in that range before Wine started
  ("failed to create main module", c0000018). The loader now restarts itself (at most 16 times)
  when that range is taken; about 40% of starts restart once, about 7 ms each.
- **0092, the processor's features.** On macOS Wine reported no ARM ID registers, so FEX offered
  x64 programs no SSE4.2, AES, PCLMULQDQ or SHA and used no atomics instructions. They are now
  read from macOS (`hw.optional.arm.*`). FEAT_AFP and FEAT_RPRES are left out on purpose: AFP made
  calls between x64 and ARM64EC code 4-5 times slower, and RPRES without AFP turned RCPPS and
  RSQRTPS into 8-bit estimates. Test: `tests/runtime/x86-features.c`.
- **FEX 0016, the emulator's name.** With "Hide the hypervisor flag" on, CPUID leaf 0x40000000
  still answered "FEXIFEXIEMU". The setting now hides those leaves too.
  Test: `tests/runtime/cpu-identity.c`.
- **0093, a diagnostic.** With `WINEDEBUG=+seh`, illegal and privileged instruction exceptions
  log their 16 code bytes (the game's code is decrypted only while it runs).
- **0094, debug registers.** A program run by FEX that wrote its debug registers with
  SetThreadContext read zeros back; on Windows it reads back what it wrote, and the game's copy
  protection writes and checks them. Exception contexts also lacked the segment and debug-register
  flags Windows gives (0x10000b instead of 0x10001f). Both now match Windows. The registers are
  kept, not programmed into the processor, so they never fire: the same as CodeWeavers' Wine under
  Rosetta, where Siliconium plays this game. That differs from Siliconium's own debug-register
  patches (under "Left out"), which make breakpoints fire to get past checks.
  Test: `tests/runtime/debug-registers.c`.

What the traces showed before 0094: the game is not crashing. It shuts down in order (exit code
0) with no window message, error or Direct3D failure, and leaves its "did not quit properly"
marker behind, so the next start asks about safe mode. Everything else the copy protection is
known to read (the debug port, object and flags, NtClose on a bad handle, the PEB and heap flags,
the kernel debugger information, how long a handled exception takes) already matched Windows.

## Still to do

- **Try it with games:** every fix on this page is tested only with FineWine's test programs.
- **Infinite Warfare:** try it after 0094. If it still quits a second after its first frame, the
  Steam overlay library the Steam bridge loads into every game, even with the overlay off, is the
  next thing to rule out (Siliconium starts the game without it).
- **32-bit decoder transforms:** in 32-bit programs the VP9 decoder transform and the WMV
  decoder DMO give no frames ("wg_sample ... still in use").
- **DualSense:** try each setting with a pad on a cable and on Bluetooth.
- **Call of Duty's start-up questions:** Black Ops 4 (Battle.net) is not wired up; titles in
  languages other than the eight in the list are not answered.
- **Starting Wine ahead of time:** try it by hand in the app (selection, a launch, Apply, quitting,
  a move or duplicate right after a game, a program with `WINEMSYNC=0`, an external drive,
  removing a runtime), and time a real game; then decide whether it should be on by default.
- The effect compiler still writes no preshaders (numeric states set from parameters).

## Left out

- **tvm-devirt**, a tool for unpacking ACE's anti-cheat driver: FineWine does not work around
  anti-cheat.
- Siliconium's patches that exist to get past anti-tamper checks (Black Ops 4's debug-register
  exception, debug-register emulation for Plutonium's client), and the third-party online
  clients and server emulators it downloads.
- Everything that needs Rosetta 2 or Apple's D3DMetal: x87sidecar, exec-on-demand, the D3DMetal
  proxies and shader workarounds, and d3dmetal-bridge.
