#!/bin/bash
# Builds build/LuckyBar-universal-<version>.dmg with the app, a shortcut to
# Applications, and a short install note.
# --universal forwards to build-app.sh (arm64 slice + lipo).
# --no-build packages the already-assembled build/LuckyBar.app as-is
# (CI path: SwiftPM universal build + assemble-app.sh first).
set -euo pipefail
cd "$(dirname "$0")"
NO_BUILD=false
BUILD_ARGS=()
for arg in "$@"; do
  if [ "$arg" = "--no-build" ]; then NO_BUILD=true; else BUILD_ARGS+=("$arg"); fi
done
if ! $NO_BUILD; then scripts/build-app.sh "${BUILD_ARGS[@]+"${BUILD_ARGS[@]}"}"; fi
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Support/Info.plist)
DMG="build/LuckyBar-universal-$VERSION.dmg"
STAGE=$(mktemp -d)
chmod 755 "$STAGE" # mktemp makes it private, and the disk image keeps that
trap 'rm -rf "$STAGE"' EXIT
cp -R build/LuckyBar.app "$STAGE/"
cp Support/DMG-README.md "$STAGE/安装说明-README.txt"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname LuckyBar -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
echo "Packaged $DMG"
