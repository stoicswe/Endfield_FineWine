#!/bin/bash
# Builds the app that posts Windows programs' balloon messages as macOS notifications
# (runtime-extras/notification-helper, runtime patch 0108) into a runtime:
#   <runtime>/lib/wine/aarch64-unix/FineWine Notifications.app
# macOS only lets a signed app with a bundle identifier post notifications, which Wine's own
# processes are not; the Mac driver hands each balloon to this app. Signed ad hoc as a whole,
# after its contents are in place.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${1:?usage: build-notification-helper.sh <runtime folder> [minimum macOS]}"
MIN="${2:-26.0}"
APP="$OUT/lib/wine/aarch64-unix/FineWine Notifications.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
/usr/bin/clang -arch arm64 -mmacosx-version-min="$MIN" -O2 -fobjc-arc -Wall \
  -o "$APP/Contents/MacOS/finewine-notifications" "$REPO/runtime-extras/notification-helper/notifier.m" \
  -framework AppKit -framework UserNotifications
strip -x "$APP/Contents/MacOS/finewine-notifications"
# FineWine's own icon (the dark appearance, as the app has), so notifications show it
ICON_EXPORTS="$REPO/finewine-app/Resources/FW_Icon/Icon Exports"
ICON_PLIST=""
if [ -d "$ICON_EXPORTS" ] && mkdir -p "$APP/Contents/Resources" &&
   swift "$REPO/finewine-app/scripts/make-icns.swift" "$ICON_EXPORTS" Dark "$APP/Contents/Resources/AppIcon.icns" >/dev/null 2>&1; then
  ICON_PLIST="    <key>CFBundleIconFile</key>
    <string>AppIcon</string>"
else
  echo "  ! no icon for the notification helper; notifications show a plain one" >&2
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>finewine-notifications</string>
    <key>CFBundleIdentifier</key>
    <string>org.finewine.notifications</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>FineWine</string>
    <key>CFBundleDisplayName</key>
    <string>FineWine</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>$MIN</string>
    <key>LSUIElement</key>
    <true/>
$ICON_PLIST
</dict>
</plist>
PLIST
codesign --force --sign - --identifier org.finewine.notifications "$APP" 2>/dev/null
echo "notification helper: $APP"
