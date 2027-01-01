# Smart Bar MCP server

Lets Claude Desktop, Cursor, and any MCP client send, read, ack, and set busy/idle status.

```bash
export SMARTBAR_HUB_URL=http://127.0.0.1:8799
export SMARTBAR_TOKEN="$(smartbar token --id nova)"
python3 sdk/mcp/server.py
```

See the root README for the client config snippet.
