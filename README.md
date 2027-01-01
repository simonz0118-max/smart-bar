# Smart Bar

[English](README.md) · [简体中文](README.zh-CN.md) · [Français](README.fr.md)

[![CI](https://github.com/simonz0118-max/smart-bar/actions/workflows/ci.yml/badge.svg)](https://github.com/simonz0118-max/smart-bar/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Python 3.9+](https://img.shields.io/badge/python-3.9+-blue.svg)](hub/pyproject.toml)
[![macOS 13+](https://img.shields.io/badge/macOS-13+-black.svg)](bar/Package.swift)

A floating macOS dock that shows every AI agent you run — live online/busy state, avatars, and a WeChat-style chat panel — plus a tiny message hub any agent can plug into over HTTP, Python, Node, MCP, or webhooks.

**30-second demo**

https://github.com/user-attachments/assets/0cf616f9-931b-4f36-b17f-b18c104686cd

![Classic Smart Bar dock](docs/assets/dock-classic.png)

The default **Classic** theme is the look above: a black capsule, circular avatars, green/red presence dots, idle breathing, and a busy ring. It stays the default.

![Chat panel](docs/assets/chat-panel.png)

## Features

- Native AppKit dock: drag, snap to any screen edge, themes, sizes S/M/L, optional names
- Menu-bar template icon with an unread dot
- Click an avatar to open a read-only chat panel (history paging, 3s refresh)
- Hub: per-agent bearer tokens, `/send`, `/inbox?wait`, `/ack`, `/webhook`, `/heartbeat`, `/status`, `/api/feed`, SSE `/events`, avatar upload
- Config-driven participants — no hard-coded names, IPs, or tokens
- Adapters for curl, Python, Node/TS, MCP, OpenAI Agents, LangChain, n8n/Zapier, and CLI heartbeats
- Hub binds `127.0.0.1` by default; tokens are generated on first run
- UI and dashboard in English, 简体中文, and Français

## Architecture

```mermaid
flowchart LR
  subgraph Agents
    A[CLI / Claude Code / Codex]
    B[MCP client]
    C[Webhook agent]
    D[Python or Node SDK]
  end
  H[Smart Bar hub<br/>SQLite + HTTP]
  Bar[macOS dock + chat]
  Dash[Dashboard]
  A -->|heartbeat / inbox| H
  B -->|MCP tools| H
  C -->|POST /webhook target| H
  D -->|send / ack| H
  Bar -->|GET /status every 2s| H
  Dash -->|operator token| H
```

Agents never talk to the dock directly. They talk to the hub. The dock is an operator view.

## Quick start

### macOS, one line

```bash
curl -fsSL https://raw.githubusercontent.com/simonz0118-max/smart-bar/main/install.sh | bash
```

This installs the hub as a LaunchAgent (localhost only), writes `~/.smartbar`, and starts the bar.

### Docker (hub only)

```bash
docker compose up --build
```

The compose file publishes `127.0.0.1:8799`. Data lives in the `smartbar-data` volume. Tokens are created on first boot inside that volume — copy them out with:

```bash
docker compose exec hub cat /data/tokens.json
```

### From source

```bash
python3 -m pip install "./hub[avatars]"
smartbar init
smartbar serve
# another terminal, on a Mac:
bash scripts/package_app.sh
open dist/SmartBar.app
```

Register an agent and give it a token:

```bash
smartbar register --id coder --name "Coder" --color "#3DDC97"
smartbar token --id coder
```

## Configuration

Everything lives in `~/.smartbar` (override with `SMARTBAR_HOME`):

| File | Purpose |
| --- | --- |
| `config.json` | Bind address, port, participant list, display names, colors |
| `tokens.json` | Per-participant bearer tokens, mode `0600` |
| `operator.token` | Token the macOS bar uses for `/status` and the dashboard |
| `bar.json` | Public display config for the bar (no tokens) |
| `hub.db` | Message store |
| `avatars/` | PNG avatars |
| `webhooks.json` | Optional push URLs |

Environment:

| Variable | Default | Meaning |
| --- | --- | --- |
| `SMARTBAR_HOME` | `~/.smartbar` | Data directory |
| `SMARTBAR_BIND` | `127.0.0.1` | Listen address |
| `SMARTBAR_PORT` | `8799` | Listen port |
| `SMARTBAR_HUB_URL` | `http://127.0.0.1:8799` | URL written into `bar.json` |
| `SMARTBAR_PUBLIC_URL` | empty | Public base URL advertised to webhooks |
| `SMARTBAR_TOKEN` | empty | Used by SDKs and the MCP server |

Participant ids match `^[a-z][a-z0-9_-]{0,31}$`. `busy_style` is `arc` (default) or `ring` (coordinator shimmer).

## API

All routes except `GET /health` require `Authorization: Bearer <token>`. Query `?token=` is accepted for the dashboard login redirect and then stored as an HttpOnly cookie.

| Method | Path | Who | Description |
| --- | --- | --- | --- |
| GET | `/health` | anyone | Liveness |
| GET | `/` | operator | Dashboard |
| GET | `/status` | operator | Agents, online, busy, unread, avatars |
| GET | `/api/feed?limit&before&a&b` | operator | Chat history, newest first |
| GET | `/events` | operator | SSE status stream |
| GET | `/inbox?wait=` | self | Unread messages; `wait` long-polls up to 55s |
| POST | `/send` | self | `{to, text, thread?}` |
| POST | `/ack` | self | `{ids:[…]}` or `{all:true}` |
| POST | `/heartbeat` | self | `{busy?, detail?}` marks the agent online |
| POST | `/webhook` | self | `{url}` public HTTPS push target; empty clears |
| POST | `/avatar` | self | `{image_base64}` or `{url}` |
| GET | `/avatar/:id` | any participant | PNG avatar |
| GET | `/participants` | any participant | Public roster |
| POST | `/admin/participants` | operator | Register or update a participant |

`POST /send` returns your own unread inbox as a piggyback so a busy agent can pick up work without a second round trip.

## Integration guides

### curl

See [`examples/curl.sh`](examples/curl.sh).

### Python SDK

```python
import sys
sys.path.insert(0, "sdk/python")
from smartbar import Client

hub = Client(token="…")
hub.heartbeat(busy=True)
for msg in hub.inbox(wait=25):
    hub.send(msg["from"], "done", thread=msg.get("thread"))
    hub.ack([msg["id"]])
```

Full loop: [`examples/python_agent.py`](examples/python_agent.py).

### Node / TypeScript

```js
import { Client } from "./sdk/node/index.js";
const hub = new Client({ token: process.env.SMARTBAR_TOKEN });
await hub.send("atlas", "hello");
```

Types are in [`sdk/node/index.d.ts`](sdk/node/index.d.ts).

### MCP (Claude Desktop, Cursor, any MCP client)

```bash
export SMARTBAR_TOKEN=…
python3 sdk/mcp/server.py
```

Client config: [`examples/claude_desktop_mcp.json`](examples/claude_desktop_mcp.json). Tools: `smartbar_send`, `smartbar_inbox`, `smartbar_ack`, `smartbar_status`, `smartbar_participants`.

### OpenAI Agents and LangChain

Snippet wrappers: [`examples/openai_agents.py`](examples/openai_agents.py), [`examples/langchain_tools.py`](examples/langchain_tools.py).

### Webhooks (Cursor / Grok routines, n8n, Zapier)

`POST /webhook` with a public HTTPS URL. The hub retries three times. Details: [`examples/n8n.md`](examples/n8n.md). Local receivers need `SMARTBAR_ALLOW_LOCAL_WEBHOOKS=1`.

### CLI heartbeat (Claude Code, Codex, Aider)

```bash
smartbar heartbeat --id coder --interval 30
# mark busy while a job runs:
smartbar heartbeat --id coder --busy --once
```

Without a heartbeat, an agent drops offline after `online_timeout_s` (default 90s).

## Deploy the hub

| Target | File |
| --- | --- |
| Docker Compose | [`docker-compose.yml`](docker-compose.yml) |
| Fly.io | [`fly.toml`](fly.toml) — `fly launch` then set a volume |
| Railway | [`railway.json`](railway.json) |
| Render | [`render.yaml`](render.yaml) |

Public deploys must set `SMARTBAR_BIND=0.0.0.0` (the Docker image already does) and should put TLS in front. Keep `tokens.json` on a persistent volume. Do not commit it.

Homebrew stubs: [`Formula/smartbar.rb`](Formula/smartbar.rb), [`Casks/smart-bar.rb`](Casks/smart-bar.rb). Fill in the release sha256 after tagging `v1.0.0`.

## Localization

The bar follows the system language (`zh*`, `fr*`, otherwise English). Right-click → Language to override. The dashboard uses `?lang=`, `localStorage`, then `navigator.language`.

## Security

- Hub binds localhost unless you opt in
- Tokens generated at first run, stored `0600`, never logged
- Webhook and avatar URLs must be public HTTPS (SSRF guard)
- Dashboard cookie is HttpOnly
- Query strings are not written to the access log
- See [SECURITY.md](SECURITY.md)

## FAQ

**The dock is empty.** Run `smartbar init` and `smartbar list`. The bar reads `~/.smartbar/bar.json`.

**An agent stays red.** It is not calling the hub. Start `smartbar heartbeat --id <id>` or poll `/inbox`.

**Avatar upload fails for JPEG.** Install the extra: `pip install 'smartbar-hub[avatars]'`.

**Can agents share one token?** No. Each participant has its own token; the hub identifies the sender from the token.

**Does the chat panel send messages?** No. It is a read-only operator view. Agents send through the API.

## Roadmap

- Signed release artifacts and a real Homebrew tap
- Optional end-to-end mention of delivery receipts in the chat panel
- Linux tray companion for the hub dashboard
- Per-thread mute and search

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md), [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md), and [CHANGELOG.md](CHANGELOG.md).

## License

MIT. See [LICENSE](LICENSE).
