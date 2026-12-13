#!/usr/bin/env bash
# notarize-app.sh — send a Developer ID signed FineWine.app to Apple's notary service, wait for
# the answer and staple the ticket to the app, so that Gatekeeper opens it without a warning
# even when the Mac is offline.
#
# Usage:  finewine-app/scripts/notarize-app.sh <FineWine.app>
#
# Credentials, one of:
#   NOTARY_PROFILE      a keychain profile saved once with
#                         xcrun notarytool store-credentials <name> --apple-id <you> --team-id <team>
#                       (it asks for an app-specific password). Best on your own Mac.
#   NOTARY_KEY, NOTARY_KEY_ID, NOTARY_ISSUER
#                       an App Store Connect API key (Users and Access › Integrations › Team Keys,
#                       role Developer): NOTARY_KEY is the contents of the .p8 file, or a path to
#                       it. Best for CI.
#
# The app must already be signed with a Developer ID (sign-app.sh); an Apple Development or
# ad-hoc signature is refused by the notary service. On a refusal the service's log, which
# names every file it objected to, is printed.
set -euo pipefail

APP="${1:?usage: notarize-app.sh <FineWine.app>}"
[ -d "$APP/Contents/MacOS" ] || { echo "notarize-app: $APP is not an app bundle" >&2; exit 1; }
APP="$(cd "$APP" && pwd)"

if ! codesign -dv --verbose=2 "$APP" 2>&1 | grep -q '^Authority=Developer ID Application'; then
  echo "notarize-app: $APP is not signed with a Developer ID Application certificate" >&2
  codesign -dv --verbose=2 "$APP" 2>&1 | grep -E '^(Authority|Signature)=' >&2 || true
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/finewine-notary.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

AUTH=()
if [ -n "${NOTARY_PROFILE:-}" ]; then
  AUTH=(--keychain-profile "$NOTARY_PROFILE")
elif [ -n "${NOTARY_KEY:-}" ] && [ -n "${NOTARY_KEY_ID:-}" ] && [ -n "${NOTARY_ISSUER:-}" ]; then
  KEY="$NOTARY_KEY"
  if [ ! -f "$KEY" ]; then          # the key's text itself, as a CI secret holds it
    KEY="$WORK/AuthKey_$NOTARY_KEY_ID.p8"
    ( umask 077; printf '%s\n' "$NOTARY_KEY" > "$KEY" )
  fi
  AUTH=(--key "$KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
else
  echo "notarize-app: no credentials: set NOTARY_PROFILE, or NOTARY_KEY + NOTARY_KEY_ID + NOTARY_ISSUER" >&2
  exit 1
fi

# The service takes a zip, dmg or pkg. ditto keeps the links and signatures inside the bundle.
ZIP="$WORK/$(basename "$APP" .app).zip"
echo "  packing $(du -sh "$APP" | cut -f1) for the notary service"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "  submitting (this usually takes a few minutes)"
set +e
xcrun notarytool submit "$ZIP" "${AUTH[@]}" --wait --timeout 2h --output-format json > "$WORK/result.json"
rc=$?
set -e
id="$(plutil -extract id raw -o - "$WORK/result.json" 2>/dev/null || true)"
status="$(plutil -extract status raw -o - "$WORK/result.json" 2>/dev/null || true)"
echo "  submission ${id:-?}: ${status:-no answer}"
if [ "$rc" -ne 0 ] || [ "$status" != "Accepted" ]; then
  cat "$WORK/result.json" >&2 || true
  if [ -n "$id" ]; then
    echo "  the notary service's log:" >&2
    xcrun notarytool log "$id" "${AUTH[@]}" >&2 || true
  fi
  exit 1
fi

xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
# What Gatekeeper will say to someone who downloads it.
spctl --assess --type execute --verbose=2 "$APP"
