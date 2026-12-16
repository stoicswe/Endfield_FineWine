# 16 — The black margin around the Gryphline launcher

Why the launcher's rounded window sat in a black box on macOS, and the `winemac`/`dwmapi` patches (x64) and `fwalpha.dylib` shim (ARM) that fix it.

> [!NOTE]
> **Status (2026-12-10): fixed on x64 and ARM; still tested on one machine only.** The patches are [`patches/x64/stage1-macos/0009`–`0010`](../../patches/x64/stage1-macos/) and [`patches/ARM/winemac-shim/fwalpha.m`](../../patches/ARM/winemac-shim/fwalpha.m); the items under "Not yet tested" are still open.

> **Status: fixed by `patches/x64/stage1-macos/0009` and `0010`, tested on one machine (Nov 2026).** The launcher's
> rounded window used to sit inside a square black box. It now has real transparent corners and
> its soft shadow, and the game still starts from it and stays opaque. On CrossOver ARM the same fix
> is applied at runtime by `patches/ARM/winemac-shim` (2026-11-11), see [CrossOver ARM](#crossover-arm).

## Cause

`Games.exe` is a Qt window whose rounded shape and shadow are drawn inside a transparent margin.
Qt calls `DwmEnableBlurBehindWindow` and leaves the compositing to DWM, which Wine stubs. On macOS
three separate things then force the window opaque:

| Layer | Code | Stock behaviour |
|---|---|---|
| Window | `macdrv_SetLayeredWindowAttributes` | `UpdateLayeredWindow` enables per-pixel alpha, then Qt's first `SetLayeredWindowAttributes` call disables it for good |
| Metal view | `WineMetalView` | Always opaque, with a black layer background |
| Window surface | `updateLayer` | Opaque image drawn behind the Metal view |

The launcher's main window presents through D3DMetal. A separate small WGL window only appears for
a moment at startup.

## Why dwproton's patch doesn't port

dwproton's fix ([`50182fc3f58c`](https://dawn.wine/dawn-winery/wine-dwproton/commit/50182fc3f58c))
gives the window an ARGB X11 visual in `winex11`. macOS uses `winemac`, so only the idea and the
path check carry over.

## The patch

All of it applies per window, to windows that called `DwmEnableBlurBehindWindow`. In the traces
only `Games.exe` does, and the game never does. `dwmapi` (`0010`) sets the window property
`__wine_dwm_blur_behind` and makes a no-op `SetWindowPos` call, so `winemac` picks the change up in
`WindowPosChanged` whether the request comes before or after the Cocoa window exists. The call
still returns `E_NOTIMPL`, as before.

An earlier version chose the process by its image path, under `\GRYPHLINK\` but not
`\GRYPHLINK\games\`. A game installed to a custom path such as `...\GRYPHLINK\Arknights Endfield\`
matched, and its non-opaque Metal surfaces rendered white or black
([#87](https://github.com/stoicswe/Endfield_FineWine/issues/87)). Using the app's own request
avoids paths and executable names entirely.

- Layered windows keep per-pixel alpha across `SetLayeredWindowAttributes`.
- `WineMetalView` and its layer are non-opaque with a clear background.
- `WineMetalLayer` refuses `setOpaque:YES`, in case D3DMetal sets it.
- The window surface isn't drawn once a Metal view exists anywhere below the content view. The
  check must walk descendants: D3DMetal attaches the Metal view to the child client view, not the
  window's content view.

## Measurements

Captured with `screencapture -o -l <window id>`, so overlapping windows don't affect the numbers.

| Build | Corner RGBA | Fully transparent | Partly transparent |
|---|---|---|---|
| Stock `winemac.so` | `(0,0,0,255)` | 0% | 0% |
| Patched, checking only the content view (bug) | `(255,255,255,255)` | 0% | 0% |
| Patched | `(0,0,0,0)` | 6.9% | 5.6% |

The middle row showed that D3DMetal passes alpha through: one shadow pixel read 64 over black and
228 over white.

Started from the patched launcher, the game ran and its window measured 100% opaque.

## CrossOver ARM

The same margin shows up on CrossOver ARM (preview 20261111), but the launcher draws differently
there. CrossOver's `d3d11.dll` for `aarch64-windows` is wined3d, which presents through Vulkan, so
the window holds a Metal layer created by MoltenVK's swapchain, not D3DMetal's. MoltenVK sets that
layer opaque for `VK_COMPOSITE_ALPHA_OPAQUE_BIT` on every swapchain.

CrossOver ARM's `winemac.so` can't be rebuilt, so
[`patches/ARM/winemac-shim/fwalpha.m`](../../patches/ARM/winemac-shim/fwalpha.m) applies the change
at runtime instead, and the patcher adds an `LC_LOAD_DYLIB` for it to `winemac.so`. The command fits
in the 88 bytes of header padding, and the loader has `disable-library-validation`, so the ad-hoc
signed library loads. `DYLD_INSERT_LIBRARIES` doesn't work: the loader runs under the hardened
runtime without `allow-dyld-environment-variables`.

The library is active only when `argv[0]` (which Wine sets to the Windows path) names `Games.exe`.
There is no per-window signal on ARM, since the patched `dwmapi.dll` is x64-only, so every
`Games.exe` window that hosts a Metal view is treated as compositing. For those it:

- returns `NO` from `WineMetalView isOpaque`;
- gives the Metal layer a subclass whose `setOpaque:` always passes `NO`, with a clear background,
  because MoltenVK would otherwise set it opaque again;
- marks the window when the Metal view moves into it (the Vulkan path doesn't go through
  `newMetalViewWithDevice:`), then keeps it non-opaque with per-pixel alpha and a clear background;
- skips drawing the window surface behind the Metal view in `WineContentView updateLayer`.

Measured the same way as x64:

| Build | Corner RGBA | Fully transparent | Partly transparent |
|---|---|---|---|
| Stock CrossOver ARM | `(0,0,0,255)` | 0% | 0% |
| Layer and view only | `(40,40,40,255)` | 0% | 0% |
| Library as shipped | `(0,0,0,0)` | 6.9% | 5.6% |

The middle row is the main window's own background (`windowBackgroundColor`, opaque) showing
through. Of the three `Games.exe` windows with a Metal view, the main one was the only opaque one.

Replacing a signed Mach-O in place (`cp` over it) left the kernel's cached signature stale, and the
process was killed with `Code Signature Invalid` when `winemac.so` loaded. The patcher writes the
edited file as a new file.

### With the patched MoltenVK: the OpenGL path

Since the ARM payload also replaces CrossOver ARM's stock MoltenVK 1.2.10 with this repo's patched
1.4.2, the launcher draws differently again. Qt no longer goes through ANGLE (Direct3D 11 → wined3d →
Vulkan); it falls back to desktop OpenGL (`CGLFlushDrawable`), and the margin came back black (7.1%).
wined3d itself still picks Vulkan. Forcing the launcher's Direct3D onto Vulkan
(`AppDefaults\Games.exe\Direct3D`, `renderer=vulkan`) rendered garbage, so the library handles OpenGL
as well:

- **When Wine attaches an OpenGL context to a content view** (`addGLContext:`), the context's surface
  opacity is set to 0 (`NSOpenGLContextParameterSurfaceOpacity`), which is what the Mac driver's
  `OpenGLSurfaceMode=transparent` does at context creation, and the window is marked.
- **The window surface image is dropped.** A layer dump showed Wine setting that image straight on the
  content view's layer, under the `_NSOpenGLViewBackingLayer`, not through `updateLayer`. With the
  OpenGL surface transparent, the margin turned **white** (that image). The library hooks
  `setContents:` on view-backing layers in `Games.exe` and drops the image for content views in a
  marked window that draw with OpenGL or Metal.
- **Every `CAMetalLayer` in `Games.exe` stays non-opaque**, in case MoltenVK installs its own layer.

| Build | Corner RGBA | Fully transparent | Partly transparent |
|---|---|---|---|
| Patched MoltenVK, Metal-only library | `(0,0,0,255)` | 0% | 0% |
| OpenGL surface transparent, image kept | `(255,255,255,255)` | 0% | 0% |
| Library as shipped | `(0,0,0,0)` | 6.9% | 5.6% |

The last row was measured with no registry setting in the bottle, so the patched app alone fixes it.

## Testing notes

- **Test copies must live in `/Applications`.** A byte-identical copy of the patched app run from
  `build/` or the scratchpad aborted (`EXCEPTION_WINE_ASSERTION`) as `nvngx.dll` loaded in
  `Games.exe`, even with stock `winemac.so`. The cause is unknown.
- **Running a copy rewrites the bottle's registry.** Font paths in `user.reg` and `system.reg` follow
  the app path, so back them up first.
- **`CX_LOG` replaces `WINEDEBUG`.** Use `CX_DEBUGMSG` to choose debug channels.
- **A build of `winemac.so` lacks the stock `lib64` rpath.** The scripts add it.

## Not yet tested

Dragging, resizing, minimising, the launcher's settings dialogs, and machines other than the one
this was developed on.

## FineWine runtime: OpenGL launchers (runtime patch 0149)

The FineWine runtime carries the fix as runtime patch 0026, but that only covered the Direct3D
path (DXMT's Metal layers). The Silver Palace launcher (2026-12-16) is a Qt 6 Widgets app with a
`QOpenGLWidget`, so Qt composites the whole window with OpenGL. It asks for blur behind and is
marked, but its CGL surface stayed opaque and the window surface was still drawn behind it,
so the margin came out black. Runtime patch 0149 does for OpenGL what 0026 does for Metal: the
OpenGL contexts on a marked window's views get surface opacity 0, and the window surface is not
drawn once an OpenGL view exists below the content view. These are the two things the CrossOver
ARM shim had to fix for the Gryphline launcher on OpenGL. Not yet checked against the launcher
by hand.
