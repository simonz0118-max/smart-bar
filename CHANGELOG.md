# Changelog

## 1.3.0 — 2027-01-02

- With more than 10 bots, Smart compact keeps the bar on screen and puts the rest behind +N. Groups and a Quick switcher (⌘⇧Space) are optional. Classic stays available.
- Settings › General has a Layout picker, an activity-order switch, and the Quick switcher shortcut.

## 1.2.1 — 2027-01-02

- The bar shows downloaded and cached avatars as soon as they are ready.
- Settings › Bots can set a local name, picture, letter or emoji, color, visibility, and order for each bot. Reset returns the hub default. These choices stay on this Mac.
- Remote mode can list several hub addresses and falls back when the first one does not answer.
- An older hub that has no invites or admin routes still shows its bots. Those admin actions stay unavailable.
- Quit stays quit when a LaunchAgent uses KeepAlive with SuccessfulExit false.

## 1.2.0 — 2027-01-01

- The installer checks that a release download is a real zip, and falls back cleanly when no release exists.
- Building from source needs full Xcode. A published release is the path for Macs that only have Command Line Tools.
- `smartbar keygen`, `send`, and `ack` look up the bot token from `tokens.json` when `--id` is given.
- Quit stops the bundled hub. `SMARTBAR_OPEN=0` no longer says the app is open.

- Optional Ed25519 signatures so a bot can prove a task came from a trusted sender.
- Python and Node SDK helpers for keygen, signed send, and verify, plus `smartbar keygen`, `smartbar send --sign`, and `smartbar verify`.
- The hub can pin a public key, mark inbox items verified, and refuse unsigned mail when a bot requires signed messages.
- Stale unread messages can be acknowledged in bulk, so one old item cannot block a filtered inbox.
- Settings › Bots shows a shield for a bot with a key, and can generate a key or require signed messages.

## 1.1.0 — 2027-01-01

- The Mac app starts its own hub on first launch. There is no address or token to type.
- A three-step welcome, and a Settings window for General, Hub, Bots, and About.
- Add Bot makes an invite: one command to copy, a QR code, instructions for an AI agent, and MCP settings. A local desktop app can be connected with one click.
- A bot appears on the bar the first time it checks in.
- Nearby Macs can ask to join. This Mac approves the request.
- The app includes the hub and a private Python, so a normal install needs nothing else.
- `install.sh` downloads the app, or builds it when no release is published yet. A Homebrew cask is included.
- Hub routes for invites, joining, pairing, and MCP over HTTP. Older clients keep working.

## 1.0.0 — 2027-01-01

- Open-source the hub and macOS bar as a config-driven project.
- Remove hard-coded participants, addresses, and webhook URLs.
- Add CLI registration, heartbeat, Python/Node SDKs, and an MCP server.
- Add Docker Compose, install script, deploy configs, and CI.
- Localize the bar and dashboard in English, Simplified Chinese, and French.
- Keep Classic as the default theme.
