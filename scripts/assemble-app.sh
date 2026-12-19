#!/bin/bash
# Assembles build/LuckyBar.app from an already-compiled binary (no compiling here,
# so CI can reuse this after a SwiftPM build).
# Usage: assemble-app.sh <binary-path>
set -euo pipefail
cd "$(dirname "$0")/.."
BINARY="$1"
APP=build/LuckyBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/LuckyBar"
cp -R Support/AppIcon.icns Support/*.lproj "$APP/Contents/Resources/"
cp Support/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Assembled $APP from $BINARY"
