#!/bin/bash
# Builds build/LuckyBar.app with swiftc directly.
# (SwiftPM is unusable on Command Line Tools-only machines: xcrun can't find PlatformPath.)
# --universal also builds the arm64 slices and merges each with lipo.
# Upstream build.sh (SwiftPM) is kept untouched for upstream parity.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/bin
UNIVERSAL=false
[ "${1:-}" = "--universal" ] && UNIVERSAL=true

compile() { swiftc -O -import-objc-header Sources/LuckyBar/bridge.h -target "$1" -o "$2" $(find Sources/LuckyBar -name '*.swift'); }
compileHelper() { swiftc -O -target "$1" -o "$2" Sources/LoginHelper/main.swift; }

compile x86_64-apple-macos12 build/bin/LuckyBar-x86_64
compileHelper x86_64-apple-macos12 build/bin/LoginHelper-x86_64
BINARY=build/bin/LuckyBar-x86_64
HELPER=build/bin/LoginHelper-x86_64
if $UNIVERSAL; then
  compile arm64-apple-macos12 build/bin/LuckyBar-arm64
  compileHelper arm64-apple-macos12 build/bin/LoginHelper-arm64
  lipo -create build/bin/LuckyBar-x86_64 build/bin/LuckyBar-arm64 -o build/bin/LuckyBar
  lipo -create build/bin/LoginHelper-x86_64 build/bin/LoginHelper-arm64 -o build/bin/LoginHelper
  BINARY=build/bin/LuckyBar
  HELPER=build/bin/LoginHelper
fi
scripts/assemble-app.sh "$BINARY" "$HELPER"
