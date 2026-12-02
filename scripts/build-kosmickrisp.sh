#!/usr/bin/env bash
# build-kosmickrisp.sh — KosmicKrisp (Mesa's Vulkan driver on Metal) for the FineWine runtime.
#
# A FineWine runtime has two Vulkan drivers. MoltenVK is the default. KosmicKrisp is the second
# one, for macOS 26 and later and for prefixes that ask for it: vkd3d-proton needs Vulkan
# features MoltenVK does not have (docs/project-information/37-kosmickrisp-and-vkd3d-proton.md).
# Wine loads it by its full path, <runtime>/lib/kosmickrisp/libvulkan_kosmickrisp.dylib, with
# FINEWINE_VULKAN_DRIVER=kosmickrisp (patches/runtime/0095).
#
#   source     Mesa at the pinned commit (MESA_COMMIT in finewine-sources.lock) with
#              patches/kosmickrisp applied in name order. The folder may be empty or missing.
#   needs      Mesa compiles the driver's built-in shader code with a tool of its own
#              (mesa_clc) while building. That tool needs LLVM and clang (Homebrew's, the
#              libraries linked into the tool), the SPIRV-LLVM-Translator and SPIRV-Tools. The
#              last two are built here from pinned sources as static libraries for macOS 26.0,
#              with SPIRV-Headers, into build/kosmickrisp-deps. The tool is not shipped, so
#              neither LLVM nor the translator is in the driver; SPIRV-Tools is (the driver
#              calls it), which is why it must be a static library built for macOS 26.0 and not
#              Homebrew's.
#   build      only the kosmickrisp Vulkan driver, arm64, for macOS 26.0 and later, with
#              Apple's compiler. No OpenGL, no other driver, no zstd.
#   output     build/kosmickrisp-script-out/lib/kosmickrisp/
#                libvulkan_kosmickrisp.dylib   stripped, signed ad hoc, install name
#                                              @rpath/kosmickrisp/libvulkan_kosmickrisp.dylib
#                drirc.d/                      Mesa's per-game settings (read only when
#                                              DRIRC_CONFIGDIR names this folder)
#                licenses/, SOURCES            licence texts; what it was built from
#              `install` stops if the driver needs any library outside /usr/lib and
#              /System/Library, if its minimum macOS is not 26.0, or if a copy of it in another
#              folder fails the load test (KK_LOADTEST below); it then leaves nothing staged.
#              With RUNTIME_DIR set, `install` also copies that folder to
#              <RUNTIME_DIR>/lib/kosmickrisp and, when the runtime has a runtime.json, adds the
#              "vulkan-kosmickrisp" entry, which is how the app knows the runtime has it, with
#              "metalfx": true when the driver takes FineWine's MetalFX request (DLSS).
#              `runtime` does only that last part, from the folder `install` staged, and needs
#              neither the sources nor the build tools: scripts/build-finewine-runtime.sh
#              package uses it to put the driver back into the runtime it has just made.
#
# Usage:  scripts/build-kosmickrisp.sh [all]     deps -> fetch -> apply -> configure -> build -> install
#         scripts/build-kosmickrisp.sh <step>    deps | fetch | apply | configure | build | install | runtime | clean
#         scripts/build-kosmickrisp.sh loadtest <dylib>   only the load test, on a driver built before
#         scripts/build-kosmickrisp.sh host      says whether this Mac can build the driver
#                                                (exit status 0) or what it lacks (1)
#         `all` builds the dependencies only when they are missing or their pins have changed;
#         `deps` always builds them again.
# Needs:  macOS 26 or later on Apple silicon, Xcode's command line tools, and from Homebrew:
#         llvm (major version BREW_LLVM_MAJOR), zstd, meson, ninja, cmake, pkgconf, python3.
#         Network for the first run (the sources, and the Python packages Mesa's build uses).
# Env:    BUILD_DIR (default ./build), RUNTIME_DIR (default none: nothing is installed into a
#         runtime), KK_PATCHES (default patches/kosmickrisp), KK_LLVM (default Homebrew's llvm),
#         PYTHON (default python3), and every MESA_* key of finewine-sources.lock.
#         KK_LOADTEST   how `install` tests the driver:
#           full   loads a copy from another folder and creates a Vulkan device on Metal
#           light  loads a copy from another folder, checks the three vk_icd* entry points and
#                  creates a VkInstance; then lists the GPUs and only reports when there is
#                  none it can use (0 devices, VK_SUCCESS; an error from the listing still
#                  fails, since it means a GPU was found and not set up). For machines whose GPU has no Metal 4 (virtual machines,
#                  CI runners): there a device cannot be created, and trying is not safe.
#           auto   (default) full when a GPU in this Mac supports Metal 4 and the Apple7 family
#                  (a small program asks Metal; it sends no GPU work), light otherwise.
#         The mode that ran is printed and written to <build>/kosmickrisp-script-build/loadtest-result
#         (first line "full" or "light", then what the test said). KK_LOADTEST_PRETEND_INCAPABLE=1
#         makes `auto` act as if the GPU check said no, and the light test as if no GPU was
#         listed, to try the light path on a Mac that has Metal 4 (nothing is sent to the GPU).
#         KK_VULKAN_INCLUDE: the Vulkan headers for the load test (default Mesa's, in the source).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO/scripts/lib/sources-lock.sh"; lock_load   # MESA_*, BREW_LLVM_MAJOR
BUILD_DIR="${BUILD_DIR:-$REPO/build}"
RUNTIME_DIR="${RUNTIME_DIR:-}"
KK_PATCHES="${KK_PATCHES:-$REPO/patches/kosmickrisp}"
PYTHON="${PYTHON:-python3}"
MACOS_MIN=26.0

SRC_TOP="$BUILD_DIR/kosmickrisp-deps-src"   # every source this script fetches
MESA_SRC="$SRC_TOP/mesa"
HEADERS_SRC="$SRC_TOP/spirv-headers"
TOOLS_SRC="$SRC_TOP/spirv-tools"
TRANSLATOR_SRC="$SRC_TOP/spirv-llvm-translator"
DEPS="$BUILD_DIR/kosmickrisp-deps"          # where the dependencies are installed
VENV="$DEPS/venv"
TOP="$BUILD_DIR/kosmickrisp-script-build"   # object folders and logs
OBJ="$TOP/mesa"
OUT="$BUILD_DIR/kosmickrisp-script-out"
STAGE="$OUT/lib/kosmickrisp"
DYLIB_NAME=libvulkan_kosmickrisp.dylib
# The first Mesa checkout of this work (the spike's). Read only: when it is at the pinned
# commit, Mesa is fetched from it and not from the network.
MESA_LOCAL="${MESA_LOCAL:-$BUILD_DIR/mesa-kosmickrisp-src}"
KK_LOADTEST="${KK_LOADTEST:-auto}"
LOADTEST_RESULT="$TOP/loadtest-result"

log(){ printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die(){ echo "ERROR: $*" >&2; exit 1; }

for key in MESA_GIT MESA_COMMIT MESA_SPIRV_HEADERS_GIT MESA_SPIRV_HEADERS_COMMIT \
           MESA_SPIRV_TOOLS_GIT MESA_SPIRV_TOOLS_COMMIT MESA_SPIRV_LLVM_TRANSLATOR_GIT \
           MESA_SPIRV_LLVM_TRANSLATOR_COMMIT MESA_PYTHON_PACKAGES; do
  [ -n "${!key:-}" ] || die "$key is not set: finewine-sources.lock must name it"
done

BREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
KK_LLVM="${KK_LLVM:-$BREW_PREFIX/opt/llvm}"
# Only these build tools are taken from Homebrew; its libraries are kept off the search paths
# (see cmd_configure), so that none of them can end up in the driver.
TOOL_PATH="$VENV/bin:$KK_LLVM/bin:$BREW_PREFIX/bin:/usr/bin:/bin:/usr/sbin:/sbin"
MIN_FLAG="-mmacosx-version-min=$MACOS_MIN"

check_host(){
  [ "$(uname -s)" = "Darwin" ] && [ "$(uname -m)" = "arm64" ] || die "KosmicKrisp is built on an Apple silicon Mac"
  # The driver is built for macOS $MACOS_MIN and `install` loads it and creates a device.
  local macos; macos="$(sw_vers -productVersion)"
  [ "${macos%%.*}" -ge "${MACOS_MIN%%.*}" ] || die "KosmicKrisp is built on macOS $MACOS_MIN or later; this Mac has macOS $macos"
  local tool
  for tool in cmake ninja meson pkg-config; do
    PATH="$TOOL_PATH" command -v "$tool" >/dev/null || die "$tool is not installed (brew install meson ninja cmake pkgconf)"
  done
  [ -x "$KK_LLVM/bin/llvm-config" ] || die "no LLVM at $KK_LLVM (brew install llvm)"
  local got; got="$("$KK_LLVM/bin/llvm-config" --version)"
  [ "${got%%.*}" = "${BREW_LLVM_MAJOR:-${got%%.*}}" ] \
    || lock_fail "LLVM at $KK_LLVM is $got; finewine-sources.lock expects major version $BREW_LLVM_MAJOR"
  LLVM_VERSION="$got"
}

# What the dependencies in $DEPS were built from. `all` builds them again when this changes.
deps_stamp(){
  printf '%s\n' "spirv-headers $MESA_SPIRV_HEADERS_COMMIT" "spirv-tools $MESA_SPIRV_TOOLS_COMMIT" \
    "spirv-llvm-translator $MESA_SPIRV_LLVM_TRANSLATOR_COMMIT" "llvm $LLVM_VERSION" \
    "python $MESA_PYTHON_PACKAGES" "macos $MACOS_MIN arm64" "licenses in deps"
}

fetch_commit(){   # <what> <url> <commit> <folder>
  local what="$1" url="$2" commit="$3" dir="$4"
  rm -rf "$dir"; git init -q "$dir"
  git -C "$dir" fetch -q --depth 1 "$url" "$commit" 2>/dev/null \
    || git -C "$dir" fetch -q "$url" || die "could not fetch $url"
  git -C "$dir" checkout -q "$commit" 2>/dev/null || git -C "$dir" checkout -q FETCH_HEAD
  lock_check "$what" "$(git -C "$dir" rev-parse HEAD)" "$commit"
  echo "$what: $(git -C "$dir" rev-parse HEAD)"
}

cmake_install(){   # <what> <source> <object folder> <cmake options>...
  local what="$1" src="$2" obj="$3"; shift 3
  rm -rf "$obj"
  PATH="$TOOL_PATH" cmake -S "$src" -B "$obj" -G Ninja -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX="$DEPS" -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
      -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOS_MIN" -DCMAKE_OSX_ARCHITECTURES=arm64 \
      -DBUILD_SHARED_LIBS=OFF "$@" > "$TOP/deps-$what-setup.log" 2>&1 \
    || die "cmake ($what) failed, see $TOP/deps-$what-setup.log"
  PATH="$TOOL_PATH" ninja -C "$obj" install > "$TOP/deps-$what-build.log" 2>&1 \
    || die "build ($what) failed, see $TOP/deps-$what-build.log"
}

cmd_deps(){
  check_host
  log "Fetching SPIRV-Headers, SPIRV-Tools and the SPIRV-LLVM-Translator"
  mkdir -p "$SRC_TOP" "$TOP"
  fetch_commit SPIRV-Headers "$MESA_SPIRV_HEADERS_GIT" "$MESA_SPIRV_HEADERS_COMMIT" "$HEADERS_SRC"
  fetch_commit SPIRV-Tools "$MESA_SPIRV_TOOLS_GIT" "$MESA_SPIRV_TOOLS_COMMIT" "$TOOLS_SRC"
  fetch_commit SPIRV-LLVM-Translator "$MESA_SPIRV_LLVM_TRANSLATOR_GIT" "$MESA_SPIRV_LLVM_TRANSLATOR_COMMIT" "$TRANSLATOR_SRC"

  log "Building them into $DEPS (static, arm64, macOS $MACOS_MIN)"
  rm -rf "$DEPS"; mkdir -p "$DEPS"
  cmake_install spirv-headers "$HEADERS_SRC" "$TOP/deps-spirv-headers" -DSPIRV_HEADERS_ENABLE_TESTS=OFF
  # No programs and no tests: only the libraries are used.
  cmake_install spirv-tools "$TOOLS_SRC" "$TOP/deps-spirv-tools" \
      -DSPIRV-Headers_SOURCE_DIR="$HEADERS_SRC" -DSPIRV_SKIP_TESTS=ON -DSPIRV_SKIP_EXECUTABLES=ON \
      -DSPIRV_WERROR=OFF -DSPIRV_TOOLS_BUILD_STATIC=ON
  # SPIRV-Tools also builds one shared library whatever it is told. Mesa must not find it.
  rm -f "$DEPS"/lib/libSPIRV-Tools-shared.dylib "$DEPS"/lib/pkgconfig/SPIRV-Tools-shared.pc
  cmake_install spirv-llvm-translator "$TRANSLATOR_SRC" "$TOP/deps-spirv-llvm-translator" \
      -DLLVM_DIR="$KK_LLVM/lib/cmake/llvm" -DLLVM_SPIRV_INCLUDE_TESTS=OFF \
      -DLLVM_EXTERNAL_SPIRV_HEADERS_SOURCE_DIR="$HEADERS_SRC"
  [ -f "$DEPS/lib/libSPIRV-Tools.a" ] && [ -f "$DEPS/lib/libLLVMSPIRVLib.a" ] \
    || die "the static libraries did not come out, see $TOP/deps-*.log"
  if ls "$DEPS"/lib/*.dylib >/dev/null 2>&1; then die "a shared library was installed into $DEPS/lib"; fi

  # The licences `install` ships with the driver. Kept here and not read from the sources,
  # because CI restores $DEPS from its cache and then never fetches the sources.
  mkdir -p "$DEPS/licenses"
  cp "$TOOLS_SRC/LICENSE" "$DEPS/licenses/LICENSE.SPIRV-Tools"
  cp "$HEADERS_SRC/LICENSE" "$DEPS/licenses/LICENSE.SPIRV-Headers"

  deps_host_parts
  deps_stamp > "$DEPS/.finewine-built-from"
  echo "dependencies: $DEPS"
}

# The two parts of $DEPS that point into this Mac's Homebrew: the libzstd link and the Python
# environment (whose python is a link to Homebrew's). Made again on their own when a copy of
# $DEPS from elsewhere (CI's cache) has them pointing at something that is not there.
deps_host_parts(){
  # LLVM's static libraries ask for libzstd, which Homebrew has and macOS does not. A folder
  # with that one library is put on the linker's path, in place of all of Homebrew's lib.
  local zstd="$BREW_PREFIX/opt/zstd/lib/libzstd.dylib"
  [ -f "$zstd" ] || die "no $zstd (brew install zstd)"
  mkdir -p "$DEPS/hostlib"; ln -sf "$zstd" "$DEPS/hostlib/libzstd.dylib"

  log "Python packages for Mesa's build ($MESA_PYTHON_PACKAGES)"
  rm -rf "$VENV"
  "$PYTHON" -m venv "$VENV" || die "could not make a Python environment with $PYTHON"
  # shellcheck disable=SC2086 # a list of package==version words
  "$VENV/bin/pip" install --quiet --disable-pip-version-check $MESA_PYTHON_PACKAGES > "$TOP/deps-python.log" 2>&1 \
    || die "pip failed, see $TOP/deps-python.log"
}

deps_if_needed(){
  check_host
  if [ -f "$DEPS/.finewine-built-from" ] && [ "$(cat "$DEPS/.finewine-built-from")" = "$(deps_stamp)" ]; then
    # The stamp matches (built here, or restored from CI's cache): the libraries are used as
    # they are. Only the links into Homebrew are checked, and remade if they lead nowhere.
    if [ -e "$DEPS/hostlib/libzstd.dylib" ] && "$VENV/bin/python" -c 'import mako, yaml, packaging' 2>/dev/null; then
      echo "dependencies in $DEPS are up to date"
    else
      echo "dependencies in $DEPS are up to date, but their links into Homebrew are not: making those again"
      deps_host_parts
    fi
  else
    cmd_deps
  fi
}

cmd_fetch(){
  log "Fetching Mesa $MESA_VERSION ($MESA_COMMIT)"
  mkdir -p "$SRC_TOP"
  local from="$MESA_GIT"
  if [ -d "$MESA_LOCAL/.git" ] && [ "$(git -C "$MESA_LOCAL" rev-parse HEAD 2>/dev/null)" = "$MESA_COMMIT" ]; then
    from="$MESA_LOCAL"; echo "from the local checkout $MESA_LOCAL"
  fi
  rm -rf "$MESA_SRC"; git init -q "$MESA_SRC"
  if [ "$from" = "$MESA_LOCAL" ]; then
    git -C "$MESA_SRC" fetch -q --depth 1 "$from" HEAD || die "could not fetch from $from"
  else
    git -C "$MESA_SRC" fetch -q --depth 1 "$from" "$MESA_COMMIT" || die "could not fetch $MESA_COMMIT from $from"
  fi
  git -C "$MESA_SRC" checkout -q FETCH_HEAD
  lock_check Mesa "$(git -C "$MESA_SRC" rev-parse HEAD)" "$MESA_COMMIT"
  echo "source: $MESA_SRC ($(cat "$MESA_SRC/VERSION"))"
}

cmd_apply(){
  log "Applying $KK_PATCHES"
  [ -d "$MESA_SRC/.git" ] || die "run 'fetch' first"
  # Back to the fetched commit first, so that a second 'apply' gives the same tree as the first.
  git -C "$MESA_SRC" checkout -q -f HEAD -- .
  git -C "$MESA_SRC" clean -q -f -d
  local f n=0
  : > "$TOP/applied-patches.txt"
  if [ -d "$KK_PATCHES" ]; then
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      git -C "$MESA_SRC" apply "$f" || die "patch failed: $f"
      basename "$f" >> "$TOP/applied-patches.txt"
      n=$((n+1))
    done < <(find "$KK_PATCHES" -maxdepth 1 -type f -name '*.patch' | LC_ALL=C sort)
  fi
  echo "applied $n patches"
}

cmd_configure(){
  check_host
  log "Configuring Mesa: only the kosmickrisp Vulkan driver, arm64, macOS $MACOS_MIN"
  [ -d "$MESA_SRC/.git" ] || die "run 'fetch' first"
  [ -f "$DEPS/.finewine-built-from" ] || die "run 'deps' first"
  rm -rf "$OBJ"
  # PKG_CONFIG_LIBDIR, not PKG_CONFIG_PATH: only the dependencies built here can be found, never
  # Homebrew's SPIRV-Tools or anything else of Homebrew's. The link path has only libzstd, for
  # the build tools. The prefix is a folder that does not exist: Mesa compiles it in as the place
  # to look for settings files, and nothing is installed from this build with meson.
  ( cd "$MESA_SRC" && env PATH="$TOOL_PATH" MACOSX_DEPLOYMENT_TARGET="$MACOS_MIN" \
      PKG_CONFIG_LIBDIR="$DEPS/lib/pkgconfig" PKG_CONFIG_PATH= \
      CC=/usr/bin/clang CXX=/usr/bin/clang++ OBJC=/usr/bin/clang \
      meson setup "$OBJ" --buildtype=release --prefix=/nonexistent/finewine-kosmickrisp --wrap-mode=nodownload \
        -Dvulkan-drivers=kosmickrisp -Dgallium-drivers= -Dplatforms=macos \
        -Dopengl=false -Dglx=disabled -Degl=disabled -Dgbm=disabled \
        -Dgles1=disabled -Dgles2=disabled -Dzstd=disabled \
        -Dllvm=enabled -Dshared-llvm=disabled \
        -Dc_args="$MIN_FLAG" -Dcpp_args="$MIN_FLAG" -Dobjc_args="$MIN_FLAG" \
        -Dc_link_args="$MIN_FLAG -L$DEPS/hostlib" -Dcpp_link_args="$MIN_FLAG -L$DEPS/hostlib" \
        -Dobjc_link_args="$MIN_FLAG" ) > "$TOP/mesa-setup.log" 2>&1 \
    || die "meson setup failed, see $TOP/mesa-setup.log"
  grep -E 'Run-time dependency (LLVM|llvmspirvlib|spirv-tools) found' "$TOP/mesa-setup.log" || true
}

cmd_build(){
  check_host
  log "Building KosmicKrisp"
  [ -f "$OBJ/build.ninja" ] || die "run 'configure' first"
  env PATH="$TOOL_PATH" MACOSX_DEPLOYMENT_TARGET="$MACOS_MIN" ninja -C "$OBJ" > "$TOP/mesa-build.log" 2>&1 \
    || die "build failed, see $TOP/mesa-build.log"
  [ -f "$OBJ/src/kosmickrisp/vulkan/$DYLIB_NAME" ] || die "no $DYLIB_NAME came out of the build"
  echo "built: $OBJ/src/kosmickrisp/vulkan/$DYLIB_NAME"
}

# The checks a driver must pass before it may go into a runtime.
check_dylib(){   # <dylib>
  local dylib="$1" bad minos
  file -b "$dylib" | grep -q 'Mach-O 64-bit dynamically linked shared library arm64' || die "$dylib is not an arm64 library"
  bad="$(otool -L "$dylib" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/|@rpath/kosmickrisp/)' || true)"
  [ -z "$bad" ] || die "$dylib needs libraries that are not part of macOS:
$bad"
  minos="$(otool -l "$dylib" | awk '/LC_BUILD_VERSION/{b=1} b&&/minos/{print $2; exit}')"
  [ "$minos" = "$MACOS_MIN" ] || die "$dylib is built for macOS ${minos:-?} and later, not $MACOS_MIN"
  nm -gU "$dylib" | grep -q ' _vk_icdGetInstanceProcAddr$' || die "$dylib does not export vk_icdGetInstanceProcAddr"
  # A weak import from the system is a function macOS $MACOS_MIN lacks, and each must be one
  # that is known to be used behind a check: the same check, with the same list, as for the
  # rest of the runtime (scripts/lib/macos-gated-apis.txt, which also names the three that
  # Mesa declares weak itself).
  "$REPO/scripts/lib/check-macos-compat.sh" "$MACOS_MIN" "$dylib" \
    || die "$dylib uses system functions newer than macOS $MACOS_MIN that are not known to be checked for (see above)"
  codesign --verify --strict "$dylib" || die "$dylib has no valid signature"
}

# Asks Metal whether a GPU in this Mac can run KosmicKrisp: the driver takes the first device
# that supports MTLGPUFamilyMetal4 (src/kosmickrisp/bridge/mtl_device.m), and FineWine's
# patches assume Apple7 or later. Only queries; nothing is sent to the GPU. Prints what it found
# and exits 0 when the answer is yes, 10 when it is no; anything else is a failure of the check.
metal_probe(){   # <work folder>
  local work="$1"
  if [ "${KK_LOADTEST_PRETEND_INCAPABLE:-0}" = 1 ]; then
    echo "no GPU with Metal 4 (KK_LOADTEST_PRETEND_INCAPABLE=1: the check was not asked)"; return 10
  fi
  cat > "$work/metalprobe.m" <<'OBJC'
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

int main(void)
{
    @autoreleasepool {
        NSArray<id<MTLDevice>> *devs = MTLCopyAllDevices();
        if (!devs.count) { printf("no Metal device at all\n"); return 10; }
        for (id<MTLDevice> dev in devs) {
            if ([dev supportsFamily:MTLGPUFamilyMetal4] && [dev supportsFamily:MTLGPUFamilyApple7]) {
                printf("%s supports Metal 4 and Apple7\n", dev.name.UTF8String);
                return 0;
            }
        }
        printf("no GPU with Metal 4 and Apple7 (%s, %lu device(s))\n", devs[0].name.UTF8String,
               (unsigned long)devs.count);
        return 10;
    }
}
OBJC
  /usr/bin/clang -O1 -Wall -fobjc-arc "$MIN_FLAG" -framework Foundation -framework Metal \
      -o "$work/metalprobe" "$work/metalprobe.m" >&2 || { echo "could not compile the Metal check"; return 1; }
  "$work/metalprobe"
}

# Loads a copy of the driver from another folder the way Wine does (by full path, without the
# Vulkan loader). Shows that nothing in it depends on where it was built. In full mode it then
# creates a device; in light mode it stops after the instance (see KK_LOADTEST at the top).
load_test(){   # <dylib>
  local dylib="$1" work="$TOP/loadtest" away mode why out
  rm -rf "$work" "$LOADTEST_RESULT"; mkdir -p "$work"
  case "$KK_LOADTEST" in
    full|light) mode="$KK_LOADTEST"; why="KK_LOADTEST=$KK_LOADTEST" ;;
    auto)
      local rc=0; why="$(metal_probe "$work")" || rc=$?
      case "$rc" in
        0) mode=full ;;
        10) mode=light ;;
        *) die "the Metal check failed (status $rc): $why" ;;
      esac ;;
    *) die "KK_LOADTEST must be full, light or auto, not '$KK_LOADTEST'" ;;
  esac
  echo "load test mode: $mode ($why)"
  cat > "$work/loadtest.c" <<'C'
#include <stdio.h>
#include <string.h>
#include <dlfcn.h>
#include <vulkan/vulkan.h>

typedef PFN_vkVoidFunction (*gipa_t)(VkInstance, const char *);

/* loadtest <dylib> full|light [pretend-no-gpu] */
int main(int argc, char **argv)
{
    if (argc < 3) return 2;
    int full = !strcmp(argv[2], "full"), pretend = argc > 3 && !strcmp(argv[3], "pretend-no-gpu");
    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) { printf("dlopen failed: %s\n", dlerror()); return 1; }
    VkResult (*negotiate)(uint32_t *) = dlsym(lib, "vk_icdNegotiateLoaderICDInterfaceVersion");
    gipa_t gipa = (gipa_t)dlsym(lib, "vk_icdGetInstanceProcAddr");
    void *gpdpa = dlsym(lib, "vk_icdGetPhysicalDeviceProcAddr");
    if (!negotiate || !gipa || !gpdpa) {
        printf("missing entry point:%s%s%s\n", negotiate ? "" : " vk_icdNegotiateLoaderICDInterfaceVersion",
               gipa ? "" : " vk_icdGetInstanceProcAddr", gpdpa ? "" : " vk_icdGetPhysicalDeviceProcAddr");
        return 1;
    }
    uint32_t version = 7, count = 1, family = 0;
    if (negotiate(&version)) { printf("vk_icdNegotiateLoaderICDInterfaceVersion failed\n"); return 1; }

    VkApplicationInfo app = { VK_STRUCTURE_TYPE_APPLICATION_INFO, NULL, "loadtest", 1, "loadtest", 1, VK_API_VERSION_1_3 };
    VkInstanceCreateInfo ici = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, NULL, 0, &app };
    VkInstance inst;
    PFN_vkCreateInstance create_instance = (PFN_vkCreateInstance)gipa(NULL, "vkCreateInstance");
    if (!create_instance) { printf("no vkCreateInstance\n"); return 1; }
    VkResult r = create_instance(&ici, NULL, &inst);
    if (r) { printf("vkCreateInstance: %d\n", r); return 1; }
    PFN_vkDestroyInstance destroy_instance = (PFN_vkDestroyInstance)gipa(inst, "vkDestroyInstance");

    VkPhysicalDevice gpu;
    if (pretend) { r = VK_SUCCESS; count = 0; }
    else r = ((PFN_vkEnumeratePhysicalDevices)gipa(inst, "vkEnumeratePhysicalDevices"))(inst, &count, &gpu);
    if ((r && r != VK_INCOMPLETE) || !count) {
        /* Light mode accepts only "no GPU": KosmicKrisp skips a GPU without Metal 4 and returns
           VK_SUCCESS with 0 devices. An error code means the driver found a GPU and failed to
           set it up (or ran out of memory): that is a broken driver, in either mode. */
        if (!full && (r == VK_SUCCESS || r == VK_INCOMPLETE)) {
            /* Expected on a GPU without Metal 4: reported, not a failure. */
            printf("load test (light): driver loaded, entry points found, instance created; no usable GPU "
                   "(vkEnumeratePhysicalDevices: %d, %u devices%s), so no device was created\n",
                   r, count, pretend ? ", pretended" : "");
            destroy_instance(inst, NULL);
            return 0;
        }
        printf("vkEnumeratePhysicalDevices: %d, %u devices\n", r, count);
        return 1;
    }
    VkPhysicalDeviceDriverProperties driver = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DRIVER_PROPERTIES };
    VkPhysicalDeviceProperties2 props = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, &driver };
    ((PFN_vkGetPhysicalDeviceProperties2)gipa(inst, "vkGetPhysicalDeviceProperties2"))(gpu, &props);
    if (!full) {
        printf("load test (light): %s %s lists %s, Vulkan %u.%u.%u; no device was created (light mode)\n",
               driver.driverName, driver.driverInfo, props.properties.deviceName,
               VK_API_VERSION_MAJOR(props.properties.apiVersion), VK_API_VERSION_MINOR(props.properties.apiVersion),
               VK_API_VERSION_PATCH(props.properties.apiVersion));
        destroy_instance(inst, NULL);
        return 0;
    }

    float priority = 1.0f;
    VkDeviceQueueCreateInfo queue = { VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, NULL, 0, family, 1, &priority };
    VkDeviceCreateInfo dci = { VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, NULL, 0, 1, &queue };
    VkDevice device;
    r = ((PFN_vkCreateDevice)gipa(inst, "vkCreateDevice"))(gpu, &dci, NULL, &device);
    if (r) { printf("vkCreateDevice: %d\n", r); return 1; }
    printf("load test (full): %s %s on %s, Vulkan %u.%u.%u, device created\n", driver.driverName, driver.driverInfo,
           props.properties.deviceName, VK_API_VERSION_MAJOR(props.properties.apiVersion),
           VK_API_VERSION_MINOR(props.properties.apiVersion), VK_API_VERSION_PATCH(props.properties.apiVersion));
    ((PFN_vkDestroyDevice)gipa(inst, "vkDestroyDevice"))(device, NULL);
    destroy_instance(inst, NULL);
    return 0;
}
C
  /usr/bin/clang -O1 -Wall "$MIN_FLAG" -I"${KK_VULKAN_INCLUDE:-$MESA_SRC/include}" -o "$work/loadtest" "$work/loadtest.c" \
    || die "could not compile the load test"
  away="$(mktemp -d "${TMPDIR:-/tmp}/kosmickrisp-loadtest.XXXXXX")"
  cp "$dylib" "$away/$DYLIB_NAME"
  local pretend=()
  [ "${KK_LOADTEST_PRETEND_INCAPABLE:-0}" != 1 ] || pretend=(pretend-no-gpu)
  # Without the user's and the system's Mesa settings files, and from a folder of its own.
  if out="$(cd "$away" && env -i HOME="$away" "$work/loadtest" "$away/$DYLIB_NAME" "$mode" ${pretend[@]+"${pretend[@]}"})"; then
    rm -rf "$away"
    echo "$out"
    printf '%s\n%s\n%s\n' "$mode" "$why" "$out" > "$LOADTEST_RESULT"
  else
    rm -rf "$away"; echo "$out"
    if [ "$mode" = full ]; then die "the driver did not load and create a device from another folder (full load test)"
    else die "the driver did not load, export its entry points or create an instance from another folder (light load test)"; fi
  fi
}

# runtime.json: the "vulkan-kosmickrisp" graphics entry. The app offers KosmicKrisp for a
# runtime that has this entry and the library in the folder it names (and only on macOS 26 and
# later). The folder is not a Windows library folder and is never put on WINEDLLPATH; the entry
# has the same shape as the others so that one reader serves them all.
# "metalfx": true says the driver carries out FineWine's MetalFX request (patches/kosmickrisp
# 0019), the one nvngx.dll records for DLSS in Direct3D 12 and Vulkan programs; without it the
# app leaves FINEWINE_DLSS out for prefixes on KosmicKrisp (WineRuntime.kosmicKrispTakesMetalFXRequests).
# It goes by the driver itself, not by the patch list: the marker the driver puts in its
# driverInfo, which is also what nvngx.dll looks for before it sends a request.
METALFX_MARKER="FineWine MetalFX"
register_in_runtime_json(){   # <runtime.json> <dylib>
  local metalfx=false
  if LC_ALL=C grep -a -q -F "$METALFX_MARKER" "$2"; then metalfx=true; fi
  python3 - "$1" "$metalfx" <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path))
entry = {"dllPath": "lib/kosmickrisp", "overrides": {}}
if sys.argv[2] == "true":
    entry["metalfx"] = True
manifest.setdefault("graphics", {})["vulkan-kosmickrisp"] = entry
json.dump(manifest, open(path, "w"), indent=2)
open(path, "a").write("\n")
PY
}

cmd_install(){
  # The driver is put together and checked in a work folder, and only moved to the staging
  # folder once it has passed every check: `runtime` (and so scripts/build-finewine-runtime.sh
  # package) installs whatever is staged, and does not repeat the load test. The old staged
  # driver is removed first, so after a failed install nothing is staged at all, rather than a
  # driver from older sources.
  local built="$OBJ/src/kosmickrisp/vulkan/$DYLIB_NAME" work="$TOP/stage-work/kosmickrisp"
  local dylib="$work/$DYLIB_NAME"
  log "Staging the driver in $STAGE"
  [ -f "$built" ] || die "run 'build' first"
  rm -rf "$OUT" "$TOP/stage-work"; mkdir -p "$work/licenses" "$work/drirc.d"
  cp "$built" "$dylib"
  # Wine opens the driver by its full path, so the name only has to be free of build paths.
  install_name_tool -id "@rpath/kosmickrisp/$DYLIB_NAME" "$dylib"
  strip -x "$dylib" 2> "$TOP/strip.log" || die "strip failed, see $TOP/strip.log"
  codesign --force --sign - "$dylib" 2>> "$TOP/strip.log" || die "codesign failed, see $TOP/strip.log"
  # Mesa's licence overview and the MIT text most of it is under; SPIRV-Tools is linked in.
  cp "$MESA_SRC/docs/license.rst" "$work/licenses/LICENSE.Mesa.rst"
  cp "$MESA_SRC/licenses/MIT" "$work/licenses/LICENSE.Mesa.MIT"
  # From $DEPS (see cmd_deps): with CI's cached dependencies there is no SPIRV source here.
  cp "$DEPS/licenses/LICENSE.SPIRV-Tools" "$DEPS/licenses/LICENSE.SPIRV-Headers" "$work/licenses/" \
    || die "no SPIRV licences in $DEPS/licenses; run 'deps' again"
  # Mesa's settings for single games. The driver looks for them in the prefix it was configured
  # with, which does not exist; it reads these when DRIRC_CONFIGDIR names this folder.
  cp "$MESA_SRC/src/util/00-mesa-defaults.conf" "$MESA_SRC/src/kosmickrisp/vulkan/00-kk-defaults.conf" "$work/drirc.d/" 2>/dev/null \
    || echo "note: no settings files found in this Mesa source; drirc.d is empty"
  {
    echo "KosmicKrisp, built by scripts/build-kosmickrisp.sh for arm64, macOS $MACOS_MIN and later"
    echo "Mesa $(cat "$MESA_SRC/VERSION") ${MESA_GIT%.git}/-/tree/$(git -C "$MESA_SRC" rev-parse HEAD)"
    echo "SPIRV-Tools ${MESA_SPIRV_TOOLS_GIT%.git}/tree/$MESA_SPIRV_TOOLS_COMMIT (linked in)"
    echo "SPIRV-Headers ${MESA_SPIRV_HEADERS_GIT%.git}/tree/$MESA_SPIRV_HEADERS_COMMIT"
    echo "Patches (patches/kosmickrisp):"
    if [ -s "$TOP/applied-patches.txt" ]; then sed 's/^/  /' "$TOP/applied-patches.txt"; else echo "  none"; fi
  } > "$work/SOURCES"
  check_dylib "$dylib"
  load_test "$dylib"
  # Passed: now it may be staged. A move within the build folder keeps the signature.
  mkdir -p "$(dirname "$STAGE")"
  mv "$work" "$STAGE"; rmdir "$TOP/stage-work"
  echo "staged: $STAGE/$DYLIB_NAME ($(du -h "$STAGE/$DYLIB_NAME" | cut -f1 | tr -d ' '))"

  [ -n "$RUNTIME_DIR" ] || { echo "RUNTIME_DIR is not set: not installed into a runtime"; return 0; }
  cmd_runtime
}

# Copies the staged driver into the runtime and registers it. Needs only what `install` staged.
cmd_runtime(){
  [ -n "$RUNTIME_DIR" ] || die "RUNTIME_DIR is not set: name the runtime to install into"
  log "Installing into $RUNTIME_DIR"
  [ -f "$STAGE/$DYLIB_NAME" ] || die "no staged driver in $STAGE: run 'install' (or 'all') first"
  [ -d "$RUNTIME_DIR/lib" ] || die "$RUNTIME_DIR is not a runtime (no lib folder)"
  # A fresh folder, never a copy over a signed library that may be loaded.
  rm -rf "$RUNTIME_DIR/lib/kosmickrisp"
  cp -R "$STAGE" "$RUNTIME_DIR/lib/kosmickrisp"
  check_dylib "$RUNTIME_DIR/lib/kosmickrisp/$DYLIB_NAME"
  if [ -f "$RUNTIME_DIR/runtime.json" ]; then
    register_in_runtime_json "$RUNTIME_DIR/runtime.json" "$RUNTIME_DIR/lib/kosmickrisp/$DYLIB_NAME"
    echo "runtime.json: vulkan-kosmickrisp ($(python3 -c 'import json,sys; e=json.load(open(sys.argv[1]))["graphics"]["vulkan-kosmickrisp"]; print("takes MetalFX requests" if e.get("metalfx") else "no MetalFX requests")' "$RUNTIME_DIR/runtime.json"))"
  else
    echo "no runtime.json in $RUNTIME_DIR: not registered"
  fi
  echo "installed: $RUNTIME_DIR/lib/kosmickrisp"
}

mkdir -p "$TOP"
case "${1:-all}" in
  deps) cmd_deps ;;
  fetch) cmd_fetch ;;
  apply) cmd_apply ;;
  configure) cmd_configure ;;
  build) cmd_build ;;
  install) cmd_install ;;
  runtime) cmd_runtime ;;
  loadtest) [ -f "${2:-}" ] || die "usage: $0 loadtest <libvulkan_kosmickrisp.dylib>"; load_test "$2" ;;
  host) check_host; echo "this Mac can build KosmicKrisp (macOS $(sw_vers -productVersion), LLVM $LLVM_VERSION)" ;;
  clean) rm -rf "$TOP" "$OUT" "$MESA_SRC"; echo "removed $TOP, $OUT and $MESA_SRC (the dependencies stay: $DEPS)" ;;
  all) deps_if_needed; cmd_fetch; cmd_apply; cmd_configure; cmd_build; cmd_install ;;
  *) die "unknown step '$1' (expected: deps, fetch, apply, configure, build, install, runtime, loadtest, host, clean, all)" ;;
esac
