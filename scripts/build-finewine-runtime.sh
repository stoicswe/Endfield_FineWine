#!/usr/bin/env bash
# build-finewine-runtime.sh — build FineWine's own Wine runtime for Apple Silicon.
#
# The result is build/finewine-runtime/: a folder with bin/, lib/, share/ and a runtime.json,
# which FineWine installs from Settings > Add Runtime…. Nothing here comes from CrossOver's
# binaries; it is upstream Wine plus this repository's patches.
#
#   source   upstream Wine (WINE_TAG in finewine-sources.lock), shallow-cloned from WineHQ
#   patches  patches/ARM (the ARM series, minus the ones listed in SKIP_ARM_PATCHES)
#            then patches/runtime/*.patch (runtime-only work, such as MSync)
#   build    native arm64 Mac side; Windows side as ARM64X (--enable-archs=arm64ec,aarch64),
#            the same shape CrossOver ARM uses, so x64 programs can load the DLLs once an
#            x64 emulator is present
#            and as 32-bit x86 (i386) for 32-bit programs, which run in a window above 4 GB
#            (patches/runtime/0043) through FEX's 32-bit front end
#
# Usage:
#   scripts/build-finewine-runtime.sh deps       # Homebrew build dependencies
#   scripts/build-finewine-runtime.sh fetch      # clone the Wine source
#   scripts/build-finewine-runtime.sh apply      # apply the patch series
#   scripts/build-finewine-runtime.sh configure
#   scripts/build-finewine-runtime.sh build
#   scripts/build-finewine-runtime.sh package    # install into build/finewine-runtime + runtime.json
#   scripts/build-finewine-runtime.sh archive    # make the release archive (stripped runtime only)
#   scripts/build-finewine-runtime.sh all        # everything above, in order
#
# The runtime this makes runs ARM64 Windows programs. Two more scripts complete it, and their
# output is added by `package` whenever it exists:
#   scripts/build-fex.sh all    x64 programs, through the FEX emulator
#   scripts/build-dxmt.sh all   Direct3D 10 and 11, through DXMT on Metal
#   scripts/build-kosmickrisp.sh all    the second Vulkan driver, KosmicKrisp (macOS 26 and later)
#   scripts/build-vkd3d-proton.sh all   the second Direct3D 12, vkd3d-proton (needs KosmicKrisp)
# The last two are optional: a runtime without them has MoltenVK and Wine's own Direct3D 12 only,
# and the app does not offer the other two for it. KOSMICKRISP=0 leaves both out of `package`.
# The bridge to the Mac's Steam client (scripts/build-steam-bridge.sh) is built with the runtime:
# `apply` places its sources in the Wine tree, `build` builds it, `package` installs it.
# STEAM_BRIDGE=0 leaves it out.
# scripts/test-finewine-runtime.sh checks the result.
#
# The runtime is always built the same way: compiled with debug information, then stripped, with
# the unstripped files kept in build/finewine-runtime-symbols for local debugging. Released
# artifacts contain only the stripped runtime; `archive` refuses to run otherwise.
#
# Env: BUILD_DIR (default ./build), JOBS (default: all cores), WINE_TAG, RUNTIME_VERSION
#      (default 1; part of the runtime's id and, unless 1, of its name: CI sets the release
#      version, so runtimes of different releases can be installed side by side), WINE_SRC_DIR (use an existing Wine checkout
#      instead of cloning; it is copied, never modified), KOSMICKRISP=0 (package without
#      KosmicKrisp and vkd3d-proton even when they are built).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO/scripts/lib/sources-lock.sh"; lock_load   # WINE_TAG, WINE_COMMIT, BREW_*_MAJOR
# The oldest macOS the runtime runs on; newer functions only behind a check
# (scripts/lib/macos-gated-apis.txt, enforced by scripts/lib/check-runtime-compat.sh in
# `package`). One part has a newer minimum of its own, macOS 26: the KosmicKrisp driver in
# lib/kosmickrisp, which that check treats separately.
MACOS_MIN="26.0"
export MACOSX_DEPLOYMENT_TARGET="$MACOS_MIN"
BUILD_DIR="${BUILD_DIR:-$REPO/build}"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
# WINE_TAG and WINE_COMMIT come from finewine-sources.lock
RUNTIME_VERSION="${RUNTIME_VERSION:-1}"
SRC="$BUILD_DIR/finewine-runtime-src"
OBJ="$BUILD_DIR/finewine-runtime-build"
STAGE="$BUILD_DIR/finewine-runtime-stage"
OUT="$BUILD_DIR/finewine-runtime"
# FreeType and GnuTLS built for macOS $MACOS_MIN by scripts/build-finewine-deps.sh; Wine is
# configured against them and the runtime carries them. (Homebrew's are built for the Mac they
# are installed on and would not load on an older one.)
DEPS="$BUILD_DIR/finewine-deps"
BREW="$(command -v brew || echo /opt/homebrew/bin/brew)"

# ARM-series patches that the runtime leaves out. The first two can't go into an ARM64X build:
# in ARM64EC code __x86_64__ is defined but x86 assembly does not assemble, and both add an x86
# `int3` stub to kernel32. The third is in Wine since 12.0-rc1 (48d67d33: NtDelayExecution's
# relative waits are a monotonic nanosleep); the series keeps it for the CrossOver ARM path
# (scripts/build-wine-arm.sh), which is still on Wine 11.21.
SKIP_ARM_PATCHES="
0009-HACK-kernel32-Spoof-GetProcAddress-of-KiUserApcDispa.patch
0010-HACK-kernel32-Lock-GetProcAddress-hack-to-when-neede.patch
0011-ntdll-Implement-NtDelayExecution-relative-wait-using.patch
"

log(){ printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die(){ echo "ERROR: $*" >&2; exit 1; }

# Homebrew bison (the system one is too old for Wine) and LLVM + lld for the Windows side.
toolchain(){
  export PATH="$("$BREW" --prefix bison)/bin:$("$BREW" --prefix llvm)/bin:$("$BREW" --prefix lld)/bin:$PATH"
}

cmd_deps(){
  log "Installing build dependencies with Homebrew"
  "$BREW" install bison pkgconf llvm lld molten-vk
  check_tools
}

# The Homebrew tools that shape what is built, against the major versions in the lock file.
check_tools(){
  lock_check_brew llvm "${BREW_LLVM_MAJOR:-}"
  lock_check_brew lld "${BREW_LLD_MAJOR:-}"
  lock_check_brew bison "${BREW_BISON_MAJOR:-}"
}

cmd_fetch(){
  log "Fetching Wine ($WINE_TAG)"
  mkdir -p "$BUILD_DIR"; rm -rf "$SRC"
  if [ -n "${WINE_SRC_DIR:-}" ]; then
    [ -d "$WINE_SRC_DIR" ] || die "WINE_SRC_DIR not found: $WINE_SRC_DIR"
    cp -R "$WINE_SRC_DIR" "$SRC"
    git -C "$SRC" checkout -q -- . 2>/dev/null || true
    git -C "$SRC" clean -qfdx 2>/dev/null || true
  else
    git init -q "$SRC"
    git -C "$SRC" fetch -q --depth 1 https://gitlab.winehq.org/wine/wine.git "refs/tags/$WINE_TAG"
    git -C "$SRC" checkout -q FETCH_HEAD
  fi
  [ -n "${WINE_SRC_DIR:-}" ] || lock_check "Wine $WINE_TAG" "$(git -C "$SRC" rev-parse HEAD)" "${WINE_COMMIT:-}"
  echo "source: $SRC ($(cat "$SRC/VERSION"), $(git -C "$SRC" rev-parse --short HEAD 2>/dev/null || echo 'not a git tree'))"
}

patch_series(){
  local P="$REPO/patches/ARM" f
  for f in $(ls "$P"/stage2-dwproton/misc/*.patch | sort) \
           $(ls "$P"/stage2-dwproton/ace-core/*.patch | sort) \
           $(ls "$P"/stage1-macos/*.patch | sort); do
    case "$SKIP_ARM_PATCHES" in *"$(basename "$f")"*) continue ;; esac
    echo "$f"
  done
  ls "$REPO"/patches/runtime/*.patch 2>/dev/null | sort || true
}

# Wine's own logo, the wine glass (user32's IDI_WINLOGO, which Wine's dialogs, windows without
# an icon of their own and the Dock show), and winecfg's icon become FineWine's icon: Wine's own
# windows are FineWine's to the user (doc 55). Made from the app's icon exports, dark as the
# app's; with no exports (or no swift), Wine's logo stays.
place_finewine_icon(){
  local exports="$REPO/finewine-app/Resources/FW_Icon/Icon Exports" ico="$BUILD_DIR/finewine-logo.ico"
  if [ ! -s "$ico" ] || [ "$REPO/finewine-app/scripts/make-ico.swift" -nt "$ico" ]; then
    [ -d "$exports" ] && swift "$REPO/finewine-app/scripts/make-ico.swift" "$exports" Dark "$ico.tmp" >/dev/null 2>&1 &&
      mv "$ico.tmp" "$ico" || { rm -f "$ico.tmp"; echo "  ! no FineWine icon made; Wine's logo stays" >&2; return 0; }
  fi
  cp "$ico" "$SRC/dlls/user32/resources/oic_winlogo.ico"
  cp "$ico" "$SRC/programs/winecfg/winecfg.ico"
  echo "Wine's logo is FineWine's icon"
}

cmd_apply(){
  log "Applying patches"
  [ -d "$SRC" ] || die "run 'fetch' first"
  local n=0 f
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    git -C "$SRC" apply "$f" || die "patch failed: $f"
    n=$((n+1))
  done < <(patch_series)
  # The server protocol changed (MSync adds a reply field): regenerate the files derived from it.
  ( cd "$SRC" && perl tools/make_requests )
  echo "applied $n patches"
  place_finewine_icon
  # The bridge to the Mac's Steam is two more modules in the Wine tree (see
  # scripts/build-steam-bridge.sh). They go in before configure, which lists what is built.
  if [ "${STEAM_BRIDGE:-1}" != 0 ]; then
    "$REPO/scripts/build-steam-bridge.sh" fetch
    "$REPO/scripts/build-steam-bridge.sh" place
  fi
}

cmd_configure(){
  log "Configuring"
  check_tools
  [ -d "$SRC" ] || die "run 'fetch' first"
  toolchain
  local hb; hb="$("$BREW" --prefix)"
  mkdir -p "$OBJ"
  # x86_64_CC: the ARM64EC modules contain a few x86_64 objects. Left alone, configure picks
  # Homebrew's mingw gcc for them when it is installed, and its assembler rejects Wine's code.
  # Everything is passed as configure arguments, not environment variables: make re-runs
  # configure by itself when the source's configure script changes, and only arguments are
  # remembered for that.
  # PE_CFLAGS: the Windows side is compiled for the CPUs it will run on. Every Apple silicon
  # Mac implements ARMv8.4-A, and with it the single-instruction atomic operations that locks
  # and reference counts are made of; the default, a 2011 baseline, uses retry loops for them
  # (measured: 1.5 times slower, tests/runtime/bench.c). Not -mcpu=apple-m1: clang 23 fails on
  # Wine's exception-handling code with it ("Failed to evaluate function length in SEH unwind info").
  local PE_CFLAGS="-g -O2 -march=armv8.4-a"
  ( cd "$OBJ" && "$SRC/configure" --build=aarch64-apple-darwin --host=aarch64-apple-darwin \
        x86_64_CC=clang i386_CC=clang \
        aarch64_CFLAGS="$PE_CFLAGS" arm64ec_CFLAGS="$PE_CFLAGS" \
        CC="/usr/bin/clang -arch arm64" CXX="/usr/bin/clang++ -arch arm64" OBJC="/usr/bin/clang -arch arm64" \
        PKG_CONFIG_PATH="$DEPS/lib/pkgconfig:$hb/lib/pkgconfig" CPPFLAGS="-I$DEPS/include -I$hb/include" \
        LDFLAGS="-L$DEPS/lib -L$hb/lib" --with-sdl \
        --enable-archs=arm64ec,aarch64,i386 --prefix=/ --disable-tests \
        --without-x --without-krb5 --with-gstreamer --without-gphoto --without-sane --without-pcap \
        --without-usb --without-cups --without-opencl --without-pcsclite --without-dbus --without-netapi
  ) > "$BUILD_DIR/configure-runtime.log" 2>&1 || die "configure failed, see $BUILD_DIR/configure-runtime.log"
  # configure looks for libvulkan; on macOS Vulkan is MoltenVK, which the runtime bundles.
  sed -i '' 's|/\* #undef SONAME_LIBMOLTENVK \*/|#define SONAME_LIBMOLTENVK "libMoltenVK.dylib"|' "$OBJ/include/config.h"
  grep -q '^x86_64_CC = clang' "$OBJ/Makefile" || die "configure did not take clang as the x86_64 compiler"
  grep -q '^i386_CC = clang' "$OBJ/Makefile" || die "configure did not take clang as the 32-bit compiler: 32-bit programs would not be built"
  grep -q '^aarch64_CFLAGS = .*-march=armv8.4-a' "$OBJ/Makefile" || die "configure did not take the Windows-side compiler flags"
  echo "configured: $OBJ"
}

cmd_build(){
  log "Building Wine ($JOBS jobs)"
  [ -f "$OBJ/Makefile" ] || die "run 'configure' first"
  toolchain
  # If make re-ran configure (see cmd_configure), the hand-set MoltenVK name is gone again.
  fix_config(){ sed -i '' 's|/\* #undef SONAME_LIBMOLTENVK \*/|#define SONAME_LIBMOLTENVK "libMoltenVK.dylib"|' "$OBJ/include/config.h"; }
  make -C "$OBJ" Makefile > /dev/null 2>&1 || true
  fix_config
  grep -q '^x86_64_CC = clang' "$OBJ/Makefile" || die "the Makefile lost clang as the x86_64 compiler; run 'configure' again"
  make -C "$OBJ" -j"$JOBS" > "$BUILD_DIR/build-runtime.log" 2>&1 \
    || { grep -n ' error: \|Error [0-9]' "$BUILD_DIR/build-runtime.log" | tail -5; die "build failed, see $BUILD_DIR/build-runtime.log"; }
  [ -x "$OBJ/loader/wine" ] && [ -x "$OBJ/server/wineserver" ] || die "the build produced no wine or wineserver"
  if [ -d "$SRC/dlls/lsteamclient" ]; then "$REPO/scripts/build-steam-bridge.sh" build; fi
}

# Copies a Homebrew dylib and the Homebrew dylibs it needs into the runtime's lib folder, and
# points their references at each other, so the runtime runs on a Mac without Homebrew.
bundle_dylib(){
  local src="$1" name dep
  # by the library's own file name, whichever link it was asked for through: one library, one copy
  src="$(readlink -f "$src" 2>/dev/null || echo "$src")"
  name="$(basename "$src")"
  [ -f "$OUT/lib/$name" ] && return 0
  cp -L "$src" "$OUT/lib/$name"; chmod u+w "$OUT/lib/$name"
  install_name_tool -id "@rpath/$name" "$OUT/lib/$name" 2>/dev/null
  # a search path into the build folder would find the build's copy on the Mac that built it
  { otool -l "$OUT/lib/$name" | awk '/LC_RPATH/{getline; getline; print $2}' | grep -E "^($DEPS|$("$BREW" --prefix))" || true; } | while IFS= read -r dep; do
    install_name_tool -delete_rpath "$dep" "$OUT/lib/$name" 2>/dev/null
  done
  { otool -L "$src" | awk 'NR>1{print $1}' | grep -E "^($("$BREW" --prefix)|$DEPS|@rpath|@loader_path)" || true; } | while IFS= read -r dep; do
    local real="$dep"
    case "$dep" in
      @rpath/*|@loader_path/*) real="$(dirname "$src")/$(basename "$dep")" ;;
    esac
    [ -f "$real" ] || continue
    real="$(readlink -f "$real" 2>/dev/null || echo "$real")"
    [ "$(basename "$real")" = "$name" ] && continue
    bundle_dylib "$real"
    install_name_tool -change "$dep" "@loader_path/$(basename "$real")" "$OUT/lib/$name" 2>/dev/null
  done
  codesign --force --sign - "$OUT/lib/$name" 2>/dev/null
  # the name it was asked for by, when that was a link: Wine opens some libraries by that name
  [ "$(basename "$1")" = "$name" ] || ln -sf "$name" "$OUT/lib/$(basename "$1")"
}

# Wine is compiled with debug information, which is most of what it builds (1.7 GB against
# 856 MB). The runtime is always stripped; the unstripped files are kept beside it in
# build/finewine-runtime-symbols, at the same relative paths, for anyone who builds locally and
# wants to debug or symbolize a crash address. That folder is local only: it is never part of
# the runtime, of the archive `archive` makes, or of a released FineWine.
strip_runtime(){
  local symbols="$BUILD_DIR/finewine-runtime-symbols" f rel before after
  before="$(du -sk "$OUT" | cut -f1)"
  rm -rf "$symbols"
  # Windows-side modules (PE files) and Mac-side modules and programs (Mach-O files).
  while IFS= read -r f; do
    rel="${f#$OUT/}"
    mkdir -p "$symbols/$(dirname "$rel")"; cp -p "$f" "$symbols/$rel"
    case "$f" in
      */aarch64-windows/*|*/i386-windows/*) llvm-strip --strip-debug "$f" 2>/dev/null || true ;;
      *) strip -S -x "$f" 2>/dev/null || true ;;
    esac
  done < <(find "$OUT/lib/wine/aarch64-windows" "$OUT/lib/wine/i386-windows" "$OUT/lib/wine/aarch64-unix" "$OUT/bin" -type f \
             \( -name '*.dll' -o -name '*.exe' -o -name '*.sys' -o -name '*.drv' -o -name '*.ocx' -o -name '*.cpl' \
                -o -name '*.acm' -o -name '*.ax' -o -name '*.tlb' -o -name '*.so' -o -name '*.com' -o -name '*.ds' \
                -o -name '*.msstyles' -o -perm -u+x \) ! -name '*.a' ! -name '*.pl')
  after="$(du -sk "$OUT" | cut -f1)"
  echo "stripped: $((before / 1024)) MB -> $((after / 1024)) MB; symbols kept in $symbols ($(du -sh "$symbols" | cut -f1), local only)"
}

# Lists files in the runtime that still carry debug information. Prints nothing when clean.
find_debug_info(){
  local f
  while IFS= read -r f; do
    if llvm-objdump -h "$f" 2>/dev/null | grep -qE '[[:space:]]\.debug_|[[:space:]]__debug_'; then echo "${f#$OUT/}"; fi
  done < <(find "$OUT" -type f \( -name '*.dll' -o -name '*.exe' -o -name '*.sys' -o -name '*.drv' -o -name '*.so' -o -name '*.dylib' \))
}

# Lists Mac-side files in the runtime that still name a library or a search path in Homebrew
# or in the build folder. Such a file loads on the Mac that built it and fails on a player's
# Mac, or there loads whatever Homebrew has installed instead. Prints nothing when clean.
find_build_paths(){
  local hb f refs
  hb="$("$BREW" --prefix)"
  while IFS= read -r f; do
    refs="$( { otool -L "$f" 2>/dev/null | awk 'NR>1{print $1}'
               otool -l "$f" 2>/dev/null | awk '/LC_RPATH/{getline; getline; print $2}'; } \
             | grep -F -e "$hb/" -e "$BUILD_DIR/" || true)"
    [ -z "$refs" ] || echo "${f#$OUT/}: $(printf '%s' "$refs" | tr '\n' ' ')"
  done < <(find "$OUT/bin" "$OUT/lib" -type f \( -name '*.so' -o -name '*.dylib' -o -perm -u+x \))
}
BUILD_PATHS_HINT="they would not load on a Mac without this build folder or Homebrew. A winedmo.so linked to Homebrew's FFmpeg was configured before build/finewine-deps had FFmpeg: run 'configure' and 'build' again, then 'package'"

# The archive that gets released: the stripped runtime folder and nothing else.
cmd_archive(){
  log "Archiving the runtime for release"
  [ -f "$OUT/runtime.json" ] || die "run 'package' first"
  toolchain
  local id leftovers archive
  leftovers="$(find_debug_info)"
  [ -z "$leftovers" ] || { echo "$leftovers" | head -n 10; die "these files still carry debug information; not archiving"; }
  leftovers="$(find_build_paths)"
  [ -z "$leftovers" ] || { echo "$leftovers" | head -n 10; die "these files still refer to Homebrew or the build folder; not archiving: $BUILD_PATHS_HINT"; }
  # The upstream versions in it, now that every add-on is in (Settings > About shows them).
  BUILD_DIR="$BUILD_DIR" "$REPO/scripts/lib/runtime-components.sh" "$OUT" || die "could not record the runtime's components"
  id="$(sed -n 's/.*"id": *"\([^"]*\)".*/\1/p' "$OUT/runtime.json")"
  archive="$BUILD_DIR/$id.tar.xz"
  # Only the runtime folder goes in, under its id; the symbols folder is a sibling, not a child.
  tar -C "$BUILD_DIR" -cf - -s "|^finewine-runtime|$id|" finewine-runtime | xz -T0 -6 > "$archive"
  shasum -a 256 "$archive" | awk '{print $1}' > "$archive.sha256"
  echo "archive: $archive ($(du -h "$archive" | cut -f1)), sha256 $(cat "$archive.sha256")"
}

cmd_package(){
  log "Packaging the runtime"
  [ -x "$OBJ/loader/wine" ] || die "run 'build' first"
  toolchain
  # Install into a staging folder first: the existing runtime is only replaced once that worked.
  rm -rf "$STAGE"
  make -C "$OBJ" install DESTDIR="$STAGE" > "$BUILD_DIR/install-runtime.log" 2>&1 \
    || { rm -rf "$STAGE"; die "install failed, see $BUILD_DIR/install-runtime.log (the existing runtime was left alone)"; }
  rm -rf "$OUT"
  mkdir -p "$OUT"
  for d in bin lib share; do [ -d "$STAGE/$d" ] && mv "$STAGE/$d" "$OUT/$d"; done
  rm -rf "$STAGE" "$OUT/share/man" "$OUT/include"

  local hb; hb="$("$BREW" --prefix)"
  # The libraries Wine opens by name at run time. FineWine puts <runtime>/lib on
  # DYLD_FALLBACK_LIBRARY_PATH, so they only need to be here.
  # FreeType, GnuTLS (with Nettle and GMP) and SDL2 (controllers), built for macOS $MACOS_MIN.
  # Without SDL2 Wine would read controllers through macOS's IOHID support, each in its own layout.
  for lib in "$DEPS/lib/libfreetype.6.dylib" "$DEPS/lib/libgnutls.30.dylib" "$DEPS/lib/libSDL2-2.0.0.dylib"; do
    [ -f "$lib" ] || die "no $lib: run scripts/build-finewine-deps.sh"
    bundle_dylib "$lib"
  done
  # GStreamer, for video and audio in games (Media Foundation, DirectShow): Wine's
  # winegstreamer.so links to it, and its plugins are loaded from <runtime>/lib/gstreamer-1.0
  # (runtime patch 0060 points GStreamer there). Each plugin's libraries are copied to
  # <runtime>/lib like the others and the plugin is pointed at them. That includes FFmpeg's
  # (libavcodec and the rest), which the libav plugin links to.
  # winegstreamer.so, and winedmo.so (Wine's FFmpeg media source) when configure found the
  # dependencies' FFmpeg, are linked to the libraries by their path in the build folder; in the
  # runtime they have to find the runtime's copies (through their rpath to <runtime>/lib), or
  # two copies of GStreamer end up loaded and neither knows the other's plugins.
  local unixlib pdep
  for unixlib in winegstreamer.so winedmo.so; do
    unixlib="$OUT/lib/wine/aarch64-unix/$unixlib"
    [ -f "$unixlib" ] || continue
    { otool -L "$unixlib" | awk 'NR>1{print $1}' | grep "^$DEPS/" || true; } | while IFS= read -r pdep; do
      bundle_dylib "$pdep"
      install_name_tool -change "$pdep" "@rpath/$(basename "$(readlink -f "$pdep")")" "$unixlib" 2>/dev/null
    done
    { otool -l "$unixlib" | awk '/LC_RPATH/{getline; getline; print $2}' | grep "^$DEPS" || true; } | while IFS= read -r pdep; do
      install_name_tool -delete_rpath "$pdep" "$unixlib" 2>/dev/null
    done
  done
  if [ -d "$DEPS/lib/gstreamer-1.0" ] && [ -f "$OUT/lib/wine/aarch64-unix/winegstreamer.so" ]; then
    local plugin pname
    mkdir -p "$OUT/lib/gstreamer-1.0"
    for plugin in "$DEPS"/lib/gstreamer-1.0/*.dylib; do
      pname="$(basename "$plugin")"
      cp -L "$plugin" "$OUT/lib/gstreamer-1.0/$pname"; chmod u+w "$OUT/lib/gstreamer-1.0/$pname"
      install_name_tool -id "@rpath/$pname" "$OUT/lib/gstreamer-1.0/$pname" 2>/dev/null
      { otool -L "$plugin" | awk 'NR>1{print $1}' | grep "^$DEPS/lib/[^/]*$" || true; } | while IFS= read -r pdep; do
        bundle_dylib "$pdep"
        install_name_tool -change "$pdep" "@loader_path/../$(basename "$(readlink -f "$pdep")")" "$OUT/lib/gstreamer-1.0/$pname" 2>/dev/null
      done
      { otool -l "$OUT/lib/gstreamer-1.0/$pname" | awk '/LC_RPATH/{getline; getline; print $2}' | grep "^$DEPS" || true; } | while IFS= read -r pdep; do
        install_name_tool -delete_rpath "$pdep" "$OUT/lib/gstreamer-1.0/$pname" 2>/dev/null
      done
    done
  fi
  # The licences of the libraries above, and where their sources come from (SOURCES.txt, and
  # FFmpeg's SOURCE.txt with how it was configured), as build-finewine-deps.sh collected them.
  if [ -d "$DEPS/share/licenses" ]; then
    mkdir -p "$OUT/share/finewine/licenses"
    cp -R "$DEPS/share/licenses/" "$OUT/share/finewine/licenses/"
  fi
  # Wine opens SDL2 by the name it was linked under, without the patch level.
  [ -f "$OUT/lib/libSDL2-2.0.0.dylib" ] && ln -sf libSDL2-2.0.0.dylib "$OUT/lib/libSDL2-2.0.dylib"
  # MoltenVK: this repository's patched arm64 build when it exists, else Homebrew's.
  if [ -f "$BUILD_DIR/moltenvk-out-finewine/libMoltenVK.dylib" ]; then
    # MVK_FLAVOR=finewine scripts/build-moltenvk.sh: adds ray queries (patches/moltenvk).
    cp "$BUILD_DIR/moltenvk-out-finewine/libMoltenVK.dylib" "$OUT/lib/libMoltenVK.dylib"
  elif [ -f "$BUILD_DIR/moltenvk-out-aarch64/libMoltenVK.dylib" ]; then
    echo "note: no build/moltenvk-out-finewine; using the CrossOver ARM MoltenVK, which has no ray tracing"
    cp "$BUILD_DIR/moltenvk-out-aarch64/libMoltenVK.dylib" "$OUT/lib/libMoltenVK.dylib"
  elif [ -f "$hb/lib/libMoltenVK.dylib" ]; then
    bundle_dylib "$hb/lib/libMoltenVK.dylib"
  fi

  # Wine asks for the Vulkan loader by name; on macOS MoltenVK provides the same entry points.
  [ -f "$OUT/lib/libMoltenVK.dylib" ] && ln -sf libMoltenVK.dylib "$OUT/lib/libvulkan.1.dylib"

  local wine_version id name
  wine_version="$(sed 's/^Wine version //' "$SRC/VERSION")"
  id="finewine-$wine_version-$RUNTIME_VERSION"
  # A release build's RUNTIME_VERSION is the release it ships with (3.4.0, support-1.x-…), and
  # the app lists runtimes of several releases side by side: the name says which is which.
  name="FineWine $wine_version"
  [ "$RUNTIME_VERSION" = 1 ] || name="$name ($RUNTIME_VERSION)"
  # "built" tells the app which of two FineWine runtimes is the newer one, so it can offer to
  # move a prefix from an older runtime to the one in the app (docs/finewine-runtime-format.md).
  # "source" says which FineWine commit and patch set it was built from: the id stays the same
  # from one nightly to the next, and log bundles need to tell the builds apart.
  local source commit last_patch
  commit="$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  # runtime-extras too: its tools (the hang snapshot) are built into the runtime by this script
  [ -n "$(git -C "$REPO" status --porcelain -- patches scripts runtime-extras 2>/dev/null)" ] && commit="$commit+changes"
  last_patch="$(ls "$REPO"/patches/runtime/*.patch 2>/dev/null | sort | tail -1 | xargs -n1 basename 2>/dev/null | cut -c1-4)"
  source="FineWine $commit, runtime patches to ${last_patch:-none}"
  cat > "$OUT/runtime.json" <<JSON
{
  "id": "$id",
  "name": "$name",
  "version": "$RUNTIME_VERSION",
  "wineVersion": "$wine_version",
  "architecture": "arm64",
  "built": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "source": "$source",
  "graphics": {}
}
JSON
  # Wine opens freetype, gnutls, MoltenVK and the rest by bare name. dyld resolves a bare name
  # through the calling library's rpaths, so each Mac-side Wine library gets one pointing at
  # <runtime>/lib. The runtime then finds its libraries with no environment variable set.
  for so in "$OUT"/lib/wine/aarch64-unix/*.so; do
    otool -l "$so" | grep -A2 LC_RPATH | grep -q '@loader_path/../..' \
      || install_name_tool -add_rpath "@loader_path/../.." "$so" 2>/dev/null || true
  done

  strip_runtime

  # Mach-O files are signed ad hoc; arm64 macOS refuses to run unsigned code.
  find "$OUT/bin" "$OUT/lib" -type f \( -perm -u+x -o -name '*.so' -o -name '*.dylib' \) -print0 \
    | xargs -0 -n 50 codesign --force --sign - 2>/dev/null || true
  # The loader a second time, inside the app bundle that tells macOS it is a game (Game Mode);
  # FineWine runs programs that use Direct3D or Vulkan with it. Made after everything is
  # signed, so that the bundle is sealed with its final contents.
  "$REPO/scripts/lib/make-game-loader.sh" "$OUT/lib/wine/aarch64-unix" || die "could not make the game loader"
  # The stand-in for the Steam client that some games need to find before they start.
  "$REPO/scripts/lib/build-steam-helper.sh" "$OUT" || die "could not build the Steam helper"
  # The program that lets Discord find a Windows game by its file name (runtime patch 0039).
  "$REPO/scripts/lib/build-presence-helper.sh" "$OUT" "$MACOS_MIN" || die "could not build the presence helper"
  # The app that posts programs' balloon messages as macOS notifications (runtime patch 0108).
  "$REPO/scripts/lib/build-notification-helper.sh" "$OUT" "$MACOS_MIN" || die "could not build the notification helper"
  # The program that answers Call of Duty's start-up questions (runtime-extras/dialog-answerer).
  "$REPO/scripts/build-dialog-answerer.sh" "$OUT" || die "could not build the dialog answerer"
  # The tool that names where a frozen program's threads are (runtime-extras/hang-snapshot,
  # run by scripts/capture-hang.sh).
  "$REPO/scripts/build-hang-snapshot.sh" "$OUT" || die "could not build the hang snapshot"
  # The stand-in for Paradox's dowser.exe, which cannot load on macOS ARM64 (runtime-extras/paradox-dowser).
  "$REPO/scripts/build-paradox-dowser.sh" "$OUT" || die "could not build the Paradox dowser stand-in"
  # Wine Mono, Wine's .NET Framework, which installers' .NET custom actions and .NET programs need.
  "$REPO/scripts/build-wine-mono.sh" "$OUT" || die "could not add Wine Mono"
  # Packaging starts from an empty folder, so the two add-ons built by their own scripts are
  # put back when their builds exist: FEX (x64 programs) and DXMT (Direct3D 10 and 11 on Metal).
  if [ -f "$BUILD_DIR/fex-arm64ec/Bin/libarm64ecfex.dll" ]; then
    "$REPO/scripts/build-fex.sh" install | tail -n 1
  else
    echo "note: no FEX build; x64 programs will not run (scripts/build-fex.sh all)"
  fi
  if [ -f "$BUILD_DIR/dxmt-install/aarch64-unix/winemetal.so" ]; then
    "$REPO/scripts/build-dxmt.sh" install | tail -n 1
  else
    echo "note: no DXMT build; Direct3D 10 and 11 will not work (scripts/build-dxmt.sh all)"
  fi
  # The second Vulkan driver and the second Direct3D 12, when they have been built
  # (docs/project-information/37-kosmickrisp-and-vkd3d-proton.md). Both are optional: without
  # them the runtime has no "vulkan-kosmickrisp" and "vkd3d-proton-d3d12" entries, and the app
  # offers MoltenVK and Wine's own Direct3D 12 only. vkd3d-proton does not work on MoltenVK, so
  # it goes in only together with KosmicKrisp.
  local kk_in=0
  if [ "${KOSMICKRISP:-1}" = 0 ]; then
    echo "note: KOSMICKRISP=0; the runtime has MoltenVK and Wine's own Direct3D 12 only"
  elif [ -f "$BUILD_DIR/kosmickrisp-script-out/lib/kosmickrisp/libvulkan_kosmickrisp.dylib" ]; then
    BUILD_DIR="$BUILD_DIR" RUNTIME_DIR="$OUT" "$REPO/scripts/build-kosmickrisp.sh" runtime | tail -n 1
    kk_in=1
  else
    echo "note: no KosmicKrisp build; MoltenVK is the only Vulkan driver (scripts/build-kosmickrisp.sh all)"
  fi
  if [ "$kk_in" = 1 ] && [ -f "$BUILD_DIR/vkd3d-proton-out/aarch64-windows/d3d12core.dll" ]; then
    BUILD_DIR="$BUILD_DIR" RUNTIME_DIR="$OUT" WINE_OBJ="$OBJ" "$REPO/scripts/build-vkd3d-proton.sh" install | tail -n 1
  elif [ "$kk_in" = 1 ]; then
    echo "note: no vkd3d-proton build; Direct3D 12 is Wine's own on either Vulkan driver (scripts/build-vkd3d-proton.sh all)"
  elif [ "${KOSMICKRISP:-1}" != 0 ] && [ -f "$BUILD_DIR/vkd3d-proton-out/aarch64-windows/d3d12core.dll" ]; then
    echo "note: vkd3d-proton is built but left out: it needs KosmicKrisp, which is not in this runtime"
  fi
  # Always run when the bridge was placed: it also takes its two modules out of Wine's own.
  if [ -f "$OBJ/programs/steam.exe/arm64ec-windows/steam.exe" ]; then
    "$REPO/scripts/build-steam-bridge.sh" install | tail -n 1
  else
    rm -f "$OUT/lib/wine/aarch64-windows/steam.exe" "$OUT/lib/wine/aarch64-windows/lsteamclient.dll" \
          "$OUT/lib/wine/aarch64-unix/lsteamclient.so" \
          "$OUT/lib/wine/i386-windows/steam.exe" "$OUT/lib/wine/i386-windows/lsteamclient.dll"
    echo "note: no Steam bridge; games started from Steam will not reach it (scripts/build-steam-bridge.sh all)"
  fi
  # No ARM64EC call into a Visual C++ runtime may go through an empty exit thunk: FineWine loads
  # Microsoft's copies first, which are x64 code, and the call would jump into the caller's own
  # header (issue 167, runtime patch 0155).
  local thunks
  thunks="$(python3 "$REPO/scripts/lib/check-exit-thunks.py" --llvm "$("$BREW" --prefix llvm)/bin" \
      --only '(vcruntime140(_1)?|msvcp140(_[a-z0-9_]+)?|concrt140|vccorlib140|vcomp140|msvc[pr](80|90|100|110|120))\.dll' \
      "$OUT"/lib/wine/aarch64-windows/* | sed "s|$OUT/lib/wine/aarch64-windows/||")"
  [ -z "$thunks" ] || die "calls into a Visual C++ runtime without an exit thunk (runtime patch 0155):
$thunks"
  # Which upstream versions it holds, from finewine-sources.lock, for Settings > About
  # (runtime.json "components"; 'archive' records them again once every add-on is in).
  BUILD_DIR="$BUILD_DIR" "$REPO/scripts/lib/runtime-components.sh" "$OUT" || die "could not record the runtime's components"
  echo "runtime: $OUT ($id, $(du -sh "$OUT" | cut -f1))"
  # Every Mac binary in the runtime must run on macOS $MACOS_MIN, except the KosmicKrisp driver
  # (macOS 26), which nothing else may be linked to.
  "$REPO/scripts/lib/check-runtime-compat.sh" "$OUT" "$MACOS_MIN" \
    || die "the runtime does not run on macOS $MACOS_MIN (see above)"
  # Checked last, so that the runtime is complete for local tests even when this fails; a
  # failure here stops a release, as 'archive' checks the same.
  local leftovers
  leftovers="$(find_build_paths)"
  [ -z "$leftovers" ] || { echo "$leftovers" | head -n 10; die "these files still refer to Homebrew or the build folder: $BUILD_PATHS_HINT"; }
}

case "${1:-}" in
  deps) cmd_deps ;;
  fetch) cmd_fetch ;;
  apply) cmd_apply ;;
  configure) cmd_configure ;;
  build) cmd_build ;;
  package) cmd_package ;;
  archive) cmd_archive ;;
  all) cmd_deps; cmd_fetch; cmd_apply; cmd_configure; cmd_build; cmd_package ;;
  *) sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
