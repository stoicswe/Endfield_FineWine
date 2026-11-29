#!/bin/bash
# Builds FineWine's dialog answerer (runtime-extras/dialog-answerer) into a runtime:
#   <runtime>/lib/finewine/dialog-answerer/<arch>-windows/finewine-dialog-answerer.exe
# for aarch64 (what the app starts: it runs without the x64 emulator), x86_64 and i386, and
# its licence notice beside them. The app starts it beside the games GameFixes lists
# (startupDialogExecutables) to answer their start-up questions. Needs the llvm-mingw
# compiler that scripts/build-fex.sh downloads; without it the answerer is left out and the
# questions wait for a click as before. Linked with -s: a released runtime carries no debug
# information.
#
#   scripts/build-dialog-answerer.sh <runtime folder>
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:?usage: build-dialog-answerer.sh <runtime folder>}"
MINGW="$REPO/build/llvm-mingw/bin"
SRC="$REPO/runtime-extras/dialog-answerer"
if [ ! -x "$MINGW/aarch64-w64-mingw32-clang" ]; then
  echo "dialog answerer skipped: no llvm-mingw in build/ (scripts/build-fex.sh toolchain)"
  exit 0
fi
DEST="$OUT/lib/finewine/dialog-answerer"
for pair in aarch64:aarch64 x86_64:x86_64 i686:i386; do
  cc="${pair%%:*}" arch="${pair##*:}"
  mkdir -p "$DEST/$arch-windows"
  "$MINGW/$cc-w64-mingw32-clang" -O2 -s -municode -mwindows -Wall -Wextra \
    -o "$DEST/$arch-windows/finewine-dialog-answerer.exe" "$SRC/dialog-answerer.c" -luser32 -lshell32
done
cp "$SRC/LICENSE.txt" "$DEST/LICENSE.txt"
echo "dialog answerer: $DEST"
