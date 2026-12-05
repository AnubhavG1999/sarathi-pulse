#!/bin/bash
# Builds Sarathi Pulse, bundles "build/Sarathi Pulse.app" (LSUIElement), ad-hoc signs it and prints the .app path.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64 --disable-sandbox
BIN="$(swift build -c release --arch arm64 --disable-sandbox --show-bin-path)/SarathiPulse"

APP="build/Sarathi Pulse.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SarathiPulse"
sed -e "s/__VERSION__/${VERSION:-1.2.1}/" -e "s/__BUILD__/${BUILD:-1}/" Resources/Info.plist.in > "$APP/Contents/Info.plist"

# Optional icon: failure must never fail the build.
if command -v iconutil >/dev/null; then
  ( rm -rf build/AppIcon.iconset \
    && swift scripts/render-icon.swift build/AppIcon.iconset \
    && iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns" ) >/dev/null 2>&1 || echo "icon skipped"
fi

xattr -cr "$APP"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"
plutil -lint "$APP/Contents/Info.plist"
echo "$PWD/$APP"
