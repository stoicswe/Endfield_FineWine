#!/usr/bin/env bash
# build-mtld3d.sh — mtld3d, Direct3D 9 straight to Metal, for the FineWine runtime.
#
# Direct3D 9 and older can reach Metal three ways in a FineWine runtime: WineD3D on Apple's
# OpenGL (the default), DXVK on MoltenVK (build-dxvk.sh), or mtld3d, which translates
# Direct3D 9 to Metal itself with no Vulkan or OpenGL in between. Siliconium measured 150 to
# 160 frames a second with it in the classic Call of Duty games.
#
# mtld3d (github.com/athei/mtld3d, Zlib licence) comes from two places. Its PE side (d3d9.dll
# and mtld3d.dll, for 64-bit and 32-bit programs) is the project's own release archive, as it
# is, pinned in finewine-sources.lock by version and checksum: building it needs Microsoft's
# MSVC runtime and Windows SDK (fetched by xwin into /opt/xwin with sudo, under Microsoft's
# licence), which the FineWine build does not use. Its Mac side, mtld3d.so, is built here from
# the source of that release (the commit its tag points at, MTLD3D_COMMIT) with patches/mtld3d
# applied: a 32-bit program's memory is a 4 GB window high in the address space in a FineWine
# runtime (runtime patch 0043), and the release's mtld3d.so took the 32-bit addresses it is
# handed as they are, without the window's base, so a 32-bit program hung in its first call
# (tested 2026-11-28). patches/mtld3d/0001 gives them the base. The build needs only Rust
# (Homebrew's rustc and cargo, at least MTLD3D_RUSTC_MIN) and the crates unix/Cargo.lock pins,
# which cargo fetches from crates.io; no MSVC and no xwin. It is built for an ARM64 Wine that
# runs x64 code through FEX, the same kind of Wine as FineWine's, and for macOS 26 and later.
#
# Installed into the runtime as
#     lib/mtld3d/aarch64-windows/d3d9.dll   for 64-bit programs (an ARM64X image)
#     lib/mtld3d/i386-windows/d3d9.dll      for 32-bit programs, only with a built .so
#     lib/wine/aarch64-windows/mtld3d.dll   what d3d9.dll calls; with Wine's own libraries, so
#     lib/wine/i386-windows/mtld3d.dll      that every prefix gets the marker Wine needs to
#                                           load it (see cmd_install)
#     lib/wine/aarch64-unix/mtld3d.so       the Mac side, which talks to Metal: the one built
#                                           here, which serves 64-bit and 32-bit processes
#                                           alike, or the release's without one
# Without a built mtld3d.so, or with one built from another tag, commit or patch set (it says
# which in build/mtld3d-built/BUILT-FROM; the PE and Mac sides only work with their own
# version), the release's is installed and no i386-windows, so a 32-bit program's Direct3D 9
# goes on to DXVK or WineD3D as before.
# The DLLs are already marked as Wine builtins, so putting lib/mtld3d on WINEDLLPATH is all
# it takes for a program, and runtime.json gets an "mtld3d-d3d9" entry, which is how the app knows the
# runtime has it.
#
# Usage:  scripts/build-mtld3d.sh [all]     fetch -> build -> install
#         scripts/build-mtld3d.sh <step>    fetch | build | install | clean
#   fetch    the release archive
#   build    the source at MTLD3D_COMMIT in build/mtld3d-src (its tag fetched with git when the
#            clone lacks it, from MTLD3D_GIT in the lock), patches/mtld3d, mtld3d.so into
#            build/mtld3d-built
#   install  into the packaged runtime
# Needs:  a packaged runtime to install into (run it after scripts/build-finewine-runtime.sh,
#         which replaces build/finewine-runtime; build-finewine.sh does not call it yet);
#         for 'build' rustc and cargo of at least MTLD3D_RUSTC_MIN and network access to
#         github.com and crates.io (cargo keeps the crates in ~/.cargo afterwards).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO/scripts/lib/sources-lock.sh"; lock_load   # MTLD3D_*
BUILD_DIR="${BUILD_DIR:-$REPO/build}"
RUNTIME_DIR="${RUNTIME_DIR:-$BUILD_DIR/finewine-runtime}"
TOP="$BUILD_DIR/mtld3d-release"
ARCHIVE="$TOP/mtld3d-$MTLD3D_VERSION.tar.xz"
URL="https://github.com/athei/mtld3d/releases/download/$MTLD3D_VERSION/mtld3d.tar.xz"
UNPACKED="$TOP/$MTLD3D_VERSION"
SRC="$BUILD_DIR/mtld3d-src"
MTLD3D_GIT="${MTLD3D_GIT:-https://github.com/athei/mtld3d.git}"   # also in the lock
UNIX_TARGET=aarch64-apple-darwin
# The release's own profile: `PROD=1 make` builds `production` with NDEBUG for the C and C++
# that build scripts compile (mtld3d's Makefile).
CARGO_PROFILE=production
BUILT="$BUILD_DIR/mtld3d-built"
BUILT_SO="$BUILT/aarch64-unix/mtld3d.so"

log(){ printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die(){ echo "ERROR: $*" >&2; exit 1; }

cmd_fetch(){
  log "mtld3d $MTLD3D_VERSION, the project's release archive"
  mkdir -p "$TOP"
  if [ ! -f "$ARCHIVE" ]; then
    curl -fsSL -o "$ARCHIVE.part" "$URL" || die "download failed: $URL"
    mv "$ARCHIVE.part" "$ARCHIVE"
  fi
  local got; got="$(shasum -a 256 "$ARCHIVE" | cut -d' ' -f1)"
  [ "$got" = "$MTLD3D_SHA256" ] || lock_fail "$ARCHIVE has checksum $got, but finewine-sources.lock pins $MTLD3D_SHA256"
  rm -rf "$UNPACKED"; mkdir -p "$UNPACKED"
  tar -xf "$ARCHIVE" -C "$UNPACKED"
  local f
  for f in wine/aarch64-windows/d3d9.dll wine/aarch64-windows/mtld3d.dll wine/aarch64-unix/mtld3d.so LICENSE; do
    [ -f "$UNPACKED/$f" ] || die "the release archive has no $f"
  done
  echo "unpacked: $UNPACKED"
}

# The source at the pinned tag, fetched by name (mtld3d.so names its build by `git describe`)
# whenever the clone does not have it yet (a first build, a new tag in the lock, a fetch that
# was cut off), and its commit checked against the lock. Sets SRC_COMMIT.
fetch_source(){
  [ -d "$SRC/.git" ] || { mkdir -p "$SRC"; git init -q "$SRC"; }
  if ! git -C "$SRC" rev-parse -q --verify "refs/tags/$MTLD3D_VERSION^{commit}" >/dev/null 2>&1; then
    log "Fetching the mtld3d source ($MTLD3D_VERSION) from $MTLD3D_GIT"
    git -C "$SRC" fetch -q --depth 1 "$MTLD3D_GIT" "+refs/tags/$MTLD3D_VERSION:refs/tags/$MTLD3D_VERSION" \
      || die "could not fetch $MTLD3D_VERSION from $MTLD3D_GIT"
  fi
  SRC_COMMIT="$(git -C "$SRC" rev-parse -q --verify "refs/tags/$MTLD3D_VERSION^{commit}" 2>/dev/null)" \
    || die "$SRC has no tag $MTLD3D_VERSION after fetching it from $MTLD3D_GIT"
  lock_check "mtld3d $MTLD3D_VERSION" "$SRC_COMMIT" "$MTLD3D_COMMIT"
  # Back to the tag's commit (the pinned one, or with FINEWINE_UNLOCKED=1 whatever the tag is)
  # with nothing of an earlier build's patches; cargo's output (unix/target, ignored by the
  # project) stays, so a rebuild is incremental.
  git -C "$SRC" checkout -q -f --detach "$SRC_COMMIT"
  git -C "$SRC" clean -q -f -d
}

# One line naming the patch set: its files and a checksum of their contents, so that 'install'
# can tell a mtld3d.so built from other patches.
patch_set(){
  local f names="" sums=""
  for f in "$REPO"/patches/mtld3d/*.patch; do
    [ -f "$f" ] || continue
    names="$names ${f##*/}"
  done
  sums="$(cd "$REPO/patches/mtld3d" 2>/dev/null && cat ./*.patch 2>/dev/null | shasum -a 256 | cut -d' ' -f1)"
  printf '%s (sha256 %s)' "${names# }" "$sums"
}

check_rust(){
  command -v cargo >/dev/null && command -v rustc >/dev/null \
    || die "no rustc/cargo: install them with 'brew install rust'"
  local got; got="$(rustc --version | awk '{print $2}')"
  if [ "$(printf '%s\n%s\n' "$MTLD3D_RUSTC_MIN" "$got" | sort -V | head -1)" != "$MTLD3D_RUSTC_MIN" ]; then
    lock_fail "rustc is $got; finewine-sources.lock asks for $MTLD3D_RUSTC_MIN or newer to build mtld3d"
  fi
  echo "rustc $got"
}

cmd_build(){
  log "Building mtld3d.so ($MTLD3D_VERSION + patches/mtld3d) for $UNIX_TARGET"
  check_rust
  # A build that fails must not leave an earlier mtld3d.so for 'install' to pick up.
  rm -rf "$BUILT"
  fetch_source
  local f n=0
  for f in "$REPO"/patches/mtld3d/*.patch; do
    [ -f "$f" ] || continue
    git -C "$SRC" apply "$f" || die "patch failed: $f"
    n=$((n+1))
  done
  echo "applied $n patches"
  # mtld3d's `unix-arm64` make target, without rustup's `+stable`: the toolchain on PATH.
  # The deployment target is set here, not left to unix/.cargo/config.toml (15.0 in the
  # release), which a runner's own MACOSX_DEPLOYMENT_TARGET overrides: FineWine's runtime runs
  # on macOS 26 and later, and check-runtime-compat.sh holds every file to that.
  ( cd "$SRC/unix" && MACOSX_DEPLOYMENT_TARGET=26.0 CFLAGS=-DNDEBUG CXXFLAGS=-DNDEBUG \
      cargo rustc --locked --profile "$CARGO_PROFILE" --target "$UNIX_TARGET" \
        -p mtld3d-unix --crate-type cdylib -- -C link-arg=-Wl,-install_name,@rpath/mtld3d.so ) \
    > "$BUILD_DIR/mtld3d-build.log" 2>&1 || die "cargo build failed, see $BUILD_DIR/mtld3d-build.log"
  local out="$SRC/unix/target/$UNIX_TARGET/$CARGO_PROFILE/libmtld3d_unix.dylib"
  [ -f "$out" ] || die "the build made no $out"
  nm -gU "$out" | grep -q ' ___wine_unix_call_wow64_funcs$' || die "$out exports no __wine_unix_call_wow64_funcs"
  mkdir -p "$BUILT/aarch64-unix"
  cp "$out" "$BUILT_SO"
  # What it was built from, for 'install' to check: the release tag, its commit, the patches.
  printf '%s %s\n%s\n' "$MTLD3D_VERSION" "$SRC_COMMIT" "$(patch_set)" > "$BUILT/BUILT-FROM"
  printf 'mtld3d.so built from commit %s (%s) of github.com/athei/mtld3d\nwith FineWine patches/mtld3d: %s, %s.\n' \
    "$SRC_COMMIT" "$MTLD3D_VERSION" "$(patch_set)" "$(rustc --version)" > "$BUILT/SOURCE"
  echo "built: $BUILT_SO"
}

# Whether build/mtld3d-built holds a mtld3d.so of this release and these patches. The PE side
# and the Mac side talk in layouts of their own version, so the release's DLLs go only with a
# mtld3d.so built from the same tag.
built_so_matches(){
  [ -f "$BUILT_SO" ] && [ -f "$BUILT/BUILT-FROM" ] || return 1
  local version commit patches
  { read -r version commit; read -r patches; } < "$BUILT/BUILT-FROM"
  if [ "$version" != "$MTLD3D_VERSION" ]; then
    echo "WARNING: $BUILT_SO was built from mtld3d $version, not $MTLD3D_VERSION: run 'build' again" >&2
    return 1
  fi
  case "$commit" in
    "$MTLD3D_COMMIT"*) ;;
    *) if [ "${FINEWINE_UNLOCKED:-0}" != "1" ]; then
         echo "WARNING: $BUILT_SO was built from commit $commit, but finewine-sources.lock pins $MTLD3D_COMMIT: run 'build' again" >&2
         return 1
       fi ;;
  esac
  if [ "$patches" != "$(patch_set)" ]; then
    echo "WARNING: $BUILT_SO was built with other patches ($patches): run 'build' again" >&2
    return 1
  fi
}

cmd_install(){
  log "Installing into $RUNTIME_DIR"
  [ -f "$RUNTIME_DIR/runtime.json" ] || die "no packaged runtime at $RUNTIME_DIR: run scripts/build-finewine-runtime.sh"
  [ -f "$UNPACKED/wine/aarch64-unix/mtld3d.so" ] || die "run 'fetch' first"
  local built=0
  if built_so_matches; then built=1
  elif [ -f "$BUILT_SO" ]; then echo "WARNING: installing the release's mtld3d.so, for 64-bit programs only" >&2
  fi
  rm -rf "$RUNTIME_DIR/lib/mtld3d"
  local dir dirs="aarch64-windows aarch64-unix"
  [ "$built" = 1 ] && dirs="aarch64-windows i386-windows"
  for dir in $dirs; do
    [ -d "$UNPACKED/wine/$dir" ] || die "the release archive has no wine/$dir"
    mkdir -p "$RUNTIME_DIR/lib/mtld3d/$dir"
    cp "$UNPACKED/wine/$dir/"* "$RUNTIME_DIR/lib/mtld3d/$dir/"
  done
  cp "$UNPACKED/LICENSE" "$RUNTIME_DIR/lib/mtld3d/LICENSE"
  cp "$UNPACKED/mtld3d.conf" "$RUNTIME_DIR/lib/mtld3d/mtld3d.conf.sample" 2>/dev/null || true
  printf 'mtld3d %s, the release archive %s (sha256 %s),\nbuilt by its project from commit %s of github.com/athei/mtld3d.\n' \
    "$MTLD3D_VERSION" "$URL" "$MTLD3D_SHA256" "$MTLD3D_COMMIT" > "$RUNTIME_DIR/lib/mtld3d/SOURCE"
  local programs="64-bit programs"
  if [ "$built" = 1 ]; then
    # The same .so serves 64-bit and 32-bit (WoW64) processes. It goes into a fresh folder
    # (lib/mtld3d was removed above), never over a signed Mach-O that is already there.
    mkdir -p "$RUNTIME_DIR/lib/mtld3d/aarch64-unix"
    cp "$BUILT_SO" "$RUNTIME_DIR/lib/mtld3d/aarch64-unix/mtld3d.so"
    { echo "Except aarch64-unix/mtld3d.so:"; cat "$BUILT/SOURCE"; } >> "$RUNTIME_DIR/lib/mtld3d/SOURCE"
    programs="64-bit and 32-bit programs"
  fi
  # mtld3d.dll and mtld3d.so go with Wine's own libraries; only d3d9.dll stays in lib/mtld3d,
  # which the prefix setting puts on WINEDLLPATH. Wine loads a library that d3d9.dll imports
  # only if the prefix has a marker for it in system32 (or syswow64), and wineboot makes the
  # markers for what is in lib/wine when it sets a prefix up and when it updates one, which it
  # does by itself after the runtime changed. From lib/mtld3d alone a prefix made before had
  # no marker, and mtld3d's d3d9.dll failed to load ("mtld3d.dll not found"). Like DXMT's
  # winemetal, they are inert unless mtld3d's d3d9.dll is chosen.
  rm -f "$RUNTIME_DIR/lib/wine/aarch64-windows/mtld3d.dll" "$RUNTIME_DIR/lib/wine/i386-windows/mtld3d.dll" \
        "$RUNTIME_DIR/lib/wine/aarch64-unix/mtld3d.so"
  for dir in aarch64-windows i386-windows; do
    [ -f "$RUNTIME_DIR/lib/mtld3d/$dir/mtld3d.dll" ] || continue
    mv "$RUNTIME_DIR/lib/mtld3d/$dir/mtld3d.dll" "$RUNTIME_DIR/lib/wine/$dir/mtld3d.dll"
  done
  mv "$RUNTIME_DIR/lib/mtld3d/aarch64-unix/mtld3d.so" "$RUNTIME_DIR/lib/wine/aarch64-unix/mtld3d.so"
  rmdir "$RUNTIME_DIR/lib/mtld3d/aarch64-unix"
  # The release's DLLs can carry DWARF debug sections, and this runs after the
  # runtime's own strip pass, so the archive step refused them. Strip them here, like Wine's.
  local strip f
  strip="$(brew --prefix llvm 2>/dev/null)/bin/llvm-strip" || true
  [ -x "$strip" ] || strip="$(command -v llvm-strip || true)"
  [ -n "$strip" ] || die "no llvm-strip: install it with 'brew install llvm'"
  for f in "$RUNTIME_DIR"/lib/mtld3d/*-windows/*.dll \
           "$RUNTIME_DIR/lib/wine/aarch64-windows/mtld3d.dll" "$RUNTIME_DIR/lib/wine/i386-windows/mtld3d.dll"; do
    if [ -f "$f" ]; then "$strip" --strip-debug "$f" || die "could not strip $f"; fi
  done
  python3 - "$RUNTIME_DIR/runtime.json" <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path))
manifest.setdefault("graphics", {})["mtld3d-d3d9"] = {"dllPath": "lib/mtld3d", "overrides": {}}
json.dump(manifest, open(path, "w"), indent=2)
open(path, "a").write("\n")
PY
  echo "installed: $RUNTIME_DIR/lib/mtld3d (Direct3D 9 on Metal, $programs)"
}

case "${1:-all}" in
  fetch) cmd_fetch ;;
  build) cmd_build ;;
  install) cmd_install ;;
  clean) rm -rf "$UNPACKED" "$BUILT"; echo "removed $UNPACKED and $BUILT (the source in $SRC is kept)" ;;
  all) cmd_fetch; cmd_build; cmd_install ;;
  *) die "unknown step '$1' (expected: fetch, build, install, clean, all)" ;;
esac
