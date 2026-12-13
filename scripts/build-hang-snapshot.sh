#!/bin/bash
# Builds FineWine's hang snapshot (runtime-extras/hang-snapshot) into a runtime:
#   <runtime>/lib/finewine/hang-snapshot/x86_64-windows/finewine-hang-snapshot.exe
# It names where the threads of a frozen Windows program are (x64 registers and return
# addresses, mapped to modules), which macOS's `sample` cannot do for code run by FEX.
# scripts/capture-hang.sh runs it. x64 only: under FEX it reads the x64 registers of the
# emulated threads, which is what is wanted. Needs the llvm-mingw compiler that
# scripts/build-fex.sh downloads; without it the tool is left out. Linked with -s.
#
#   scripts/build-hang-snapshot.sh <runtime folder>
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:?usage: build-hang-snapshot.sh <runtime folder>}"
MINGW="$REPO/build/llvm-mingw/bin"
SRC="$REPO/runtime-extras/hang-snapshot"
if [ ! -x "$MINGW/x86_64-w64-mingw32-clang" ]; then
  echo "hang snapshot skipped: no llvm-mingw in build/ (scripts/build-fex.sh toolchain)"
  exit 0
fi
DEST="$OUT/lib/finewine/hang-snapshot/x86_64-windows"
mkdir -p "$DEST"
"$MINGW/x86_64-w64-mingw32-clang" -O2 -s -municode -Wall \
  -o "$DEST/finewine-hang-snapshot.exe" "$SRC/hang-snapshot.c"
echo "hang snapshot: $DEST"
