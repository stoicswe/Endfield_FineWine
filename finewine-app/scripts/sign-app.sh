#!/usr/bin/env bash
# sign-app.sh — sign FineWine.app with a real signing identity, so that it can be notarized.
#
# Usage:  finewine-app/scripts/sign-app.sh <FineWine.app> <identity>
#   identity  what codesign's --sign takes: "Developer ID Application" (enough when the keychain
#             has one such certificate), the certificate's full name, or its SHA-1 hash.
#
# Notarization looks at every Mach-O file in the bundle, not only the app's own executable:
# each must be signed with the Developer ID, with a secure timestamp, and every executable
# with the hardened runtime. The Wine runtime in Contents/Resources/Runtime is built signed ad
# hoc (build-finewine-runtime.sh), so this signs it again from the inside out:
#   1. libraries and plain executables (in parallel; a timestamp is a network round trip)
#   2. nested bundles, deepest first (FineWine Game.app, FineWine Notifications.app)
#   3. FineWine.app itself
# Executables of the runtime get Resources/Entitlements/wine.entitlements, which says why Wine
# needs each exception. FineWine.app gets the hardened runtime and no entitlements.
#
# The ad-hoc build (CODESIGN_ID unset or "-") does not use this script.
set -euo pipefail

APP="${1:?usage: sign-app.sh <FineWine.app> <identity>}"
ID="${2:?usage: sign-app.sh <FineWine.app> <identity>}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"          # finewine-app/
WINE_ENT="$HERE/Resources/Entitlements/wine.entitlements"
JOBS="${SIGN_JOBS:-8}"

[ -d "$APP/Contents/MacOS" ] || { echo "sign-app: $APP is not an app bundle" >&2; exit 1; }
[ "$ID" != "-" ] || { echo "sign-app: '-' is the ad-hoc identity; build-app.sh signs that itself" >&2; exit 1; }
plutil -lint -s "$WINE_ENT"
APP="$(cd "$APP" && pwd)"

# A real identity that cannot be found should stop the build here, not after minutes of work.
if ! security find-identity -v -p codesigning | grep -Fq "$ID"; then
  echo "sign-app: no valid code signing identity matches '$ID'" >&2
  security find-identity -v -p codesigning >&2 || true
  exit 1
fi

# codesign refuses to seal a bundle with Finder info or resource forks on its files ("resource
# fork, Finder information, or similar detritus not allowed"). Nothing in the bundle needs any
# extended attribute: Mach-O signatures are inside the files.
xattr -cr "$APP"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/finewine-sign.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# Every nested bundle and the main executable of each: those are signed as bundles in step 2.
find "$APP/Contents" -mindepth 1 -type d \( -name '*.app' -o -name '*.framework' -o -name '*.bundle' \) \
  -print > "$WORK/bundles"
: > "$WORK/bundle-mains"
while IFS= read -r b; do
  exe="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$b/Contents/Info.plist" 2>/dev/null || true)"
  [ -n "$exe" ] && printf '%s\n' "$b/Contents/MacOS/$exe" >> "$WORK/bundle-mains"
done < "$WORK/bundles"

# Step 1: every Mach-O file (links skipped: they point at a file that is signed itself), apart
# from FineWine's own executable and the bundles' main executables.
MAIN="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")"
: > "$WORK/libraries"; : > "$WORK/executables"
while IFS= read -r -d '' f; do
  [ "$f" = "$MAIN" ] && continue
  grep -Fxq "$f" "$WORK/bundle-mains" && continue
  kind="$(file -b "$f")"
  case "$kind" in
    Mach-O*executable*) printf '%s\0' "$f" >> "$WORK/executables" ;;
    Mach-O*)            printf '%s\0' "$f" >> "$WORK/libraries" ;;
  esac
done < <(find "$APP/Contents" -type f -print0)

count(){ tr -cd '\0' < "$1" | wc -c | tr -d ' '; }
echo "  signing $(count "$WORK/libraries") libraries and $(count "$WORK/executables") executables as '$ID'"
SIGN=(codesign --force --timestamp --options runtime --sign "$ID")
# Every file it re-signs makes codesign say "replacing existing signature"; only the rest is shown.
quiet(){ { "$@" 2>&1; } | { grep -v ': replacing existing signature$' || true; }; }
# xargs stops at the first failure (exit 255) and passes codesign's message through.
quiet xargs -0 -n 16 -P "$JOBS" "${SIGN[@]}" < "$WORK/libraries" \
  || { echo "sign-app: signing a library failed" >&2; exit 1; }
quiet xargs -0 -n 16 -P "$JOBS" "${SIGN[@]}" --entitlements "$WINE_ENT" < "$WORK/executables" \
  || { echo "sign-app: signing an executable failed" >&2; exit 1; }

# Step 2: nested bundles, deepest first, so that each is sealed over its signed contents.
awk -F/ '{ print NF "\t" $0 }' "$WORK/bundles" | sort -rn | cut -f2- | while IFS= read -r b; do
  quiet "${SIGN[@]}" --entitlements "$WINE_ENT" "$b"
  echo "  signed ${b#"$APP"/}"
done

# Step 3: the app.
quiet "${SIGN[@]}" "$APP"
codesign --verify --deep --strict "$APP"
echo "  signed by: $(codesign -dv --verbose=2 "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -n 1)"
