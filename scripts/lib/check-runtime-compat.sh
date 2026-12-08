#!/usr/bin/env bash
# check-runtime-compat.sh — checks which macOS a packaged FineWine runtime runs on.
#
#   scripts/lib/check-runtime-compat.sh <runtime folder> [oldest macOS, default 26.0]
#
# The runtime runs on macOS 26 and later, as FineWine.app does (the patcher, which supports
# macOS 15, does not use it). The KosmicKrisp Vulkan driver in lib/kosmickrisp
# (scripts/build-kosmickrisp.sh) is opened by Wine by its full path, only when a prefix asks
# for it (patches/runtime/0095). So:
#   - everything in bin and lib except lib/kosmickrisp is checked against the oldest macOS
#     (scripts/lib/check-macos-compat.sh);
#   - lib/kosmickrisp, when the runtime has it, is checked against macOS 26.0;
#   - nothing outside lib/kosmickrisp may be linked to the driver. A library linked to it would
#     not load where the driver cannot, and neither would whatever needs that library.
# Exits 1 and names each problem when there is one.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
RT="${1:?usage: check-runtime-compat.sh <runtime folder> [oldest macOS]}"; RT="${RT%/}"
OLDEST="${2:-26.0}"
KK_MACOS=26.0
KK_DIR="$RT/lib/kosmickrisp"
KK_DYLIB=libvulkan_kosmickrisp.dylib
[ -d "$RT/bin" ] && [ -d "$RT/lib" ] || { echo "check-runtime-compat.sh: $RT is not a runtime (no bin and lib folders)" >&2; exit 2; }

status=0
"$HERE/check-macos-compat.sh" "$OLDEST" --skip "$KK_DIR" "$RT/bin" "$RT/lib" || status=1

if [ -d "$KK_DIR" ]; then
  if [ -f "$KK_DIR/$KK_DYLIB" ]; then
    echo "lib/kosmickrisp (the KosmicKrisp Vulkan driver, used on macOS $KK_MACOS and later only):"
    "$HERE/check-macos-compat.sh" "$KK_MACOS" "$KK_DIR" || status=1
  else
    echo "  ✗ $KK_DIR has no $KK_DYLIB"; status=1
  fi
fi

# Load commands only (otool -L, weak ones included): Wine's win32u.so has the driver's file
# name as text, to open it when asked, and that is as it should be.
linked=0
while IFS= read -r -d '' f; do
  case "$f" in "$KK_DIR"/*) continue ;; esac
  file -b "$f" 2>/dev/null | grep -q 'Mach-O' || continue
  if [ "$(otool -L "$f" 2>/dev/null | tail -n +2 | grep -c -F "$KK_DYLIB")" != 0 ]; then
    echo "  ✗ $f is linked to $KK_DYLIB, which needs macOS $KK_MACOS; it would not load on macOS $OLDEST"
    linked=$((linked + 1))
  fi
done < <(find "$RT/bin" "$RT/lib" -type f -print0)
if [ "$linked" -gt 0 ]; then status=1
else echo "nothing outside lib/kosmickrisp is linked to $KK_DYLIB"; fi
exit "$status"
