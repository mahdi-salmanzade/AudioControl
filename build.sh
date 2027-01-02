#!/bin/bash
# Builds build/AudioControl.app.
#   --install  also copies it to /Applications and opens it
#   --release  makes a universal, Developer ID signed zip for sharing. Set NOTARY_PROFILE to a
#              profile saved with `xcrun notarytool store-credentials` to notarize it too.
set -euo pipefail
cd "$(dirname "$0")"

# Swift would record the oldest macOS we support as the one the app was made for, and then macOS gives it the looks of that time.
MACOS="$(plutil -extract LSMinimumSystemVersion raw Support/Info.plist)"
# -S leaves out the debug notes, which name the folders on the Mac it was built on.
FLAGS=(-c release -Xlinker -S -Xlinker -platform_version -Xlinker macos -Xlinker "$MACOS" -Xlinker "$(xcrun --sdk macosx --show-sdk-version)")
CERT='Apple Development|Developer ID Application'
TIMESTAMP=--timestamp=none
if [[ "${1:-}" == "--release" ]]; then
  FLAGS+=(--arch arm64 --arch x86_64)
  CERT='Developer ID Application'
  TIMESTAMP=--timestamp
fi

swift build "${FLAGS[@]}"
APP=build/AudioControl.app
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/AppIcon.iconset
cp "$(swift build "${FLAGS[@]}" --show-bin-path)/AudioControl" "$APP/Contents/MacOS/"
cp Support/Info.plist "$APP/Contents/"

swift Support/icon.swift build/icon.png
for size in 16 32 128 256 512; do
  sips -z $size $size build/icon.png --out "build/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) build/icon.png --out "build/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

# A real certificate keeps the macOS permission across rebuilds; "-" (ad-hoc) also works.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -v cert="$CERT" '$0 ~ cert {print $2; exit}')}"
if [[ "${1:-}" == "--release" && -z "$IDENTITY" ]]; then
  echo "A release needs a Developer ID Application certificate." >&2
  exit 1
fi
codesign --force --options runtime "$TIMESTAMP" --entitlements Support/AudioControl.entitlements --sign "${IDENTITY:--}" "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  osascript -e 'quit app id "app.audiocontrol.AudioControl"' 2>/dev/null || true
  sleep 1
  rm -rf /Applications/AudioControl.app
  cp -R "$APP" /Applications/
  open /Applications/AudioControl.app
fi

if [[ "${1:-}" == "--release" ]]; then
  # Installed copies refuse an update signed by anyone else, so never let one out.
  TEAM="$(sed -n 's/.*subject\.OU\] = "\(.*\)".*/\1/p' Sources/AudioControl/Updater.swift)"
  codesign --verify --strict -R="anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\"" "$APP"

  ZIP="build/AudioControl-$(plutil -extract CFBundleShortVersionString raw Support/Info.plist).zip"
  ditto -c -k --keepParent "$APP" "$ZIP"
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    ditto -c -k --keepParent "$APP" "$ZIP"
  else
    echo "Not notarized: macOS will block the first launch on other Macs."
  fi
  echo "Built $ZIP"
fi
