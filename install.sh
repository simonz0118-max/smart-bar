#!/usr/bin/env bash
# Install Smart Bar on a Mac:
#   curl -fsSL https://raw.githubusercontent.com/simonz0118-max/smart-bar/main/install.sh | bash
#
# Downloads the app, puts it into Applications, and opens it. The app brings everything it needs.
# Running this again updates Smart Bar. Your bots and messages stay.
set -euo pipefail

main() {
  local repo="${SMARTBAR_REPO:-https://github.com/simonz0118-max/smart-bar}"
  local branch="${SMARTBAR_BRANCH:-main}"
  repo="${repo%.git}"

  local lang
  lang="$(defaults read -g AppleLanguages 2>/dev/null | sed -n '2s/[^A-Za-z]*\([a-z][a-z]\).*/\1/p' || true)"
  say() { # english, chinese, french
    case "$lang" in zh) echo "$2" ;; fr) echo "$3" ;; *) echo "$1" ;; esac
  }
  stop() { say "$@" >&2; exit 1; }

  [[ "$(uname -s)" == Darwin ]] || stop \
    "Smart Bar is a Mac app. On Linux, run only the hub: docker compose up" \
    "Smart Bar 是 Mac 应用。在 Linux 上可以只运行中转站：docker compose up" \
    "Smart Bar est une app Mac. Sous Linux, lancez seulement le hub : docker compose up"
  local version
  version="$(sw_vers -productVersion)"
  [[ "${version%%.*}" -ge 13 ]] || stop \
    "Smart Bar needs macOS 13 or later. This Mac has $version." \
    "Smart Bar 需要 macOS 13 或更高版本，这台 Mac 是 $version。" \
    "Smart Bar nécessite macOS 13 ou plus récent. Ce Mac est sous $version."

  work="$(mktemp -d)" # not local, because the trap runs after this function is done
  trap 'rm -rf "$work"' EXIT

  say "Downloading Smart Bar…" "正在下载 Smart Bar…" "Téléchargement de Smart Bar…"
  local app="$work/SmartBar.app"
  if [[ -n "${SMARTBAR_APP:-}" ]]; then
    ditto "$SMARTBAR_APP" "$app"
  elif curl -fsSL --retry 2 "$repo/releases/latest/download/SmartBar.app.zip" -o "$work/app.zip"; then
    ditto -x -k "$work/app.zip" "$work"
  elif xcode-select -p >/dev/null 2>&1; then
    # There is no finished download yet. A Mac that has developer tools can build the same app itself.
    say "Building it on this Mac. This takes a few minutes…" "正在这台 Mac 上构建，需要几分钟…" "Construction sur ce Mac, cela prend quelques minutes…"
    curl -fsSL "$repo/archive/refs/heads/$branch.tar.gz" | tar xz -C "$work"
    bash "$work"/smart-bar-*/scripts/package_app.sh >"$work/build.log" 2>&1 || { tail -20 "$work/build.log" >&2; exit 1; }
    app="$(echo "$work"/smart-bar-*/dist/SmartBar.app)"
  fi
  [[ -d "$app" ]] || stop \
    "The download did not work. Check your internet connection and try again." \
    "下载没有成功。请检查网络连接，然后重试。" \
    "Le téléchargement a échoué. Vérifiez votre connexion internet, puis réessayez."

  # Version 1.0 ran as two background items. The app does both jobs now.
  local label was_login=0
  for label in com.smartbar.bar com.smartbar.hub; do
    if [[ -f "$HOME/Library/LaunchAgents/$label.plist" ]]; then
      [[ "$label" == com.smartbar.bar ]] && was_login=1
      launchctl bootout "gui/$(id -u)/$label" >/dev/null 2>&1 || true
      rm -f "$HOME/Library/LaunchAgents/$label.plist"
    fi
  done
  osascript -e 'if application id "com.smartbar.bar" is running then tell application id "com.smartbar.bar" to quit' >/dev/null 2>&1 || true
  pkill -x SmartBar 2>/dev/null || true
  for _ in {1..30}; do pgrep -x SmartBar >/dev/null || break; sleep 0.1; done

  local folder="${SMARTBAR_FOLDER:-/Applications}"
  [[ -w "$folder" ]] || folder="$HOME/Applications"
  mkdir -p "$folder"
  rm -rf "$folder/SmartBar.app"
  ditto "$app" "$folder/SmartBar.app"
  # Two copies would compete for the same place in the menu bar.
  [[ "$folder" == /Applications && -d "$HOME/Applications/SmartBar.app" ]] && rm -rf "$HOME/Applications/SmartBar.app"

  [[ $was_login == 1 ]] && defaults write com.smartbar.bar openAtLogin -bool true
  [[ "${SMARTBAR_OPEN:-1}" == 0 ]] || open "$folder/SmartBar.app"
  say "Done. Smart Bar is open at the edge of your screen." \
    "安装完成。Smart Bar 已经出现在屏幕边缘。" \
    "C’est fait. Smart Bar est ouvert au bord de votre écran."
}

# Everything is in a function, so that a download that breaks off halfway runs nothing at all.
main "$@"
