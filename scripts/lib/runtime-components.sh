#!/usr/bin/env bash
# runtime-components.sh — record in a runtime's runtime.json which upstream versions it holds.
#
#   scripts/lib/runtime-components.sh <runtime folder>
#
# Writes "components" into <runtime>/runtime.json: one entry for each upstream piece that is in
# the runtime, with the version and commit finewine-sources.lock pins it to. FineWine's Settings >
# About shows them (docs/finewine-runtime-format.md). A piece is listed only when its files are
# in the runtime, so a runtime built without KosmicKrisp has no "kosmickrisp" entry. Run it after
# everything is installed; it replaces "components" each time and leaves the rest of the file
# alone. Older runtimes have no "components"; the app then shows only what they do record.
#
# build-finewine-runtime.sh runs it at the end of `package` and again before `archive` (by then
# FEX, DXMT, DXVK, mtld3d, GLDirect, KosmicKrisp and vkd3d-proton have been added).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
. "$REPO/scripts/lib/sources-lock.sh"; lock_load
RT="${1:?usage: runtime-components.sh <runtime folder>}"
[ -f "$RT/runtime.json" ] || { echo "ERROR: no $RT/runtime.json" >&2; exit 1; }

# MoltenVK: build-finewine-runtime.sh falls back to another build when this repository's is
# missing; only this repository's is the version the lock names.
mvk_ours=0
[ -f "${BUILD_DIR:-$REPO/build}/moltenvk-out-finewine/libMoltenVK.dylib" ] && \
  cmp -s "${BUILD_DIR:-$REPO/build}/moltenvk-out-finewine/libMoltenVK.dylib" "$RT/lib/libMoltenVK.dylib" && mvk_ours=1
# codesign changes the file, so a signed copy is compared by its code directory instead
if [ "$mvk_ours" = 0 ] && [ -f "${BUILD_DIR:-$REPO/build}/moltenvk-out-finewine/libMoltenVK.dylib" ] && [ -f "$RT/lib/libMoltenVK.dylib" ]; then
  a="$(otool -l "${BUILD_DIR:-$REPO/build}/moltenvk-out-finewine/libMoltenVK.dylib" 2>/dev/null | awk '/LC_UUID/{getline; getline; print $2}')"
  b="$(otool -l "$RT/lib/libMoltenVK.dylib" 2>/dev/null | awk '/LC_UUID/{getline; getline; print $2}')"
  [ -n "$a" ] && [ "$a" = "$b" ] && mvk_ours=1
fi

MVK_OURS="$mvk_ours" python3 -I - "$RT" <<'PY'
import glob, json, os, sys

rt = sys.argv[1]
env = os.environ
def has(*paths):
    return any(glob.glob(os.path.join(rt, p)) for p in paths)

components = {}
def add(key, name, present, version=None, commit=None):
    if not present:
        return
    entry = {"name": name}
    if version: entry["version"] = version
    if commit: entry["commit"] = commit
    components[key] = entry

add("wine", "Wine", True, env.get("WINE_TAG"), env.get("WINE_COMMIT"))
add("fex", "FEX", has("lib/wine/aarch64-windows/xtajit64.dll", "lib/wine/aarch64-windows/libarm64ecfex.dll"),
    None, env.get("FEX_COMMIT"))
add("dxmt", "DXMT", has("lib/dxmt"), None, env.get("DXMT_COMMIT"))
if env.get("MVK_OURS") == "1":
    add("moltenvk", "MoltenVK", has("lib/libMoltenVK.dylib"), env.get("MVK_TAG"), env.get("MVK_COMMIT"))
else:
    add("moltenvk", "MoltenVK", has("lib/libMoltenVK.dylib"), "not this repository's build")
add("kosmickrisp", "KosmicKrisp (Mesa)", has("lib/kosmickrisp/libvulkan_kosmickrisp.dylib"),
    env.get("MESA_VERSION"), env.get("MESA_COMMIT"))
add("vkd3d-proton", "vkd3d-proton", has("lib/vkd3d-proton/aarch64-windows/d3d12core.dll"),
    None, env.get("VKD3D_PROTON_COMMIT"))
add("dxvk", "DXVK", has("lib/dxvk"), "1.10.3 (CrossOver " + env.get("CROSSOVER_SOURCES_VERSION", "?") + " sources)")
add("mtld3d", "mtld3d", has("lib/mtld3d"), env.get("MTLD3D_VERSION"), env.get("MTLD3D_COMMIT"))
add("gldirect", "GLDirect", has("lib/gldirect"), "5", env.get("GLDIRECT_COMMIT"))
add("wine-mono", "Wine Mono", has("share/wine/mono/wine-mono-*"), env.get("WINE_MONO_VERSION"))
add("steam-bridge", "Steam bridge (Proton lsteamclient)", has("lib/steam-bridge"),
    None, env.get("STEAM_BRIDGE_PROTON_COMMIT"))
add("ffmpeg", "FFmpeg", has("lib/libavcodec.*.dylib"), env.get("FFMPEG_VERSION"))
add("gstreamer", "GStreamer", has("lib/libgstreamer-1.0.*.dylib"),
    "CrossOver " + env.get("CROSSOVER_SOURCES_VERSION", "?") + " sources")
add("sdl2", "SDL2", has("lib/libSDL2-2.0.*.dylib"), env.get("SDL2_VERSION"))
add("gnutls", "GnuTLS, FreeType, GLib", has("lib/libgnutls.*.dylib"),
    "CrossOver " + env.get("CROSSOVER_SOURCES_VERSION", "?") + " sources")
add("llvm-mingw", "llvm-mingw (Windows compiler)", True, env.get("MINGW_VERSION"))

path = os.path.join(rt, "runtime.json")
with open(path) as handle:
    manifest = json.load(handle)
manifest["components"] = components
with open(path, "w") as handle:
    json.dump(manifest, handle, indent=2)
    handle.write("\n")
print("runtime.json: components " + ", ".join(components))
PY
