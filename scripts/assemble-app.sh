#!/bin/bash
# Assembles build/LuckyBar.app from already-compiled binaries (no compiling here,
# so CI can reuse this after a SwiftPM build).
# Usage: assemble-app.sh <binary-path> [login-helper-binary-path]
set -euo pipefail
cd "$(dirname "$0")/.."
BINARY="$1"
HELPER="${2:-}"
APP=build/LuckyBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/LuckyBar"
cp -R Support/AppIcon.icns Support/*.lproj "$APP/Contents/Resources/"
cp Support/Info.plist "$APP/Contents/Info.plist"
if [ -n "$HELPER" ]; then
  HELPER_APP="$APP/Contents/Library/LoginItems/com.codepoetica.luckybar.helper.app"
  mkdir -p "$HELPER_APP/Contents/MacOS"
  cp "$HELPER" "$HELPER_APP/Contents/MacOS/LoginHelper"
  cp Support/LoginHelper-Info.plist "$HELPER_APP/Contents/Info.plist"
  codesign --force --sign - "$HELPER_APP"
fi
codesign --force --sign - "$APP"
echo "Assembled $APP from $BINARY"
