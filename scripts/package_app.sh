#!/usr/bin/env bash
# Build dist/SmartBar.app: the bar, the hub, and everything the hub needs to run.
#
#   scripts/package_app.sh               for this Mac
#   scripts/package_app.sh --universal   for Apple silicon and Intel (needs Xcode)
#   scripts/package_app.sh --no-python   without the built-in Python, for quick local builds
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/SmartBar.app"
RES="$APP/Contents/Resources"
ARCHS=("$(uname -m)")
PYTHON=1
for arg in "$@"; do
  case "$arg" in
    --universal) ARCHS=(arm64 x86_64) ;;
    --no-python) PYTHON=0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

echo "==> Building the bar (${ARCHS[*]})"
FLAGS=(-c release)
for arch in "${ARCHS[@]}"; do FLAGS+=(--arch "$arch"); done
cd "$ROOT/bar"
swift build "${FLAGS[@]}"
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)/SmartBar"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$RES"
# SwiftPM labels the program as made for macOS 13, and newer systems then draw it in their old style.
# The label should name the SDK that was really used. It still runs on macOS 13.
xcrun vtool -set-build-version macos 13.0 "$(xcrun --show-sdk-version)" -replace -output "$APP/Contents/MacOS/SmartBar" "$BIN" 2>/dev/null \
  || cp "$BIN" "$APP/Contents/MacOS/SmartBar"
chmod +x "$APP/Contents/MacOS/SmartBar"
cp "$ROOT/bar/Info.plist" "$APP/Contents/Info.plist"
cp -R "$ROOT"/bar/Resources/*.lproj "$RES/"

echo "==> Adding the icon"
# Xcode turns the layered icon into one that follows light, dark, and glass. Without Xcode the finished copy is used.
ICON="$(mktemp -d)"
if (cd / && xcrun actool "$ROOT/bar/Resources/AppIcon.icon" --compile "$ICON" --app-icon AppIcon --platform macosx \
  --target-device mac --minimum-deployment-target 13.0 --output-partial-info-plist "$ICON/info.plist") >/dev/null 2>&1 \
  && [[ -f "$ICON/Assets.car" ]]; then
  cp "$ICON/Assets.car" "$RES/Assets.car"
fi
cp "$ROOT/bar/Resources/AppIcon.icns" "$RES/AppIcon.icns"
rm -rf "$ICON"

echo "==> Adding the hub"
mkdir -p "$RES/hub"
(cd "$ROOT/hub" && find smartbar -type f ! -name '*.pyc' -print0 | xargs -0 tar cf -) | tar xf - -C "$RES/hub"
if [[ $PYTHON == 1 ]]; then
  "$ROOT/scripts/fetch_python.sh" "$RES/python" "${ARCHS[@]}"
  # The app must not change after it is signed, so the compiled files are made now.
  "$RES/python/bin/python3" -m compileall -q --invalidation-mode unchecked-hash "$RES/hub"
fi

echo "==> Signing for local use"
find "$RES" -type f \( -name '*.so' -o -name '*.dylib' -o -path '*/bin/python3*' \) -exec codesign --force --sign - {} + 2>/dev/null
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "built $APP ($(du -sh "$APP" | cut -f1 | tr -d ' '))"
