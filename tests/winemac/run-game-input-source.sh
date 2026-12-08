#!/bin/sh
# Checks runtime patch 0142's input-source switching logic (see game-input-source.m).
# Usage: tests/winemac/run-game-input-source.sh [patched Wine tree, default build/finewine-runtime-src]
set -eu
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="${1:-$REPO/build/finewine-runtime-src}/dlls/winemac.drv/cocoa_app.m"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
awk '/^static BOOL finewine_game_input_engaged;/{p=1} p{print} p&&/^void macdrv_finewine_game_window_state_changed\(void\)/{q=1} q&&/^}/{exit}' \
  "$SRC" > "$WORK/block.inc"
[ -s "$WORK/block.inc" ] || { echo "runtime patch 0142's code is not in $SRC"; exit 1; }
awk '/^static bool macdrv_input_source_is_open_ime\(TISInputSourceRef input_source\)$/{p=1} p{print} p&&/^}/{exit}' \
  "$SRC" > "$WORK/open_ime.inc"
[ -s "$WORK/open_ime.inc" ] || { echo "macdrv_input_source_is_open_ime is not in $SRC"; exit 1; }
cp "$REPO/tests/winemac/game-input-source.m" "$WORK/t.m"
clang -fno-objc-arc -fsanitize=address -g -Wno-unused-function -Wno-unused-variable \
  -framework Cocoa -framework Carbon -I "$WORK" "$WORK/t.m" -o "$WORK/t"
"$WORK/t"
