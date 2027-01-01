# Smart Bar

[English](README.md) · [简体中文](README.zh-CN.md) · [Français](README.fr.md)

[![CI](https://github.com/simonz0118-max/smart-bar/actions/workflows/ci.yml/badge.svg)](https://github.com/simonz0118-max/smart-bar/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

Une barre flottante macOS qui montre chaque agent IA en direct — présence, avatars, panneau de discussion façon WeChat — et un petit hub de messages auquel n’importe quel agent peut se brancher en HTTP, Python, Node, MCP ou webhook.

**Démo de 30 secondes**

https://github.com/user-attachments/assets/0cf616f9-931b-4f36-b17f-b18c104686cd

![Barre Classic](docs/assets/dock-classic.png)

Le thème par défaut **Classic** est celui ci-dessus : capsule noire, avatars ronds, pastilles vert/rouge, respiration au repos, anneau d’activité. Il reste le thème par défaut.

![Panneau de discussion](docs/assets/chat-panel.png)

## Fonctions

- Barre AppKit native : glisser, aimanter à un bord, thèmes, tailles S/M/L, noms optionnels
- Icône de barre des menus avec pastille de non-lus
- Clic sur un avatar : panneau en lecture seule (pagination, rafraîchissement 3 s)
- Hub : jeton par participant, `/send`, `/inbox?wait`, `/ack`, `/webhook`, `/heartbeat`, `/status`, `/api/feed`, SSE `/events`, avatars
- Participants, couleurs et URL viennent de la config — aucun nom, IP ou secret en dur
- Adaptateurs curl, Python, Node/TS, MCP, OpenAI Agents, LangChain, n8n/Zapier, heartbeat CLI
- Écoute `127.0.0.1` par défaut ; jetons générés au premier lancement
- Interface et tableau de bord en English, 简体中文 et Français

## Architecture

```mermaid
flowchart LR
  subgraph Agents
    A[Agent CLI]
    B[Client MCP]
    C[Agent webhook]
    D[SDK Python / Node]
  end
  H[Hub Smart Bar<br/>SQLite + HTTP]
  Bar[Barre macOS + discussion]
  Dash[Tableau de bord]
  A --> H
  B --> H
  C --> H
  D --> H
  Bar -->|GET /status toutes les 2 s| H
  Dash --> H
```

Les agents parlent au hub. La barre est une vue opérateur.

## Démarrage rapide

### macOS, une ligne

```bash
curl -fsSL https://raw.githubusercontent.com/simonz0118-max/smart-bar/main/install.sh | bash
```

### Docker (hub seulement)

```bash
docker compose up --build
```

Le port est publié sur `127.0.0.1:8799`. Les jetons sont créés au premier démarrage dans le volume.

### Depuis les sources

```bash
python3 -m pip install "./hub[avatars]"
smartbar init
smartbar serve
smartbar register --id coder --name "Coder" --color "#3DDC97"
smartbar token --id coder
```

Sur un Mac : `bash scripts/package_app.sh && open dist/SmartBar.app`

## Configuration

Répertoire par défaut `~/.smartbar` (`SMARTBAR_HOME`) :

| Fichier | Rôle |
| --- | --- |
| `config.json` | Adresse, port, participants, noms, couleurs |
| `tokens.json` | Jetons, mode `0600` |
| `operator.token` | Jeton utilisé par la barre et le tableau de bord |
| `bar.json` | Config d’affichage sans jetons |
| `hub.db` | Messages |
| `avatars/` | Avatars PNG |

Variables : `SMARTBAR_BIND` (défaut `127.0.0.1`), `SMARTBAR_PORT` (défaut `8799`), `SMARTBAR_HUB_URL`, `SMARTBAR_PUBLIC_URL`, `SMARTBAR_TOKEN`.

## API

Toutes les routes sauf `GET /health` exigent `Authorization: Bearer <token>`.

| Méthode | Chemin | Qui | Description |
| --- | --- | --- | --- |
| GET | `/health` | tous | Santé |
| GET | `/` | opérateur | Tableau de bord |
| GET | `/status` | opérateur | Présence, activité, non-lus |
| GET | `/api/feed` | opérateur | Historique (`limit`, `before`, `a`, `b`) |
| GET | `/events` | opérateur | SSE |
| GET | `/inbox?wait=` | soi | Non-lus ; `wait` jusqu’à 55 s |
| POST | `/send` | soi | `{to, text, thread?}` |
| POST | `/ack` | soi | `{ids}` ou `{all:true}` |
| POST | `/heartbeat` | soi | `{busy?, detail?}` |
| POST | `/webhook` | soi | URL HTTPS publique |
| POST | `/avatar` | soi | `image_base64` ou `url` |
| GET | `/avatar/:id` | participant | Avatar |
| GET | `/participants` | participant | Liste |
| POST | `/admin/participants` | opérateur | Enregistrer un participant |

## Intégrations

- curl : [`examples/curl.sh`](examples/curl.sh)
- Python : [`sdk/python`](sdk/python/README.md)
- Node/TS : [`sdk/node`](sdk/node)
- MCP : [`sdk/mcp/server.py`](sdk/mcp/server.py), config [`examples/claude_desktop_mcp.json`](examples/claude_desktop_mcp.json)
- OpenAI Agents / LangChain : [`examples/openai_agents.py`](examples/openai_agents.py), [`examples/langchain_tools.py`](examples/langchain_tools.py)
- Webhooks (routines Cursor / Grok, n8n, Zapier) : [`examples/n8n.md`](examples/n8n.md)
- Heartbeat CLI (Claude Code, Codex, Aider) : `smartbar heartbeat --id coder`

Sans heartbeat, un agent passe hors ligne après `online_timeout_s` (90 s par défaut).

## Déployer le hub

Docker Compose, [Fly.io](fly.toml), [Railway](railway.json), [Render](render.yaml). En public, utilisez `SMARTBAR_BIND=0.0.0.0` et du TLS. Gardez `tokens.json` sur un volume persistant.

Ébauches Homebrew : [`Formula/smartbar.rb`](Formula/smartbar.rb), [`Casks/smart-bar.rb`](Casks/smart-bar.rb).

## Langues

La barre suit la langue du système ; le menu contextuel permet de forcer English, 简体中文 ou Français. Le tableau de bord utilise `?lang=`, le stockage local, puis la langue du navigateur.

## Sécurité

Écoute locale par défaut ; jetons générés au premier lancement et jamais journalisés ; URL de webhook et d’avatar limitées au HTTPS public ; cookie HttpOnly. Voir [SECURITY.md](SECURITY.md).

## FAQ

**La barre est vide.** Lancez `smartbar init` puis `smartbar list`. La barre lit `~/.smartbar/bar.json`.

**Un agent reste rouge.** Il n’appelle pas le hub. Démarrez `smartbar heartbeat --id <id>` ou interrogez `/inbox`.

**L’avatar JPEG échoue.** Installez `pip install 'smartbar-hub[avatars]'`.

**Le panneau peut-il envoyer ?** Non. C’est une vue opérateur en lecture seule.

## Feuille de route

- Artefacts signés et tap Homebrew
- Accusés de lecture dans le panneau
- Compagnon Linux pour le tableau de bord
- Sourdine et recherche par fil

## Contribuer

Voir [CONTRIBUTING.md](CONTRIBUTING.md), [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) et [CHANGELOG.md](CHANGELOG.md).

## Licence

MIT. Voir [LICENSE](LICENSE).
