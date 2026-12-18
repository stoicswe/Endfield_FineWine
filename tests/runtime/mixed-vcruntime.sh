#!/usr/bin/env bash
# Run the x64 mixed Visual C++ check alone, without Steam or a game:
#   bash tests/runtime/mixed-vcruntime.sh <runtime folder> <path to Microsoft's x64 vcruntime140.dll>
# Only use a trusted local DLL: this executes it. Nothing is downloaded or installed.
# Build the probe, boot a fresh prefix and replace just its vcruntime140, then run once.
set -euo pipefail

if [ "$#" != 2 ] || [ ! -x "$1/bin/wine" ] || [ ! -x "$1/bin/wineserver" ] || [ ! -f "$2" ]; then
  echo "usage: bash $0 <runtime folder> <path to Microsoft's x64 vcruntime140.dll>" >&2
  exit 2
fi
RT="$(cd "$1" && pwd)"
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
CC="$REPO/build/llvm-mingw/bin/x86_64-w64-mingw32-clang"
[ -x "$CC" ] || CC=x86_64-w64-mingw32-gcc
WORK="$(mktemp -d)"
export WINEPREFIX="$WORK/pfx" WINEDEBUG=-all
export WINEDLLOVERRIDES="winedbg.exe=d;winemenubuilder.exe=d;mscoree=d;mshtml=d"
trap 'if [ -d "$WINEPREFIX" ]; then "$RT/bin/wineserver" -k 2>/dev/null || :; fi; rm -rf "$WORK"' EXIT

"$CC" -O1 -o "$WORK/mixed-vcruntime.exe" "$REPO/tests/runtime/mixed-vcruntime.c"
perl -e 'alarm 90; exec @ARGV or die $!' "$RT/bin/wine" wineboot --init </dev/null
# Replace the directory entry, never write through a link to the runtime.
cp "$2" "$WORK/vcruntime140.dll"
mv -f "$WORK/vcruntime140.dll" "$WINEPREFIX/drive_c/windows/system32/vcruntime140.dll"

# No fallback, retries or pipelines hiding an initial fault or a crash on exit.
export WINEDLLOVERRIDES="$WINEDLLOVERRIDES;vcruntime140=n;msvcp140=b"
status=0
WINEDEBUG=-all,+loaddll perl -e 'alarm 30; exec @ARGV or die $!' "$RT/bin/wine" "$WORK/mixed-vcruntime.exe" \
  </dev/null >"$WORK/out" 2>"$WORK/log" || status=$?
if [ "$status" != 0 ] || ! tr -d '\r' <"$WORK/out" | grep -Fx 'mixed-vcruntime: ok'; then
  echo "mixed-vcruntime: x64 probe failed (exit $status)" >&2
  grep -aiE 'msvcp140|vcruntime140|mixed-vcruntime|page fault|unhandled' "$WORK/log" >&2 || :
  tail -n 5 "$WORK/log" >&2
  exit 1
fi
