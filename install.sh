#!/usr/bin/env bash
# One-line macOS install:
#   curl -fsSL https://raw.githubusercontent.com/simonz0118-max/smart-bar/main/install.sh | bash
set -euo pipefail

REPO="${SMARTBAR_REPO:-https://github.com/simonz0118-max/smart-bar.git}"
PREFIX="${SMARTBAR_PREFIX:-$HOME/.smartbar-app}"
HOME_DIR="${SMARTBAR_HOME:-$HOME/.smartbar}"
BRANCH="${SMARTBAR_BRANCH:-main}"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "install.sh currently targets macOS. On Linux, run the hub with: docker compose up" >&2
  exit 1
fi

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing dependency: $1" >&2; exit 1; }; }
need git
need python3
need curl

echo "==> Installing Smart Bar into $PREFIX"
mkdir -p "$PREFIX" "$HOME_DIR"
if [[ -d "$PREFIX/src/.git" ]]; then
  git -C "$PREFIX/src" fetch --depth 1 origin "$BRANCH"
  git -C "$PREFIX/src" checkout -q "$BRANCH"
  git -C "$PREFIX/src" pull --ff-only origin "$BRANCH" || true
else
  rm -rf "$PREFIX/src"
  git clone --depth 1 --branch "$BRANCH" "$REPO" "$PREFIX/src"
fi

python3 -m pip install --user --upgrade "$PREFIX/src/hub[avatars]" >/dev/null
export PATH="$HOME/Library/Python/$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')/bin:$PATH"
if ! command -v smartbar >/dev/null 2>&1; then
  export PATH="$HOME/.local/bin:$PATH"
fi

smartbar init >/dev/null || smartbar init

# Hub LaunchAgent
HUB_PLIST="$HOME/Library/LaunchAgents/com.smartbar.hub.plist"
SMARTBAR_BIN="$(command -v smartbar)"
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cat > "$HUB_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.smartbar.hub</string>
  <key>ProgramArguments</key>
  <array>
    <string>$SMARTBAR_BIN</string>
    <string>serve</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>SMARTBAR_HOME</key><string>$HOME_DIR</string>
    <key>SMARTBAR_BIND</key><string>127.0.0.1</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/smartbar-hub.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/smartbar-hub.log</string>
</dict>
</plist>
EOF
launchctl bootout "gui/$(id -u)/com.smartbar.hub" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$HUB_PLIST"

# Bar app: prefer a GitHub release zip, otherwise build with SwiftPM.
APP_DST="/Applications/SmartBar.app"
if [[ ! -d "$APP_DST" ]]; then
  APP_DST="$HOME/Applications/SmartBar.app"
fi
mkdir -p "$(dirname "$APP_DST")"

REL_URL="https://github.com/simonz0118-max/smart-bar/releases/latest/download/SmartBar.app.zip"
TMPZIP="$(mktemp -t smartbar).zip"
if curl -fsSL "$REL_URL" -o "$TMPZIP"; then
  rm -rf "$APP_DST"
  ditto -x -k "$TMPZIP" "$(dirname "$APP_DST")"
  if [[ -d "$(dirname "$APP_DST")/SmartBar.app" ]]; then
    APP_DST="$(dirname "$APP_DST")/SmartBar.app"
  fi
else
  echo "==> No release zip yet; building the bar with SwiftPM"
  need swift
  bash "$PREFIX/src/scripts/package_app.sh"
  rm -rf "$APP_DST"
  cp -R "$PREFIX/src/dist/SmartBar.app" "$APP_DST"
fi
rm -f "$TMPZIP"

BAR_PLIST="$HOME/Library/LaunchAgents/com.smartbar.bar.plist"
cat > "$BAR_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.smartbar.bar</string>
  <key>ProgramArguments</key>
  <array>
    <string>$APP_DST/Contents/MacOS/SmartBar</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
</dict>
</plist>
EOF
launchctl bootout "gui/$(id -u)/com.smartbar.bar" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$BAR_PLIST"

echo
echo "Smart Bar is installed."
echo "  Hub:     http://127.0.0.1:8799  (localhost only)"
echo "  Config:  $HOME_DIR"
echo "  Token:   smartbar token --id operator"
echo "  Agents:  smartbar register --id my-agent --name 'My Agent'"
echo "Open the dashboard with the operator token after the bar appears."
