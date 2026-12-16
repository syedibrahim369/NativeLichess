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
# Assemble and sign outside the project folder: iCloud-synced folders (like the Desktop) keep
# adding Finder attributes, which codesign rejects. The signed bundle is copied back at the end.
FINAL="build/NativeLichess.app"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/NativeLichess.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/NativeLichess" "$APP/Contents/MacOS/NativeLichess"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -f Resources/AppIcon.icns ]; then cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"; fi
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"
cp -R Resources/Pieces "$APP/Contents/Resources/Pieces"
# Bundle Stockfish (GPLv3) for game review. Set STOCKFISH=/path/to/stockfish to use another build.
STOCKFISH="${STOCKFISH:-$(command -v stockfish || true)}"
if [ -n "$STOCKFISH" ] && [ -x "$STOCKFISH" ]; then
  REAL="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$STOCKFISH")"
  cp "$REAL" "$APP/Contents/MacOS/stockfish"
  chmod 755 "$APP/Contents/MacOS/stockfish"
  if otool -L "$APP/Contents/MacOS/stockfish" | tail -n +2 | grep -v -E '/usr/lib/|/System/' | grep -q .; then
    echo "warning: $REAL links non-system libraries; the bundled engine may not run on other Macs"
  fi
else
  echo "note: Stockfish not found (brew install stockfish); game review will be unavailable"
fi
# Sign with the local identity from setup-signing.sh if present (keeps Keychain access
# across rebuilds); otherwise fall back to an ad-hoc signature.
SIGN_ID="NativeLichess Local Signing"
xattr -cr "$APP"  # codesign rejects Finder info / resource-fork attributes
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$SIGN_ID\""; then
  SIGN="$SIGN_ID"
else
  SIGN="-"
fi
# Sign nested executables first, then the app itself.
if [ -f "$APP/Contents/MacOS/stockfish" ]; then
  codesign --force --sign "$SIGN" -i org.stockfishchess.stockfish "$APP/Contents/MacOS/stockfish" >/dev/null
fi
xattr -cr "$APP"  # iCloud-synced folders can re-add Finder info while we sign
codesign --force --sign "$SIGN" "$APP" >/dev/null
codesign --verify --deep "$APP"
mkdir -p build
rm -rf "$FINAL"
ditto --noextattr --noqtn "$APP" "$FINAL"
APP="$FINAL"
if [ "$SIGN" = "-" ]; then
  echo "note: ad-hoc signed; run scripts/setup-signing.sh to stop Keychain prompts after rebuilds"
fi
echo "Built $APP"
