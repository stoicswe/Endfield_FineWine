#!/bin/bash
# Puts Wine Mono (Wine's .NET Framework) into a runtime:
#   <runtime>/share/wine/mono/wine-mono-<version>/
# the shared install Wine uses without a download: mscoree loads libmono from there, and
# setting a prefix up (wineboot) installs its small support package (registry, fake .NET
# folders) from there. The archive (version and checksum in finewine-sources.lock) is kept in
# build/wine-mono-dl after the first download.
#
#   scripts/build-wine-mono.sh <runtime folder>
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:?usage: build-wine-mono.sh <runtime folder>}"
. "$REPO/scripts/lib/sources-lock.sh"; lock_load   # WINE_MONO_VERSION, WINE_MONO_SHA256
die(){ echo "build-wine-mono: $*" >&2; exit 1; }

ARCHIVE="wine-mono-$WINE_MONO_VERSION-arm64.tar.xz"
URL="https://dl.winehq.org/wine/wine-mono/$WINE_MONO_VERSION/$ARCHIVE"
CACHE="${BUILD_DIR:-$REPO/build}/wine-mono-dl"
mkdir -p "$CACHE"
if [ ! -f "$CACHE/$ARCHIVE" ]; then
  curl -fsSL -o "$CACHE/$ARCHIVE.part" "$URL" || die "download failed: $URL"
  mv "$CACHE/$ARCHIVE.part" "$CACHE/$ARCHIVE"
fi
got="$(shasum -a 256 "$CACHE/$ARCHIVE" | cut -d' ' -f1)"
[ "$got" = "$WINE_MONO_SHA256" ] || { rm -f "$CACHE/$ARCHIVE"; die "checksum mismatch for $ARCHIVE (got $got)"; }

DEST="$OUT/share/wine/mono"
rm -rf "$DEST/wine-mono-$WINE_MONO_VERSION"
mkdir -p "$DEST"
tar -xJf "$CACHE/$ARCHIVE" -C "$DEST"
[ -f "$DEST/wine-mono-$WINE_MONO_VERSION/bin/libmono-2.0-arm64.dll" ] || die "unexpected archive layout"
echo "Wine Mono $WINE_MONO_VERSION: $DEST/wine-mono-$WINE_MONO_VERSION"
