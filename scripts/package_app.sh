#!/usr/bin/env bash
# Build SmartBar.app from the SwiftPM release binary.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/bar"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/SmartBar"
APP="$ROOT/dist/SmartBar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SmartBar"
cp "$ROOT/bar/Info.plist" "$APP/Contents/Info.plist"
chmod +x "$APP/Contents/MacOS/SmartBar"
echo "built $APP"
