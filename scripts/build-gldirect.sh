#!/usr/bin/env bash
# build-gldirect.sh — GLDirect 5, OpenGL 1.x on Direct3D 9, for 32-bit OpenGL games.
#
# Old OpenGL games such as Call of Duty (2003) and United Offensive draw slowly through Apple's
# OpenGL: it waits for the GPU at each of the many small vertex-buffer updates such a game
# makes in a frame. GLDirect is an opengl32.dll that runs the game's OpenGL on Direct3D 9 (Mesa
# 6.0 inside, Direct3D 9 underneath). With DXVK's Direct3D 9 in the same process that becomes
# Vulkan and Metal. Siliconium measured Call of Duty at about 44 fps on Apple's OpenGL and about
# 150 fps through GLDirect on DXVK.
#
# The source is github.com/MrRendroc/gldirect at the commit pinned in finewine-sources.lock,
# plus patches/gldirect: Siliconium's changes (mingw port, S3TC, the effect cache, alpha test
# and fog in the shader). Siliconium built with gcc; clang needs one warning flag more and no
# source changes, so FineWine has no patch of its own here yet.
# 'fetch' clones the repository into build/gldirect-download/gldirect when there is no clone
# yet (GLDIRECT_SRC= names another one) and checks out the pinned commit; 'source' checks the
# commit again and works from a copy of it.
#
# Only a 32-bit opengl32.dll is built. GLDirect is 32-bit code, and the games it is for are too.
#
# Installed into the runtime as
#     lib/gldirect/i386-windows/opengl32.dll
#     lib/gldirect/i386-windows/gldirect.ini
#     lib/gldirect/LICENSE.txt
# It is not marked as a Wine builtin and is not meant for WINEDLLPATH: it reads gldirect.ini
# from its own folder and refuses to start from the system folder, and Wine takes a native
# opengl32 only from beside the program. The app copies both files beside the game's .exe
# and sets opengl32=n,b for that program (see docs/project-information/36-*.md).
# runtime.json gets a "gldirect" entry with no overrides, which is how the app knows the
# runtime has it (docs/finewine-runtime-format.md).
#
# Usage:  scripts/build-gldirect.sh [all]     fetch -> source -> apply -> build -> install
#         scripts/build-gldirect.sh <step>    fetch | source | apply | build | install | clean
# Needs:  git, the llvm-mingw from scripts/build-fex.sh toolchain, python3 (reads the Visual Studio
#         project files for the file lists), and a packaged runtime to install into.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO/scripts/lib/sources-lock.sh"; lock_load   # GLDIRECT_COMMIT
BUILD_DIR="${BUILD_DIR:-$REPO/build}"
RUNTIME_DIR="${RUNTIME_DIR:-$BUILD_DIR/finewine-runtime}"
MINGW="${MINGW:-$BUILD_DIR/llvm-mingw}"
GLDIRECT_SRC="${GLDIRECT_SRC:-$BUILD_DIR/gldirect-download/gldirect}"
TOP="$BUILD_DIR/gldirect"
SRC="$TOP/src"
OBJ="$TOP/obj32"
DLL="$OBJ/opengl32.dll"

log(){ printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die(){ echo "ERROR: $*" >&2; exit 1; }

cmd_fetch(){
  log "GLDirect $GLDIRECT_COMMIT from $GLDIRECT_REPO"
  if [ ! -d "$GLDIRECT_SRC/.git" ]; then
    mkdir -p "$(dirname "$GLDIRECT_SRC")"
    git clone -q "$GLDIRECT_REPO" "$GLDIRECT_SRC" || die "clone failed: $GLDIRECT_REPO"
    git -C "$GLDIRECT_SRC" -c advice.detachedHead=false checkout -q "$GLDIRECT_COMMIT" \
      || die "the clone has no commit $GLDIRECT_COMMIT"
  fi
  # A clone that was already there is left as it is; 'source' refuses it if it is elsewhere.
  echo "clone: $GLDIRECT_SRC ($(git -C "$GLDIRECT_SRC" rev-parse --short HEAD))"
}

cmd_source(){
  log "GLDirect from $GLDIRECT_SRC"
  [ -d "$GLDIRECT_SRC/.git" ] || die "no git clone at $GLDIRECT_SRC: run 'fetch' first"
  local got; got="$(git -C "$GLDIRECT_SRC" rev-parse HEAD)"
  lock_check "GLDirect ($GLDIRECT_SRC)" "$got" "$GLDIRECT_COMMIT"
  # A copy of that commit only, so that local changes in the clone do not slip in, and a
  # repository of its own, so that the patches apply with git and a second 'apply' is refused.
  rm -rf "$TOP"; mkdir -p "$SRC"
  git -C "$GLDIRECT_SRC" archive --format=tar "$got" | tar xf - -C "$SRC"
  git -C "$SRC" init -q
  git -C "$SRC" add -A
  # Without signing or hooks: the user's own git settings must not stop or prompt here. The
  # copy's commit gets the pinned commit's date, which 'build' uses for __DATE__ and __TIME__.
  local when; when="$(git -C "$GLDIRECT_SRC" log -1 --format=%cI "$got")"
  GIT_AUTHOR_DATE="$when" GIT_COMMITTER_DATE="$when" \
    git -C "$SRC" -c user.name=finewine -c user.email=finewine@localhost -c commit.gpgsign=false \
    -c core.hooksPath=/dev/null commit -qm "GLDirect $got"
  echo "source: $SRC (${got:0:7})"
}

cmd_apply(){
  log "Applying patches/gldirect"
  [ -d "$SRC" ] || die "run 'source' first"
  local f n=0
  for f in "$REPO"/patches/gldirect/*.patch; do
    git -C "$SRC" apply "$f" || die "patch failed: $f"
    n=$((n+1))
  done
  echo "applied $n patches"
}

# The C files of the Release|Win32 build in a Visual Studio project, one per line, relative
# to the source folder. These lists are what Siliconium built from too.
project_files(){   # <project file>
  python3 -I - "$1" <<'PY'
import sys, xml.etree.ElementTree as ET
ns = {"m": "http://schemas.microsoft.com/developer/msbuild/2003"}
root = ET.parse(sys.argv[1]).getroot()
for item in root.iterfind(".//m:ItemGroup/m:ClCompile", ns):
    excluded = any(e.get("Condition", "").endswith("'Release|Win32'") and (e.text or "").strip() == "true"
                   for e in item.iterfind("m:ExcludedFromBuild", ns))
    if not excluded:
        print(item.get("Include").replace("$(ProjectDir)\\", "").replace("\\", "/"))
PY
}

cmd_build(){
  log "Building GLDirect's opengl32.dll, 32-bit"
  [ -d "$SRC" ] || die "run 'source' and 'apply' first"
  local cc="$MINGW/bin/i686-w64-mingw32-clang"
  [ -x "$cc" ] || die "no llvm-mingw: run scripts/build-fex.sh toolchain"
  command -v python3 >/dev/null || die "python3 is needed to read the project files"
  rm -rf "$OBJ"; mkdir -p "$OBJ"

  # Siliconium's gcc flags, as they are. -std=gnu89 and -fcommon because this is 2004-era C
  # (implicit declarations, tentative definitions in headers); -fms-extensions for the MSVC
  # idioms; mingw_compat.h turns __try/__except into plain blocks.
  local cflags=(-O2 -msse2 -mfpmath=sse -march=pentium4 -fno-strict-aliasing -fcommon -w
    -std=gnu89 -fms-extensions -include src/mingw_compat.h
    -DWIN32 -DNDEBUG -D_WINDOWS -D_USRDLL -D_WIN32 -DMESA_MINWARN -D__WIN32__ -DNO_LICENSE -DBUILD_GL32
    -Isrc -Imesa/include -Imesa/src/mesa/main -Imesa/src/mesa/glapi -Imesa/src/mesa
    -Imesa/src/mesa/x86 -Imesa/src/mesa/math)
  # What clang needs on top: it makes passing a GLD_4D_VERTEX** where Direct3D's Lock wants a
  # void** an error (gld_dlist.c, gld_tnl_dx9.c), which gcc with -w lets by. It is harmless
  # there, so it stays a warning rather than becoming a patch.
  cflags+=(-Wno-error=incompatible-pointer-types)

  # GLDirect's renderer string carries __DATE__ and __TIME__. Taking them from the pinned
  # commit's date (see 'source') makes the same source give the same DLL; clang reads
  # SOURCE_DATE_EPOCH for both.
  local epoch; epoch="$(git -C "$SRC" log -1 --format=%ct)"
  export SOURCE_DATE_EPOCH="$epoch"

  local list="$OBJ/files.txt"
  { project_files "$SRC/gld9.vcxproj"; project_files "$SRC/MesaLib.vcxproj"; echo src/gld_prof.c; } > "$list"
  echo "$(wc -l < "$list" | tr -d ' ') files (gld9.vcxproj + MesaLib.vcxproj, Release|Win32, + src/gld_prof.c)"

  # One object per file, named after its path, so that two files with the same name do not clash.
  local f o jobs; jobs="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
  local logf="$BUILD_DIR/gldirect-compile.log"; : > "$logf"
  while IFS= read -r f; do
    [ -f "$SRC/$f" ] || die "the project lists $f, which is not in the source"
    o="$OBJ/$(printf '%s' "${f%.c}" | tr '/' '_').o"
    printf '%s\t%s\n' "$f" "$o"
  done < "$list" > "$OBJ/jobs.txt"
  # Up to one compile per CPU at a time.
  local pids=() failed=0
  while IFS=$'\t' read -r f o; do
    ( cd "$SRC" && "$cc" "${cflags[@]}" -c "$f" -o "$o" ) >> "$logf" 2>&1 &
    pids+=($!)
    if [ "${#pids[@]}" -ge "$jobs" ]; then
      wait "${pids[0]}" || failed=1; pids=("${pids[@]:1}")
    fi
  done < "$OBJ/jobs.txt"
  for o in ${pids[@]+"${pids[@]}"}; do wait "$o" || failed=1; done
  [ "$failed" = 0 ] || die "compile failed, see $logf"

  # Siliconium's link: the export list from opengl32.def with undecorated names (stdcall
  # fix-up, kill-at), and a fixed image base, because mingw's automatic one depends on the
  # output path. d3dx9_43 for the effects; d3dcompiler_43 is loaded at run time.
  local objs=(); while IFS=$'\t' read -r f o; do objs+=("$o"); done < "$OBJ/jobs.txt"
  "$cc" -shared -o "$DLL" "${objs[@]}" "$SRC/opengl32.def" \
    -static-libgcc -Wl,--enable-stdcall-fixup -Wl,--kill-at -Wl,--image-base=0x6aac0000 \
    -ld3d9 -ld3dx9_43 -ldxguid -lwinmm -lgdi32 -luser32 -ladvapi32 \
    > "$BUILD_DIR/gldirect-link.log" 2>&1 || die "link failed, see $BUILD_DIR/gldirect-link.log"
  echo "built: $DLL"
}

cmd_install(){
  log "Installing into $RUNTIME_DIR"
  [ -f "$RUNTIME_DIR/runtime.json" ] || die "no packaged runtime at $RUNTIME_DIR: run scripts/build-finewine-runtime.sh"
  [ -f "$DLL" ] || die "run 'build' first"
  local dir="$RUNTIME_DIR/lib/gldirect/i386-windows"
  rm -rf "$RUNTIME_DIR/lib/gldirect"
  mkdir -p "$dir"
  cp "$DLL" "$dir/opengl32.dll"
  "$MINGW/bin/llvm-strip" --strip-debug "$dir/opengl32.dll" 2>/dev/null || true
  # Siliconium's settings for Call of Duty, which suit any game: no splash screen, no log file
  # (GLDirect writes one beside itself by default), no wait for the display's refresh (the
  # swap chain's own present mode decides that), a full-screen game blits rather than flips,
  # and single-threaded Mesa, which is what the games were measured with. Without this file
  # GLDirect shows "GLDirect has not been configured" and the program gets no OpenGL.
  cp "$REPO/runtime-extras/gldirect/gldirect.ini" "$dir/gldirect.ini"
  cp "$REPO/runtime-extras/gldirect/LICENSE.txt" "$RUNTIME_DIR/lib/gldirect/LICENSE.txt"
  python3 - "$RUNTIME_DIR/runtime.json" <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path))
# The app reads every graphics entry as {dllPath, overrides}, and an entry without dllPath
# would make it refuse the whole file. Here dllPath is the folder the app copies
# opengl32.dll and gldirect.ini from; it is never put on WINEDLLPATH. overrides stays empty:
# opengl32=n,b belongs only to the program GLDirect is turned on for, and as a runtime-wide
# override it would send every OpenGL program in the prefix looking for a native opengl32.
manifest.setdefault("graphics", {})["gldirect"] = {"dllPath": "lib/gldirect/i386-windows", "overrides": {}}
json.dump(manifest, open(path, "w"), indent=2)
open(path, "a").write("\n")
PY
  echo "installed: $RUNTIME_DIR/lib/gldirect (OpenGL 1.x on Direct3D 9, 32-bit programs)"
}

case "${1:-all}" in
  fetch) cmd_fetch ;;
  source) cmd_source ;;
  apply) cmd_apply ;;
  build) cmd_build ;;
  install) cmd_install ;;
  clean) rm -rf "$TOP"; echo "removed $TOP" ;;
  all) cmd_fetch; cmd_source; cmd_apply; cmd_build; cmd_install ;;
  *) die "unknown step '$1' (expected: fetch, source, apply, build, install, clean, all)" ;;
esac
