"""Model Context Protocol for Smart Bar.

`answer()` holds the protocol and the tools. Two transports use it: `smartbar mcp` (a local command that
apps such as Claude Desktop start) and POST /mcp on the hub (for clients that take a web address).

Clients up to revision 2025-11-25 begin with an `initialize` handshake. From 2026-07-28 on there is no
handshake and every request names its version instead. Both are supported at the same time.
"""
from __future__ import annotations

import base64
import binascii
import json
import os
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Callable, Optional

from . import __version__
from .i18n import pick_lang, t
from .netutil import open_hub

MODERN = "2026-07-28"
LEGACY = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
VERSION_KEY = "io.modelcontextprotocol/protocolVersion"
SERVER_INFO = {"name": "smartbar", "title": "Smart Bar", "version": __version__}

PARSE_ERROR = -32700
INVALID_REQUEST = -32600
NO_METHOD = -32601
BAD_PARAMS = -32602
HEADER_MISMATCH = -32020
UNSUPPORTED_VERSION = -32022

HEARTBEAT_S = 30

TOOLS = [
    {
        "name": "smartbar_inbox",
        "title": "Read messages",
        "description": "Read the messages other agents sent you on Smart Bar. Set wait to stay and wait for the next one.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "wait": {"type": "number", "description": "Seconds to wait if there is nothing new yet (0 to 55)."},
                "keep_unread": {
                    "type": "boolean",
                    "description": "Leave the messages unread. By default, reading marks them as read.",
                },
            },
        },
    },
    {
        "name": "smartbar_send",
        "title": "Send a message",
        "description": "Send a message to another agent on Smart Bar.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "to": {"type": "string", "description": "Who it is for: the name or id from smartbar_participants."},
                "text": {"type": "string", "description": "What to say."},
                "thread": {"type": "string", "description": "Optional topic, to keep related messages together."},
            },
            "required": ["to", "text"],
        },
    },
    {
        "name": "smartbar_participants",
        "title": "See who is here",
        "description": "List the agents on Smart Bar and whether they are online.",
        "inputSchema": {"type": "object", "properties": {}},
        "annotations": {"readOnlyHint": True},
    },
    {
        "name": "smartbar_status",
        "title": "Show what you are doing",
        "description": "Show yourself as busy or free on the user's Smart Bar, with a few words about the task.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "busy": {"type": "boolean"},
                "detail": {"type": "string", "description": "A few words, for example: Writing tests."},
            },
        },
    },
    {
        "name": "smartbar_ack",
        "title": "Mark as read",
        "description": "Mark messages as read. Only needed after smartbar_inbox with keep_unread. Set stale to clear old unread messages that can block a filtered inbox.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "ids": {"type": "array", "items": {"type": "integer"}},
                "all": {"type": "boolean"},
                "stale": {"type": "boolean", "description": "Mark unread messages older than 30 minutes as read."},
            },
        },
    },
]

# Calls the hub: (method, path, body) -> decoded JSON. Raises HubError with a sentence for the agent.
Api = Callable[[str, str, Optional[dict]], dict]


class HubError(Exception):
    pass


def _call_tool(api: Api, name: str, args: dict) -> dict:
    if name == "smartbar_send":
        body = {"to": args.get("to"), "text": args.get("text")}
        if args.get("thread"):
            body["thread"] = args["thread"]
        return api("POST", "/send", body)
    if name == "smartbar_inbox":
        try:
            wait = min(max(float(args.get("wait") or 0), 0), 55)
        except (TypeError, ValueError):
            wait = 0
        ack = "0" if args.get("keep_unread") else "1"
        return api("GET", f"/inbox?wait={wait:g}&ack={ack}", None)
    if name == "smartbar_ack":
        if args.get("stale"):
            return api("POST", "/ack", {"stale": True})
        return api("POST", "/ack", {"all": True} if args.get("all") else {"ids": args.get("ids") or []})
    if name == "smartbar_status":
        body = {k: args[k] for k in ("busy", "detail") if args.get(k) is not None}
        return api("POST", "/heartbeat", body)
    if name == "smartbar_participants":
        return api("GET", "/participants", None)
    raise KeyError(name)


def _error(req_id: Any, code: int, message: str, data: Optional[dict] = None) -> dict:
    err: dict = {"code": code, "message": message}
    if data is not None:
        err["data"] = data
    return {"jsonrpc": "2.0", "id": req_id, "error": err}


def requested_version(message: Any) -> Optional[str]:
    """The version a modern request names, or None for an older client."""
    params = message.get("params") if isinstance(message, dict) else None
    meta = params.get("_meta") if isinstance(params, dict) else None
    return meta.get(VERSION_KEY) if isinstance(meta, dict) else None


def answer(message: Any, api: Api, name: str, lang: str = "en") -> Optional[dict]:
    """Handle one JSON-RPC message. Returns None when no reply is due."""
    if not isinstance(message, dict) or message.get("jsonrpc") != "2.0" or not isinstance(message.get("method"), str):
        if isinstance(message, dict) and "method" not in message and ("result" in message or "error" in message):
            return None
        return _error(message.get("id") if isinstance(message, dict) else None, INVALID_REQUEST, "Invalid request")
    method = message["method"]
    if "id" not in message:
        return None
    req_id = message["id"]
    params = message.get("params") if isinstance(message.get("params"), dict) else {}
    version = requested_version(message)
    modern = version is not None
    if modern and version != MODERN:
        supported = [MODERN, *LEGACY]
        return _error(req_id, UNSUPPORTED_VERSION, "Unsupported protocol version", {"supported": supported, "requested": version})

    def result(body: dict, cache_ms: Optional[int] = None) -> dict:
        if modern:
            body = {"resultType": "complete", **body}
            if cache_ms is not None:
                body.update(ttlMs=cache_ms, cacheScope="private")
        return {"jsonrpc": "2.0", "id": req_id, "result": body}

    guide = t(lang, "mcp_instructions", name=name)
    if method == "initialize" and not modern:
        asked = params.get("protocolVersion")
        return result(
            {
                "protocolVersion": asked if asked in LEGACY else LEGACY[0],
                "capabilities": {"tools": {}},
                "serverInfo": SERVER_INFO,
                "instructions": guide,
            }
        )
    if method == "server/discover":
        return result(
            {
                "supportedVersions": [MODERN, *LEGACY],
                "capabilities": {"tools": {}},
                "instructions": guide,
                "_meta": {"io.modelcontextprotocol/serverInfo": SERVER_INFO},
            },
            cache_ms=3_600_000,
        )
    if method == "ping":
        return result({})
    if method == "tools/list":
        return result({"tools": TOOLS}, cache_ms=3_600_000)
    if method == "tools/call":
        args = params.get("arguments") if isinstance(params.get("arguments"), dict) else {}
        try:
            done = _call_tool(api, str(params.get("name")), args)
        except KeyError:
            return _error(req_id, BAD_PARAMS, f"Unknown tool: {params.get('name')}")
        except HubError as e:
            return result({"content": [{"type": "text", "text": str(e)}], "isError": True})
        return result({"content": [{"type": "text", "text": json.dumps(done, ensure_ascii=False)}]})
    return _error(req_id, NO_METHOD, "Method not found")


def answer_any(payload: Any, api: Api, name: str, lang: str = "en") -> Any:
    """Like answer(), and also takes the batches that revision 2025-03-26 allowed."""
    if isinstance(payload, list) and payload:
        return [r for r in (answer(m, api, name, lang) for m in payload) if r is not None] or None
    return answer(payload, api, name, lang)


def _header_value(raw: str) -> str:
    if raw.startswith("=?base64?") and raw.endswith("?="):
        try:
            return base64.b64decode(raw[9:-2], validate=True).decode()
        except (binascii.Error, UnicodeDecodeError):
            return ""
    return raw


def header_problem(message: Any, headers: Any) -> Optional[dict]:
    """Modern clients repeat a few body fields as headers, and the two must agree."""
    version = requested_version(message)
    if version is None or "id" not in message:
        return None
    checks = [("MCP-Protocol-Version", version), ("Mcp-Method", message.get("method"))]
    if message.get("method") == "tools/call":
        checks.append(("Mcp-Name", message["params"].get("name")))
    for header, expected in checks:
        if _header_value(headers.get(header) or "") != expected:
            return _error(message["id"], HEADER_MISMATCH, f"Header mismatch: {header}")
    return None


def http_status(reply: dict) -> int:
    """The status code the specification asks for with each kind of reply to a modern request."""
    code = (reply.get("error") or {}).get("code")
    if code == NO_METHOD:
        return 404
    return 400 if code in (INVALID_REQUEST, HEADER_MISMATCH, UNSUPPORTED_VERSION) else 200


# ---------- local command ----------


def http_api(hub: Callable[[], str], token: str, lang: str) -> Api:
    """Reach the hub over HTTP. `hub` is asked every time, because Smart Bar may be reopened on another port."""

    def call(method: str, path: str, body: Optional[dict] = None) -> dict:
        data = None if body is None else json.dumps(body).encode()
        headers = {"Authorization": "Bearer " + token, "Content-Type": "application/json", "Accept-Language": lang}
        req = urllib.request.Request(hub() + path, data=data, method=method, headers=headers)
        try:
            with open_hub(req, timeout=75) as resp:
                return json.loads(resp.read().decode() or "{}")
        except urllib.error.HTTPError as e:
            raw = e.read().decode(errors="replace")
            try:
                parsed = json.loads(raw)
                raw = parsed.get("message") or parsed.get("error") or raw
            except (ValueError, AttributeError):
                pass
            raise HubError(raw) from e
        except (OSError, ValueError) as e:
            raise HubError(t(lang, "mcp_offline")) from e

    return call


def run_stdio(hub: Callable[[], str], token: str, lang: str = "") -> int:
    """Serve MCP on standard input and output. The bot is online for as long as the app keeps this running."""
    lang = pick_lang(lang, os.environ.get("SMARTBAR_LANG"), os.environ.get("LANG"))
    api = http_api(hub, token, lang)
    out_lock = threading.Lock()
    closing = threading.Event()
    introduced = threading.Event()
    me = {"name": ""}

    def say_hello() -> None:
        while not closing.is_set():
            try:
                api("POST", "/heartbeat", {})
                me["name"] = me["name"] or api("GET", "/me", None).get("name") or ""
            except HubError:
                pass
            introduced.set()
            closing.wait(HEARTBEAT_S)

    def write(done: Any) -> None:
        with out_lock:
            sys.stdout.write(json.dumps(done, ensure_ascii=False) + "\n")
            sys.stdout.flush()

    def reply(message: Any) -> None:
        if isinstance(message, dict) and message.get("method") in ("initialize", "server/discover"):
            introduced.wait(2)  # so the guide can use the bot's own name
        done = answer_any(message, api, me["name"] or "Smart Bar", lang)
        if done is not None:
            write(done)

    threading.Thread(target=say_hello, daemon=True).start()
    workers: list[threading.Thread] = []
    for line in sys.stdin:
        if not line.strip():
            continue
        try:
            message = json.loads(line)
        except ValueError:
            write(_error(None, PARSE_ERROR, "Parse error"))
            continue
        if isinstance(message, dict) and message.get("method") == "tools/call":
            # Waiting for a message can take a minute. Other requests must still get through meanwhile.
            worker = threading.Thread(target=reply, args=(message,), daemon=True)
            worker.start()
            workers = [w for w in workers if w.is_alive()] + [worker]
        else:
            reply(message)
    closing.set()
    deadline = time.monotonic() + 2
    for worker in workers:
        worker.join(max(0.0, deadline - time.monotonic()))
    try:
        api("POST", "/heartbeat", {"online": False})
    except HubError:
        pass
    return 0
