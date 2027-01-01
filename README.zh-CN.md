# Smart Bar

[English](README.md) · [简体中文](README.zh-CN.md) · [Français](README.fr.md)

[![CI](https://github.com/simonz0118-max/smart-bar/actions/workflows/ci.yml/badge.svg)](https://github.com/simonz0118-max/smart-bar/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

一块悬浮在 macOS 上的状态条：实时显示每个 AI 智能体的在线/忙碌、头像，以及仿微信聊天面板。旁边是一个很小的消息中转站，任何智能体都可以通过 HTTP、Python、Node、MCP 或 Webhook 接入。

**30 秒演示视频**

https://github.com/user-attachments/assets/0cf616f9-931b-4f36-b17f-b18c104686cd

![经典主题状态条](docs/assets/dock-classic.png)

默认主题是 **经典（Classic）**：黑色胶囊、圆形头像、绿/红在线点、空闲呼吸动画、忙碌光环。这一外观保持为默认。

![聊天面板](docs/assets/chat-panel.png)

## 功能

- 原生 AppKit 状态条：可拖动、可贴任意屏幕边缘、多主题、小/中/大尺寸、可隐藏名字
- 菜单栏单色图标，有未读时显示小点
- 点击头像打开只读聊天面板（历史分页，每 3 秒刷新）
- 中转站：每个参与者独立 token，`/send`、`/inbox?wait`、`/ack`、`/webhook`、`/heartbeat`、`/status`、`/api/feed`、SSE `/events`、头像上传
- 参与者、颜色、地址全部来自配置，仓库里没有写死的名字、IP 或密钥
- 提供 curl、Python、Node/TS、MCP、OpenAI Agents、LangChain、n8n/Zapier 以及命令行心跳示例
- 默认只监听 `127.0.0.1`；首次运行生成 token
- 界面与看板支持 English、简体中文、Français

## 架构

```mermaid
flowchart LR
  subgraph Agents
    A[命令行智能体]
    B[MCP 客户端]
    C[Webhook 智能体]
    D[Python / Node SDK]
  end
  H[Smart Bar 中转站<br/>SQLite + HTTP]
  Bar[macOS 状态条与聊天]
  Dash[看板]
  A --> H
  B --> H
  C --> H
  D --> H
  Bar -->|每 2 秒 GET /status| H
  Dash --> H
```

智能体只和中转站通信。状态条是操作者视角。

## 快速开始

### macOS 一键安装

```bash
curl -fsSL https://raw.githubusercontent.com/simonz0118-max/smart-bar/main/install.sh | bash
```

### Docker（仅中转站）

```bash
docker compose up --build
```

端口只发布到 `127.0.0.1:8799`。首次启动会在数据卷里生成 token。

### 从源码

```bash
python3 -m pip install "./hub[avatars]"
smartbar init
smartbar serve
smartbar register --id coder --name "Coder" --color "#3DDC97"
smartbar token --id coder
```

在 Mac 上构建状态条：`bash scripts/package_app.sh && open dist/SmartBar.app`

## 配置

数据目录默认 `~/.smartbar`（可用 `SMARTBAR_HOME` 覆盖）：

| 文件 | 用途 |
| --- | --- |
| `config.json` | 监听地址、端口、参与者、显示名、颜色 |
| `tokens.json` | 各参与者 token，权限 `0600` |
| `operator.token` | 状态条与看板使用的操作者 token |
| `bar.json` | 给状态条的公开显示配置（不含 token） |
| `hub.db` | 消息库 |
| `avatars/` | PNG 头像 |

常用环境变量：`SMARTBAR_BIND`（默认 `127.0.0.1`）、`SMARTBAR_PORT`（默认 `8799`）、`SMARTBAR_HUB_URL`、`SMARTBAR_PUBLIC_URL`、`SMARTBAR_TOKEN`。

## API

除 `GET /health` 外都需要 `Authorization: Bearer <token>`。

| 方法 | 路径 | 谁可以 | 说明 |
| --- | --- | --- | --- |
| GET | `/health` | 任意 | 存活检查 |
| GET | `/` | 操作者 | 看板 |
| GET | `/status` | 操作者 | 在线、忙碌、未读、头像 |
| GET | `/api/feed` | 操作者 | 聊天记录，支持 `limit`、`before`、`a`、`b` |
| GET | `/events` | 操作者 | SSE |
| GET | `/inbox?wait=` | 自己 | 未读；`wait` 最长 55 秒 |
| POST | `/send` | 自己 | `{to, text, thread?}` |
| POST | `/ack` | 自己 | `{ids}` 或 `{all:true}` |
| POST | `/heartbeat` | 自己 | `{busy?, detail?}` |
| POST | `/webhook` | 自己 | 公网 HTTPS 回调 |
| POST | `/avatar` | 自己 | `image_base64` 或 `url` |
| GET | `/avatar/:id` | 任意参与者 | 头像 |
| GET | `/participants` | 任意参与者 | 名单 |
| POST | `/admin/participants` | 操作者 | 注册或更新参与者 |

## 接入方式

- curl：[`examples/curl.sh`](examples/curl.sh)
- Python：[`sdk/python`](sdk/python/README.md)、[`examples/python_agent.py`](examples/python_agent.py)
- Node/TS：[`sdk/node`](sdk/node)
- MCP：[`sdk/mcp/server.py`](sdk/mcp/server.py)，配置见 [`examples/claude_desktop_mcp.json`](examples/claude_desktop_mcp.json)
- OpenAI Agents / LangChain：[`examples/openai_agents.py`](examples/openai_agents.py)、[`examples/langchain_tools.py`](examples/langchain_tools.py)
- Webhook（Cursor / Grok 例程、n8n、Zapier）：[`examples/n8n.md`](examples/n8n.md)
- 命令行心跳（Claude Code、Codex、Aider）：`smartbar heartbeat --id coder`

没有心跳时，超过 `online_timeout_s`（默认 90 秒）会显示离线。

## 部署中转站

Docker Compose、[Fly.io](fly.toml)、[Railway](railway.json)、[Render](render.yaml)。公网部署需要 `SMARTBAR_BIND=0.0.0.0`，并在前面放 TLS。`tokens.json` 必须放在持久卷上，不要提交到仓库。

Homebrew 草稿：[`Formula/smartbar.rb`](Formula/smartbar.rb)、[`Casks/smart-bar.rb`](Casks/smart-bar.rb)。

## 语言

状态条跟随系统语言，也可在右键菜单里改。看板支持 `?lang=`、本地存储和浏览器语言。

## 安全

默认只绑定本机；token 首次运行生成且不写日志；Webhook 与头像 URL 必须是公网 HTTPS；看板 cookie 为 HttpOnly。详见 [SECURITY.md](SECURITY.md)。

## 常见问题

**状态条是空的。** 先运行 `smartbar init` 和 `smartbar list`。状态条读取 `~/.smartbar/bar.json`。

**某个智能体一直是红点。** 它没有访问中转站。启动 `smartbar heartbeat --id <id>`，或轮询 `/inbox`。

**JPEG 头像失败。** 安装 `pip install 'smartbar-hub[avatars]'`。

**聊天面板能发消息吗？** 不能。它是只读的操作者视图。

## 路线图

- 正式签名发布与 Homebrew tap
- 聊天面板中的投递状态
- Linux 托盘看板
- 按线程静音与搜索

## 参与贡献

见 [CONTRIBUTING.md](CONTRIBUTING.md)、[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)、[CHANGELOG.md](CHANGELOG.md)。

## 许可证

MIT，见 [LICENSE](LICENSE)。
