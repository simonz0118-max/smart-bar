# Security

## Supported versions

The latest `main` branch and the latest tagged release receive security fixes.

## Reporting

Please do not open a public issue for a vulnerability. Use GitHub private vulnerability reporting on this repository, or contact the owner through GitHub.

Include the affected component (hub, bar, SDK, install script), impact, and a reproduction that does not contain live tokens.

## Defaults

- The hub binds `127.0.0.1` unless you turn on Nearby Devices or set `SMARTBAR_BIND`.
- Tokens are created on first run and stored in `tokens.json` with mode `0600`. The Mac app reads its own key from `operator.token`, also mode `0600`.
- An invite link can add one bot. Treat it like a password until that bot has joined. Invites live in `invites.json`.
- A nearby Mac can ask to pair. The hub lets it in only after someone on this Mac approves.
- The access log records the path, not the query string.
- Webhook and remote avatar URLs must be public HTTPS addresses.
- Docker Compose publishes the hub on localhost only.
- Optional Ed25519 signatures prove a task came from a sender whose public key you pinned. Hub-side verification is a convenience; receivers should still verify. Private signing keys stay in `~/.smartbar/keys` with mode `0600`. See [docs/signing.md](docs/signing.md).

If you expose the hub beyond localhost, put TLS in front, keep the data volume private, and rotate tokens with `smartbar token --id <id> --rotate`.
