#!/bin/bash
# Builds FineWine's stand-in for Paradox's dowser.exe (runtime-extras/paradox-dowser) into a runtime:
#   <runtime>/lib/finewine/paradox-dowser/aarch64-windows/finewine-paradox-dowser.exe
# ARM64: it runs without the x64 emulator. The app starts it in place of a Paradox game's
# Launcher\dowser.exe, which cannot load on macOS ARM64 (fixed below 4 GB; see the source).
# Needs the llvm-mingw compiler that scripts/build-fex.sh downloads; without it the stand-in
# is left out and those games show nothing, as before. Linked with -s: a released runtime
# carries no debug information.
#
#   scripts/build-paradox-dowser.sh <runtime folder>
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:?usage: build-paradox-dowser.sh <runtime folder>}"
MINGW="$REPO/build/llvm-mingw/bin"
SRC="$REPO/runtime-extras/paradox-dowser"
if [ ! -x "$MINGW/aarch64-w64-mingw32-clang" ]; then
  echo "Paradox dowser stand-in skipped: no llvm-mingw in build/ (scripts/build-fex.sh toolchain)"
  exit 0
fi
DEST="$OUT/lib/finewine/paradox-dowser/aarch64-windows"
mkdir -p "$DEST"
"$MINGW/aarch64-w64-mingw32-clang" -O2 -s -municode -mwindows -Wall -Wextra \
  -o "$DEST/finewine-paradox-dowser.exe" "$SRC/paradox-dowser.c" -luser32 -ladvapi32
echo "Paradox dowser stand-in: $DEST"
