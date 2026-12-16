#!/bin/bash
# Builds the app and packages it as build/NativeLichess-<version>.dmg with an Applications link.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh release
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
WORK="$(mktemp -d)"
MOUNT="$WORK/mnt"
cleanup() { hdiutil detach "$MOUNT" -quiet 2>/dev/null || true; rm -rf "$WORK"; }
trap cleanup EXIT
# Copy into a blank image rather than using -srcfolder, which adds Finder info to the
# bundle and breaks strict signature checks.
SIZE_MB=$(( $(du -sm build/NativeLichess.app | cut -f1) + 40 ))
hdiutil create -size "${SIZE_MB}m" -fs HFS+ -volname "NativeLichess $VERSION" "$WORK/rw.dmg" -quiet
mkdir -p "$MOUNT"
hdiutil attach "$WORK/rw.dmg" -nobrowse -mountpoint "$MOUNT" -quiet
ditto --noextattr --noqtn build/NativeLichess.app "$MOUNT/NativeLichess.app"
xattr -cr "$MOUNT/NativeLichess.app"  # drop Finder info carried over from an iCloud-synced build folder
ln -s /Applications "$MOUNT/Applications"
codesign --verify --deep --strict "$MOUNT/NativeLichess.app"
hdiutil detach "$MOUNT" -quiet
DMG="build/NativeLichess-$VERSION.dmg"
rm -f "$DMG"
hdiutil convert "$WORK/rw.dmg" -format UDZO -o "$DMG" -quiet
echo "Built $DMG"
