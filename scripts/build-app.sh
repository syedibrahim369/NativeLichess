#!/bin/bash
# Builds NativeLichess.app into ./build using SwiftPM (works with Command Line Tools or Xcode).
set -euo pipefail
cd "$(dirname "$0")/.."
# SwiftUI macros (e.g. @State) need full Xcode's plugins; use it without changing xcode-select.
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
CONFIG="${1:-release}"
swift build -c "$CONFIG" --product NativeLichess
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
APP="build/NativeLichess.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/NativeLichess" "$APP/Contents/MacOS/NativeLichess"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -f Resources/AppIcon.icns ]; then cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"; fi
# Sign with the local identity from setup-signing.sh if present (keeps Keychain access
# across rebuilds); otherwise fall back to an ad-hoc signature.
SIGN_ID="NativeLichess Local Signing"
xattr -cr "$APP"  # codesign rejects Finder info / resource-fork attributes
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$SIGN_ID\""; then
  codesign --force --sign "$SIGN_ID" "$APP" >/dev/null
else
  codesign --force --sign - "$APP" >/dev/null
  echo "note: ad-hoc signed; run scripts/setup-signing.sh to stop Keychain prompts after rebuilds"
fi
echo "Built $APP"
