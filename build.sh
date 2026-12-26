#!/bin/bash
# Builds build/AudioControl.app. Pass --install to copy it to /Applications and open it.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP=build/AudioControl.app
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/AppIcon.iconset
cp "$(swift build -c release --show-bin-path)/AudioControl" "$APP/Contents/MacOS/"
cp Support/Info.plist "$APP/Contents/"

swift Support/icon.swift build/icon.png
for size in 16 32 128 256 512; do
  sips -z $size $size build/icon.png --out "build/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) build/icon.png --out "build/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

# A real certificate keeps the macOS permission across rebuilds; "-" (ad-hoc) also works.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/ {print $2; exit}')}"
codesign --force --options runtime --entitlements Support/AudioControl.entitlements --sign "${IDENTITY:--}" "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  osascript -e 'quit app id "app.audiocontrol.AudioControl"' 2>/dev/null || true
  sleep 1
  rm -rf /Applications/AudioControl.app
  cp -R "$APP" /Applications/
  open /Applications/AudioControl.app
fi
