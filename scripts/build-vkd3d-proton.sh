#!/usr/bin/env bash
# build-vkd3d-proton.sh — vkd3d-proton (Direct3D 12 on Vulkan) for the FineWine runtime.
#
# A FineWine runtime has two Direct3D 12 backends. Wine's own vkd3d is the default and runs on
# MoltenVK. vkd3d-proton is the second one, for prefixes that use KosmicKrisp as their Vulkan
# driver: it has Shader Model 6.x, resource binding tier 3 and the rest of what newer games ask
# for, and it needs a Vulkan driver with more than MoltenVK offers
# (docs/project-information/37-kosmickrisp-and-vkd3d-proton.md).
#
#   source     vkd3d-proton at the pinned commit (VKD3D_PROTON_COMMIT in finewine-sources.lock),
#              with its submodules (dxil-spirv with dxbc-spirv, SPIRV-Cross and SPIRV-Tools, and
#              the Khronos headers, all pinned by that commit) and patches/vkd3d-proton applied.
#   build      as ARM64X, with vkd3d-proton's own build-arm64x.txt as it is: one d3d12.dll and
#              one d3d12core.dll that ARM64 programs and x64 programs under FEX both load, so
#              the shader translation runs as ARM64 code and not under the emulator. Its tests
#              and demos are not built. There is no 32-bit build: 32-bit programs keep Wine's
#              vkd3d.
#   output     build/vkd3d-proton-out/aarch64-windows/{d3d12,d3d12core}.dll and licenses, and,
#              with `install`, in the runtime:
#                lib/vkd3d-proton/aarch64-windows/d3d12.dll
#                lib/vkd3d-proton/aarch64-windows/d3d12core.dll
#                lib/vkd3d-proton/licenses/
#              both DLLs marked as Wine builtins, so that putting lib/vkd3d-proton at the front
#              of WINEDLLPATH is all it takes for a prefix to use them (Wine has a d3d12.dll and
#              a d3d12core.dll of its own, so every prefix already has the two names), plus a
#              "vkd3d-proton-d3d12" entry in runtime.json, which is how the app knows the
#              runtime has it.
#
# Usage:  scripts/build-vkd3d-proton.sh [all]     fetch -> apply -> build -> install
#         scripts/build-vkd3d-proton.sh <step>    fetch | apply | build | install | clean
# Needs:  meson, ninja and glslang (brew install meson ninja glslang), the llvm-mingw from
#         scripts/build-fex.sh toolchain, a Wine build tree (for winebuild, `install` only), and
#         a packaged runtime to install into.
# Env:    BUILD_DIR (default ./build), RUNTIME_DIR (default build/finewine-runtime), WINE_OBJ
#         (default build/finewine-runtime-build), VKD3D_PROTON_COMMIT, VKD3D_PROTON_GIT.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO/scripts/lib/sources-lock.sh"; lock_load   # VKD3D_PROTON_GIT, VKD3D_PROTON_COMMIT
BUILD_DIR="${BUILD_DIR:-$REPO/build}"
RUNTIME_DIR="${RUNTIME_DIR:-$BUILD_DIR/finewine-runtime}"
WINE_OBJ="${WINE_OBJ:-$BUILD_DIR/finewine-runtime-build}"
MINGW="${MINGW:-$BUILD_DIR/llvm-mingw}"
SRC="$BUILD_DIR/vkd3d-proton-src"
OBJ="$BUILD_DIR/vkd3d-proton-build"
STAGE="$BUILD_DIR/vkd3d-proton-out"

log(){ printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die(){ echo "ERROR: $*" >&2; exit 1; }

cmd_fetch(){
  log "Fetching vkd3d-proton ($VKD3D_PROTON_COMMIT)"
  mkdir -p "$BUILD_DIR"
  rm -rf "$SRC"; git init -q "$SRC"
  git -C "$SRC" fetch -q --depth 1 "$VKD3D_PROTON_GIT" "$VKD3D_PROTON_COMMIT" 2>/dev/null \
    || git -C "$SRC" fetch -q "$VKD3D_PROTON_GIT" || die "could not fetch $VKD3D_PROTON_GIT"
  git -C "$SRC" checkout -q "$VKD3D_PROTON_COMMIT" 2>/dev/null || git -C "$SRC" checkout -q FETCH_HEAD
  lock_check vkd3d-proton "$(git -C "$SRC" rev-parse HEAD)" "$VKD3D_PROTON_COMMIT"
  git -C "$SRC" submodule update --init --recursive --depth 1 > "$BUILD_DIR/vkd3d-proton-fetch.log" 2>&1 \
    || die "could not fetch the submodules, see $BUILD_DIR/vkd3d-proton-fetch.log"
  # A submodule that is missing or at another commit than the pinned one shows with a mark in
  # the first column.
  if git -C "$SRC" submodule status --recursive | grep -q '^[-+U]'; then
    git -C "$SRC" submodule status --recursive >&2
    die "a submodule is not at the commit vkd3d-proton pins"
  fi
  echo "source: $SRC ($(git -C "$SRC" log -1 --format=%h), $(git -C "$SRC" submodule status --recursive | wc -l | tr -d ' ') submodules)"
}

cmd_apply(){
  log "Applying patches/vkd3d-proton"
  [ -d "$SRC/.git" ] || die "run 'fetch' first"
  local f n=0
  for f in "$REPO"/patches/vkd3d-proton/*.patch; do
    [ -f "$f" ] || continue
    git -C "$SRC" apply "$f" || die "patch failed: $f"
    n=$((n+1))
  done
  echo "applied $n patches"
}

# Stops unless the DLL is ARM64X: llvm-readobj then shows it as COFF-ARM64X with a second,
# ARM64EC view of the same file (its "HybridObject"), and the given function has to be exported
# in both views.
check_arm64x(){   # <dll> <an export it must have>
  local dll="$1" sym="$2" out
  out="$("$MINGW/bin/llvm-readobj" --file-headers --coff-exports "$dll" 2>/dev/null)" \
    || die "llvm-readobj cannot read $dll"
  echo "$out" | grep -q '^Format: COFF-ARM64X$' || die "$dll is not an ARM64X image"
  echo "$out" | grep -q 'Format: COFF-ARM64EC$' || die "$dll has no ARM64EC view"
  [ "$(echo "$out" | grep -c "Name: $sym\$")" = 2 ] || die "$dll does not export $sym for both ARM64 and ARM64EC"
}

# Thread-local variables without the x18 register. LLVM reads a Windows-on-ARM thread_local
# through x18 (the TEB), but macOS zeroes x18, so every such read faults and Wine emulates it
# (runtime patch 0005): dxil-spirv's per-thread allocator does that on every allocation, and
# shader translation spent most of its time in the signal handler (DS2, PRAGMATA: 5 pipeline
# threads at ~90% in _sigtramp). With -femulated-tls the compiler calls __emutls_get_address
# (compiler-rt, TlsGetValue underneath), which reads the TEB without x18. Linked by hand:
# lld does not find the ARM64EC member of the ARM64X compiler-rt archive, `llvm-ar p` picks the
# wrong one of the two emutls.c.obj, and ARM64EC code calls the plain __emutls_get_address that
# the EC object only defines as "#__emutls_get_address" (a stub gives it the plain name).
emutls_cross_file(){   # prints the path of a meson cross file adding emulated TLS
  local dir="$BUILD_DIR/vkd3d-proton-emutls" rt
  rt="$(ls "$MINGW"/lib/clang/*/lib/windows/libclang_rt.builtins-aarch64.a 2>/dev/null | head -1)"
  [ -f "$rt" ] || die "no libclang_rt.builtins-aarch64.a in $MINGW"
  rm -rf "$dir"; mkdir -p "$dir"
  python3 - "$rt" "$dir" <<'PY' || die "could not take emutls out of $rt"
import sys
# Takes both emutls.c.obj members (ARM64 and ARM64EC) out of the archive by their full names.
path, out = sys.argv[1], sys.argv[2]
data = open(path, 'rb').read()
assert data[:8] == b'!<arch>\n'
want = {b'emutls.c.obj': 'emutls-arm64.obj', b'obj.arm64ec/emutls.c.obj': 'emutls-arm64ec.obj'}
i, longnames = 8, b''
while i + 60 <= len(data):
    head = data[i:i+60]; name = head[:16].rstrip(); size = int(head[48:58]); body = data[i+60:i+60+size]
    if name == b'//':
        longnames = body
    else:
        if name.startswith(b'/') and name[1:].isdigit():
            o = int(name[1:])
            e = min(x for x in (longnames.find(b'\n', o), longnames.find(b'\0', o), len(longnames)) if x >= 0)
            name = longnames[o:e]
        name = name.rstrip(b'/')
        if name in want:
            open(out + '/' + want.pop(name), 'wb').write(body)
    i += 60 + size + (size & 1)
sys.exit('missing: ' + ', '.join(n.decode() for n in want) if want else 0)
PY
  cat > "$dir/emutls-ec-name.S" <<'ASM'
    .text
    .globl __emutls_get_address
    .p2align 2
__emutls_get_address:
    b "#__emutls_get_address"
ASM
  "$MINGW/bin/arm64ec-w64-mingw32-clang" -c "$dir/emutls-ec-name.S" -o "$dir/emutls-ec-name.obj" \
    || die "could not assemble the emutls name stub"
  local objs="'$dir/emutls-arm64.obj','$dir/emutls-arm64ec.obj','$dir/emutls-ec-name.obj'"
  cat > "$dir/emutls-cross.txt" <<EOF
[built-in options]
c_args = ['-march=armv8.2-a','-mtune=cortex-x3','-marm64x','-femulated-tls']
cpp_args = ['-march=armv8.2-a','-mtune=cortex-x3','-marm64x','-femulated-tls']
c_link_args = ['-marm64x',$objs]
cpp_link_args = ['-marm64x',$objs]
EOF
  echo "$dir/emutls-cross.txt"
}

# Stops if a DLL still reads thread-local variables through x18. A few reads are left in
# libc++abi's exception globals (__cxa_get_globals), which only run when C++ throws.
check_no_x18_tls(){   # <dll> <how many reads are allowed>
  local n
  n="$("$MINGW/bin/llvm-objdump" -d "$1" | grep -c '\[x18' || true)"
  [ "$n" -le "$2" ] || die "$1 reads x18 in $n places (at most $2 expected): emulated TLS is not in effect"
  echo "$(basename "$1"): $n x18 reads"
}

cmd_build(){
  log "Building vkd3d-proton for ARM64X"
  [ -d "$SRC/.git" ] || die "run 'fetch' first"
  [ -x "$MINGW/bin/arm64ec-w64-mingw32-gcc" ] || die "no llvm-mingw: run scripts/build-fex.sh toolchain"
  command -v meson >/dev/null || die "meson is not installed (brew install meson)"
  command -v ninja >/dev/null || die "ninja is not installed (brew install ninja)"
  command -v glslang >/dev/null || command -v glslangValidator >/dev/null || die "glslang is not installed (brew install glslang)"
  # vkd3d-proton takes a bare 'widl' before the one its cross file names, and a widl that is not
  # llvm-mingw's writes headers for another set of Windows headers.
  if command -v widl >/dev/null; then die "a 'widl' is on PATH ($(command -v widl)); take it off PATH for this build"; fi
  # At the end of PATH: the cross file names every tool it needs with its arm64ec- prefix, and
  # llvm-mingw's bare clang must not stand in for the Mac's own.
  export PATH="$PATH:$MINGW/bin"
  rm -rf "$OBJ"
  local emutls; emutls="$(emutls_cross_file)"
  # Changed cross-file arguments need a new build folder: `meson --reconfigure` keeps the old.
  ( cd "$SRC" && meson setup --cross-file "$SRC/build-arm64x.txt" --cross-file "$emutls" --buildtype release \
      -Denable_tests=false -Denable_extras=false "$OBJ" ) \
    > "$BUILD_DIR/vkd3d-proton-setup.log" 2>&1 || die "meson setup failed, see $BUILD_DIR/vkd3d-proton-setup.log"
  ninja -C "$OBJ" libs/d3d12/d3d12.dll libs/d3d12core/d3d12core.dll \
    > "$BUILD_DIR/vkd3d-proton-compile.log" 2>&1 || die "build failed, see $BUILD_DIR/vkd3d-proton-compile.log"
  check_arm64x "$OBJ/libs/d3d12/d3d12.dll" D3D12CreateDevice
  check_arm64x "$OBJ/libs/d3d12core/d3d12core.dll" D3D12GetInterface
  check_no_x18_tls "$OBJ/libs/d3d12/d3d12.dll" 0
  check_no_x18_tls "$OBJ/libs/d3d12core/d3d12core.dll" 8

  # Staged without the debug information; the copies in the build folder keep theirs.
  rm -rf "$STAGE/aarch64-windows" "$STAGE/licenses"
  mkdir -p "$STAGE/aarch64-windows" "$STAGE/licenses"
  local dll
  for dll in d3d12 d3d12core; do
    cp "$OBJ/libs/$dll/$dll.dll" "$STAGE/aarch64-windows/$dll.dll"
    "$MINGW/bin/llvm-strip" --strip-debug "$STAGE/aarch64-windows/$dll.dll"
    check_arm64x "$STAGE/aarch64-windows/$dll.dll" "$( [ $dll = d3d12 ] && echo D3D12CreateDevice || echo D3D12GetInterface )"
  done
  # vkd3d-proton itself is LGPL 2.1; what it is linked with has licences of its own.
  local dx="$SRC/subprojects/dxil-spirv"
  cp "$SRC/LICENSE" "$STAGE/licenses/vkd3d-proton-LICENSE"
  cp "$SRC/COPYING" "$STAGE/licenses/vkd3d-proton-COPYING"
  cp "$SRC/AUTHORS" "$STAGE/licenses/vkd3d-proton-AUTHORS"
  cp "$dx/LICENSE.MIT" "$STAGE/licenses/dxil-spirv-LICENSE.MIT"
  cp "$dx/subprojects/dxbc-spirv/LICENSE" "$STAGE/licenses/dxbc-spirv-LICENSE"
  cp "$dx/third_party/SPIRV-Cross/LICENSE" "$STAGE/licenses/SPIRV-Cross-LICENSE"
  cp "$dx/third_party/SPIRV-Tools/LICENSE" "$STAGE/licenses/SPIRV-Tools-LICENSE"
  cp "$SRC/khronos/SPIRV-Headers/LICENSE" "$STAGE/licenses/SPIRV-Headers-LICENSE"
  cp "$SRC/khronos/Vulkan-Headers/LICENSE.md" "$STAGE/licenses/Vulkan-Headers-LICENSE.md"
  {
    echo "vkd3d-proton $(git -C "$SRC" rev-parse HEAD)"
    echo "from $VKD3D_PROTON_GIT, with FineWine's patches (patches/vkd3d-proton):"
    local f; for f in "$REPO"/patches/vkd3d-proton/*.patch; do [ -f "$f" ] && echo "  $(basename "$f")"; done
  } > "$STAGE/licenses/SOURCE.txt"
  echo "built: $STAGE/aarch64-windows/{d3d12.dll,d3d12core.dll} (ARM64X)"
}

cmd_install(){
  log "Installing into $RUNTIME_DIR"
  [ -f "$RUNTIME_DIR/runtime.json" ] || die "no packaged runtime at $RUNTIME_DIR: run scripts/build-finewine-runtime.sh"
  [ -f "$STAGE/aarch64-windows/d3d12.dll" ] && [ -f "$STAGE/aarch64-windows/d3d12core.dll" ] || die "run 'build' first"
  local winebuild="$WINE_OBJ/tools/winebuild/winebuild"
  [ -x "$winebuild" ] || die "no winebuild in $WINE_OBJ: run scripts/build-finewine-runtime.sh"
  local dest="$RUNTIME_DIR/lib/vkd3d-proton" dll
  rm -rf "$dest"
  mkdir -p "$dest/aarch64-windows"
  for dll in d3d12 d3d12core; do
    cp "$STAGE/aarch64-windows/$dll.dll" "$dest/aarch64-windows/$dll.dll"
    # Wine takes a library from WINEDLLPATH only if it is marked as one of its own.
    "$winebuild" --builtin "$dest/aarch64-windows/$dll.dll" || die "could not mark $dll.dll as a builtin"
  done
  cp -R "$STAGE/licenses" "$dest/licenses"
  python3 - "$RUNTIME_DIR/runtime.json" <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path))
manifest.setdefault("graphics", {})["vkd3d-proton-d3d12"] = {"dllPath": "lib/vkd3d-proton", "overrides": {}}
json.dump(manifest, open(path, "w"), indent=2)
open(path, "a").write("\n")
PY
  echo "installed: $dest (Direct3D 12, 64-bit programs)"
}

case "${1:-all}" in
  fetch) cmd_fetch ;;
  apply) cmd_apply ;;
  build) cmd_build ;;
  install) cmd_install ;;
  clean) rm -rf "$SRC" "$OBJ" "$STAGE"; echo "removed $SRC, $OBJ and $STAGE" ;;
  all) cmd_fetch; cmd_apply; cmd_build; cmd_install ;;
  *) die "unknown step '$1' (expected: fetch, apply, build, install, clean, all)" ;;
esac
