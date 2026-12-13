#!/usr/bin/env bash
# build-finewine.sh — build everything FineWine is made of, and nothing of the patcher:
#
#   1. MoltenVK, FineWine flavour (ray tracing, MetalFX)     scripts/build-moltenvk.sh
#   2. the Windows compiler for x64 parts (llvm-mingw)       scripts/build-fex.sh toolchain
#   3. the Wine runtime, from a fresh source tree            scripts/build-finewine-runtime.sh all
#      (with the bridge to the Mac's Steam client           scripts/build-steam-bridge.sh)
#   4. FEX (x64 and 32-bit programs: two builds)            scripts/build-fex.sh all
#   5. DXMT (Direct3D 10 and 11 on Metal; its Windows DLLs   scripts/build-dxmt.sh all
#      twice, for 64-bit and for 32-bit programs)
#      and DXVK's Direct3D 9 (the setting "Direct3D 9 and    scripts/build-dxvk.sh all
#      older on Vulkan"), also for both
#      and mtld3d (Direct3D 9 on Metal)                    scripts/build-mtld3d.sh all
#      and GLDirect (OpenGL 1.x on Direct3D 9, for         scripts/build-gldirect.sh all
#      32-bit OpenGL games; offered per program in the app)
#      and KosmicKrisp (the second Vulkan driver, for      scripts/build-kosmickrisp.sh all
#      macOS 26 and later) with vkd3d-proton (the second   scripts/build-vkd3d-proton.sh all
#      Direct3D 12, which needs it); see KOSMICKRISP below
#   6. the runtime checks                                    scripts/test-finewine-runtime.sh
#   7. the runtime's release archive                         scripts/build-finewine-runtime.sh archive
#   8. FineWine.app, with the runtime inside it              finewine-app/scripts/build-app.sh
#
# The order matters: the runtime's packaging picks MoltenVK up and needs the compiler from
# step 2 for the Steam stand-in; FEX, DXMT, DXVK, GLDirect, KosmicKrisp and vkd3d-proton install
# themselves into the packaged runtime.
# A failure stops the script. The runtime in build/finewine-runtime is only replaced once the
# new one has been built.
#
# Usage:  scripts/build-finewine.sh [all|runtime|app]
#   all      (default) steps 1-8
#   runtime  steps 1-7
#   app      step 8 only
# Env:
#   SKIP_TESTS=1    skip step 6 (and the app's unit tests)
#   SKIP_ARCHIVE=1  skip step 7
#   KOSMICKRISP     whether KosmicKrisp and vkd3d-proton are built and put in the runtime:
#                   unset  when this Mac can build KosmicKrisp (macOS 26 or later with Homebrew's
#                          LLVM at the locked major version; scripts/build-kosmickrisp.sh host
#                          says); otherwise a note, and a runtime without the two. A build
#                          that starts and fails stops the script.
#                   1      always; a Mac that cannot build them is an error
#                   try    as unset, but a failed build is a note too (for experiments)
#                   0      never
#                   The driver's load test needs no Metal 4 GPU: KK_LOADTEST (see
#                   scripts/build-kosmickrisp.sh) runs a light test on one without, so CI's
#                   release, beta and nightly builds use KOSMICKRISP=1.
#   FINEWINE_VERSION, CODESIGN_ID, NOTARIZE, ICON_VARIANT
#                                                 for FineWine.app, as in its build-app.sh
#   JOBS, WINE_TAG, RUNTIME_VERSION               for the runtime, as in its script
#   DEVELOPER_DIR   the Xcode to use; found in /Applications when xcode-select points at the
#                   command line tools
#
# From scratch this takes well over an hour (DXMT builds LLVM once, the runtime about 40 minutes).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
TARGET="${1:-all}"
case "$TARGET" in
  all|runtime|app) ;;
  *) sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac

log(){ printf '\n\033[1m==> %s\033[0m\n' "$*"; }
started=$(date +%s)

# MoltenVK and the app need the full Xcode (xcodebuild), not just the command line tools. If
# the selected developer directory is the command line tools, use the newest released Xcode in
# /Applications for this run only; DEVELOPER_DIR, when set, is left alone.
if [ -z "${DEVELOPER_DIR:-}" ] && ! xcodebuild -version >/dev/null 2>&1; then
  # A released Xcode before a beta one.
  xcode="$(ls -d /Applications/Xcode*.app/Contents/Developer 2>/dev/null | grep -vi beta | sort -V | tail -n 1 || true)"
  [ -n "$xcode" ] || xcode="$(ls -d /Applications/Xcode*.app/Contents/Developer 2>/dev/null | sort -V | tail -n 1 || true)"
  [ -n "$xcode" ] || { echo "ERROR: Xcode is needed (xcodebuild); only the command line tools are installed." >&2; exit 1; }
  export DEVELOPER_DIR="$xcode"
  echo "using Xcode at $DEVELOPER_DIR (xcode-select points at the command line tools)"
fi

if [ "$TARGET" != "app" ]; then
  log "1/8 MoltenVK (FineWine flavour)"
  MVK_FLAVOR=finewine "$REPO/scripts/build-moltenvk.sh" all
  log "2/8 Windows compiler"
  "$REPO/scripts/build-fex.sh" toolchain
  log "3/8 Wine runtime"
  "$REPO/scripts/build-finewine-deps.sh"
  # Without KosmicKrisp and vkd3d-proton: `package` would copy in whatever an earlier run left
  # in build/kosmickrisp-script-out and build/vkd3d-proton-out, and step 5 builds both afresh.
  # Left out here, a runtime that step 5 skips them for has neither, as step 5 then says.
  KOSMICKRISP=0 "$REPO/scripts/build-finewine-runtime.sh" all
  log "4/8 FEX"
  "$REPO/scripts/build-fex.sh" all
  log "5/8 DXMT"
  "$REPO/scripts/build-dxmt.sh" all
  "$REPO/scripts/build-dxvk.sh" all
  # mtld3d, Direct3D 9 on Metal: the project's release for the Windows side, its Mac side built
  # here with patches/mtld3d so that 32-bit programs work in the runtime's memory window.
  "$REPO/scripts/build-mtld3d.sh" all
  # GLDirect, OpenGL 1.x on Direct3D 9 for 32-bit OpenGL games. It draws since runtime patch
  # 0090 taught Wine's effect compiler GLDirect's effects (docs/project-information/36-*.md).
  "$REPO/scripts/build-gldirect.sh" all
  # KosmicKrisp, the second Vulkan driver (macOS 26 and later), and vkd3d-proton, the second
  # Direct3D 12, which needs it. MoltenVK and Wine's own Direct3D 12 stay the defaults; a
  # runtime without these two is complete, and the app then does not offer them.
  RT_OUT="$REPO/build/finewine-runtime"
  kk_mode="${KOSMICKRISP:-auto}"; kk_built=0
  kk_build(){ RUNTIME_DIR="$RT_OUT" "$REPO/scripts/build-kosmickrisp.sh" all && RUNTIME_DIR="$RT_OUT" "$REPO/scripts/build-vkd3d-proton.sh" all; }
  # After a failed build with KOSMICKRISP=try, KosmicKrisp may already be in the runtime without
  # vkd3d-proton (or half of either): take both out, so the runtime matches the note.
  kk_remove(){
    rm -rf "$RT_OUT/lib/kosmickrisp" "$RT_OUT/lib/vkd3d-proton"
    [ -f "$RT_OUT/runtime.json" ] || return 0
    python3 - "$RT_OUT/runtime.json" <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path))
for key in ("vulkan-kosmickrisp", "vkd3d-proton-d3d12"):
    manifest.get("graphics", {}).pop(key, None)
json.dump(manifest, open(path, "w"), indent=2)
open(path, "a").write("\n")
PY
  }
  case "$kk_mode" in
    0) echo "note: KOSMICKRISP=0; KosmicKrisp and vkd3d-proton are not built" ;;
    1) kk_build; kk_built=1 ;;
    auto|try)
      if kk_why="$("$REPO/scripts/build-kosmickrisp.sh" host 2>&1)"; then
        if [ "$kk_mode" = auto ]; then kk_build; kk_built=1
        elif kk_build; then kk_built=1
        else kk_remove
             echo "note: KosmicKrisp or vkd3d-proton did not build (KOSMICKRISP=try); the runtime has MoltenVK and Wine's own Direct3D 12 only"; fi
      else
        echo "note: KosmicKrisp and vkd3d-proton are not built: ${kk_why#ERROR: }"
        echo "      The runtime has MoltenVK and Wine's own Direct3D 12 only (KOSMICKRISP=1 makes this an error)."
      fi ;;
    *) echo "ERROR: KOSMICKRISP must be 0, 1 or try, not '$kk_mode'" >&2; exit 1 ;;
  esac
  if [ "$kk_built" = 1 ]; then
    for part in lib/kosmickrisp/libvulkan_kosmickrisp.dylib lib/vkd3d-proton/aarch64-windows/d3d12.dll \
                lib/vkd3d-proton/aarch64-windows/d3d12core.dll; do
      [ -e "$RT_OUT/$part" ] || { echo "ERROR: the runtime is missing $part" >&2; exit 1; }
    done
    grep -q '"vulkan-kosmickrisp"' "$RT_OUT/runtime.json" && grep -q '"vkd3d-proton-d3d12"' "$RT_OUT/runtime.json" \
      || { echo "ERROR: runtime.json does not list KosmicKrisp and vkd3d-proton" >&2; exit 1; }
  fi
  # The runtime runs ARM64, x64 and 32-bit programs. Each script above skips the 32-bit part
  # with a note when a piece it needs is missing; here, where everything was just built, a
  # missing part is an error.
  for part in lib/wine/aarch64-windows/xtajit64.dll lib/wine/aarch64-windows/xtajit.dll \
              lib/wine/i386-windows/ntdll.dll lib/wine/i386-windows/winemetal.dll \
              lib/dxmt/aarch64-windows/d3d11.dll lib/dxmt/i386-windows/d3d11.dll \
              lib/dxvk/aarch64-windows/d3d9.dll lib/dxvk/i386-windows/d3d9.dll \
              lib/mtld3d/aarch64-windows/d3d9.dll lib/mtld3d/i386-windows/d3d9.dll lib/wine/aarch64-unix/mtld3d.so \
              lib/wine/aarch64-windows/mtld3d.dll lib/wine/i386-windows/mtld3d.dll \
              lib/wine/aarch64-unix/winemetal.so lib/gldirect/i386-windows/opengl32.dll \
              lib/steam-bridge/wine/lsteamclient.dll lib/steam-bridge/wine/i386-windows/lsteamclient.dll \
              lib/steam-bridge/wine/aarch64-unix/lsteamclient.so; do
    [ -e "$REPO/build/finewine-runtime/$part" ] || { echo "ERROR: the runtime is missing $part" >&2; exit 1; }
  done
  # Everything that ships, now that FEX and DXMT are in: the runtime runs on macOS 26 and later,
  # like FineWine.app; nothing may be linked to the KosmicKrisp driver.
  "$REPO/scripts/lib/check-runtime-compat.sh" "$REPO/build/finewine-runtime" 26.0
  if [ "${SKIP_TESTS:-0}" != "1" ]; then
    log "6/8 Runtime checks"
    "$REPO/scripts/test-finewine-runtime.sh"
  fi
  if [ "${SKIP_ARCHIVE:-0}" != "1" ]; then
    log "7/8 Runtime archive"
    "$REPO/scripts/build-finewine-runtime.sh" archive
  fi
fi

if [ "$TARGET" != "runtime" ]; then
  log "8/8 FineWine.app"
  # FineWine's version is its own: only an explicit FINEWINE_VERSION reaches its build.
  ( unset VERSION; [ -n "${FINEWINE_VERSION:-}" ] && export VERSION="$FINEWINE_VERSION"
    BUNDLE_RUNTIME="${BUNDLE_RUNTIME:-required}" "$REPO/finewine-app/scripts/build-app.sh" )
fi

log "Built in $(( ($(date +%s) - started) / 60 )) min"
[ "$TARGET" = "app" ]     || echo "  $REPO/build/finewine-runtime   (add it in FineWine: Settings > Add Runtime…)"
[ "$TARGET" = "runtime" ] || echo "  $REPO/finewine-app/build/FineWine.app"
