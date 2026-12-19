#!/bin/bash
# Builds build/LuckyBar.app with swiftc directly.
# (SwiftPM is unusable on Command Line Tools-only machines: xcrun can't find PlatformPath.)
# --universal also builds the arm64 slice and merges both with lipo.
# Upstream build.sh (SwiftPM) is kept untouched for upstream parity.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/bin
UNIVERSAL=false
[ "${1:-}" = "--universal" ] && UNIVERSAL=true

compile() { swiftc -O -import-objc-header Sources/LuckyBar/bridge.h -target "$1" -o "$2" $(find Sources/LuckyBar -name '*.swift'); }

compile x86_64-apple-macos13 build/bin/LuckyBar-x86_64
BINARY=build/bin/LuckyBar-x86_64
if $UNIVERSAL; then
  compile arm64-apple-macos13 build/bin/LuckyBar-arm64
  lipo -create build/bin/LuckyBar-x86_64 build/bin/LuckyBar-arm64 -o build/bin/LuckyBar
  BINARY=build/bin/LuckyBar
fi
scripts/assemble-app.sh "$BINARY"
