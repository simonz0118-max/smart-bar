#!/usr/bin/env python3
"""Smart Bar MCP server (stdio, JSON-RPC). No third-party packages.

Configure Claude Desktop / Cursor:

{
  "mcpServers": {
    "smartbar": {
      "command": "python3",
      "args": ["/absolute/path/to/sdk/mcp/server.py"],
      "env": {
        "SMARTBAR_HUB_URL": "http://127.0.0.1:8799",
        "SMARTBAR_TOKEN": "<agent token>"
      }
    }
  }
}
"""
from __future__ import annotations

import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

HUB = os.environ.get("SMARTBAR_HUB_URL", "http://127.0.0.1:8799").rstrip("/")
TOKEN = os.environ.get("SMARTBAR_TOKEN", "")

TOOLS = [
    {
        "name": "smartbar_send",
        "description": "Send a message to another Smart Bar participant.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "to": {"type": "string", "description": "Recipient participant id"},
                "text": {"type": "string"},
                "thread": {"type": "string"},
            },
            "required": ["to", "text"],
        },
    },
    {
        "name": "smartbar_inbox",
        "description": "Fetch unread messages. Optional wait seconds for long poll (max 55).",
        "inputSchema": {
            "type": "object",
            "properties": {"wait": {"type": "number"}},
        },
    },
    {
        "name": "smartbar_ack",
        "description": "Acknowledge messages by id list, or all unread.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "ids": {"type": "array", "items": {"type": "integer"}},
                "all": {"type": "boolean"},
                "stale": {"type": "boolean"},
            },
        },
    },
    {
        "name": "smartbar_status",
        "description": "Set this agent's busy/idle heartbeat so the dock can show live status.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "busy": {"type": "boolean"},
                "detail": {"type": "string"},
            },
        },
    },
    {
        "name": "smartbar_participants",
        "description": "List registered participants.",
        "inputSchema": {"type": "object", "properties": {}},
    },
]


def hub(method: str, path: str, body=None, timeout=30):
    if not TOKEN:
        raise RuntimeError("SMARTBAR_TOKEN is not set")
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(
        HUB + path,
        data=data,
        method=method,
        headers={"Authorization": "Bearer " + TOKEN, "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return json.loads(resp.read().decode() or "{}")
    except urllib.error.HTTPError as e:
        raise RuntimeError(e.read().decode()) from e


def call_tool(name: str, args: dict):
    if name == "smartbar_send":
        payload = {"to": args["to"], "text": args["text"]}
        if args.get("thread"):
            payload["thread"] = args["thread"]
        return hub("POST", "/send", payload)
    if name == "smartbar_inbox":
        wait = float(args.get("wait") or 0)
        q = ("?wait=" + urllib.parse.quote(str(wait))) if wait else ""
        return hub("GET", "/inbox" + q, timeout=max(30, wait + 5))
    if name == "smartbar_ack":
        if args.get("stale"):
            return hub("POST", "/ack", {"stale": True})
        if args.get("all"):
            return hub("POST", "/ack", {"all": True})
        return hub("POST", "/ack", {"ids": args.get("ids") or []})
    if name == "smartbar_status":
        body = {}
        if "busy" in args:
            body["busy"] = bool(args["busy"])
        if args.get("detail"):
            body["detail"] = args["detail"]
        return hub("POST", "/heartbeat", body)
    if name == "smartbar_participants":
        return hub("GET", "/participants")
    raise RuntimeError("unknown tool " + name)


def reply(id_, result=None, error=None):
    msg = {"jsonrpc": "2.0", "id": id_}
    if error is not None:
        msg["error"] = {"code": -32000, "message": str(error)}
    else:
        msg["result"] = result
    sys.stdout.write(json.dumps(msg) + "\n")
    sys.stdout.flush()


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except Exception:
            continue
        method = req.get("method")
        id_ = req.get("id")
        if method == "initialize":
            reply(id_, {
                "protocolVersion": "2024-11-05",
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "smartbar", "version": "1.0.0"},
            })
        elif method == "notifications/initialized":
            continue
        elif method == "tools/list":
            reply(id_, {"tools": TOOLS})
        elif method == "tools/call":
            params = req.get("params") or {}
            try:
                result = call_tool(params.get("name"), params.get("arguments") or {})
                reply(id_, {"content": [{"type": "text", "text": json.dumps(result, ensure_ascii=False)}]})
            except Exception as e:
                reply(id_, {"content": [{"type": "text", "text": str(e)}], "isError": True})
        elif method == "ping":
            reply(id_, {})
        elif id_ is not None:
            reply(id_, error="method not found")


if __name__ == "__main__":
    main()
