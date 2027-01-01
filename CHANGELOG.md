# Changelog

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
