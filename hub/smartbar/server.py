"""Smart Bar hub over HTTP: inbox, presence, invites, MCP, and the dashboard."""
from __future__ import annotations

import base64
import errno
import json
import os
import re
import select
import signal
import socket
import sys
import threading
import time
import traceback
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Optional

from . import __version__, core, join, mcp
from . import avatar as av
from .bonjour import Announcer
from .config import (
    DEFAULT_BIND,
    DEFAULT_PORT,
    LOOPBACK_HOSTS,
    in_container,
    init_home,
    load_config,
    load_json,
    public_url,
    save_config,
    save_json,
    webhooks_path,
    write_launcher,
)
from .core import Problem, iso, log, open_db, reload_runtime
from .i18n import pick_lang, t
from .netutil import (
    bonjour_hostname,
    fetch_https_image,
    is_private_address,
    lan_address,
    open_hub,
    safe_public_https_url,
)

__all__ = ["HubHandler", "HubServer", "Network", "network", "open_db", "reload_runtime", "serve"]

MAX_BODY = 256 * 1024
AVATAR_BODY = 3 * 1024 * 1024
EVERYWHERE = "0.0.0.0"
SPARE_PORTS = 20
HOST_RE = re.compile(r"^(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9._-]+)(:\d{1,5})?$")
PAGE_HEADERS = [
    ("Content-Security-Policy", "default-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self' data:"),
    ("Referrer-Policy", "no-referrer"),
]


class HubServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


class Network:
    """Where the hub listens. It can move between this computer only and the whole local network while running."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._server: Optional[HubServer] = None
        self._address = ("", 0.0)
        self.bind = DEFAULT_BIND
        self.port = DEFAULT_PORT
        self.locked = False
        self.announcer = Announcer()

    def open(self, bind: str, port: int, locked: bool = False) -> None:
        self._listen(bind, port)
        self.locked = locked
        core.set_port(self.port)
        self._announce()

    def _listen(self, bind: str, port: int) -> None:
        server = HubServer((bind, port), HubHandler)
        self._server = server
        self.bind = bind
        self.port = server.server_address[1]
        threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.2}, daemon=True).start()

    def close(self) -> None:
        self.announcer.stop()
        if self._server:
            self._server.shutdown()
            self._server.server_close()
            self._server = None

    @property
    def nearby(self) -> bool:
        return self.bind not in LOOPBACK_HOSTS

    def set_nearby(self, on: bool) -> None:
        if on == self.nearby:
            return
        if self.locked or self._server is None:
            raise Problem(409, "network access is set at launch", "bind_locked")
        with self._lock:
            before, after = self.bind, EVERYWHERE if on else DEFAULT_BIND
            self._server.shutdown()
            self._server.server_close()
            try:
                self._listen(after, self.port)
            except OSError:
                self._listen(before, self.port)
                raise
        self._announce()

    def _announce(self) -> None:
        if self.nearby and not in_container() and os.environ.get("SMARTBAR_BONJOUR") != "0":
            self.announcer.start(core.hub_name(), self.port, {"v": "1", "version": __version__})
        else:
            self.announcer.stop()

    def nearby_url(self) -> Optional[str]:
        """The address for other devices on this network. A container only knows its own inner address, so it has none."""
        if not self.nearby or in_container():
            return None
        address, checked = self._address
        if time.monotonic() - checked > 15 or not checked:
            address = lan_address()
            self._address = (address, time.monotonic())
        return f"http://{address}:{self.port}" if address else None

    def status(self) -> dict:
        return {
            "nearby": self.nearby,
            "nearby_locked": self.locked,
            "nearby_url": self.nearby_url(),
            "bonjour": self.announcer.state,
            "port": self.port,
        }


network = Network()


def dashboard_html() -> str:
    path = os.path.join(os.path.dirname(__file__), "dashboard.html")
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except Exception:
        return "<h1>Smart Bar</h1>"


def _first(qs: dict, key: str) -> Optional[str]:
    return (qs.get(key) or [None])[0]


def _number(raw: Any, default: float) -> float:
    try:
        return float(raw)
    except (TypeError, ValueError):
        return default


class HubHandler(BaseHTTPRequestHandler):
    server_version = "smartbar-hub/" + __version__
    sys_version = ""
    protocol_version = "HTTP/1.1"
    timeout = 120

    # ---------- plumbing ----------

    def log_message(self, fmt, *args):
        """Log what went wrong. Healthy polling would otherwise write a line every two seconds, forever."""
        status = str(args[1]) if len(args) > 1 else ""
        if status.startswith(("1", "2", "3")) and os.environ.get("SMARTBAR_VERBOSE") != "1":
            return
        path = urllib.parse.urlparse(self.path).path if getattr(self, "path", "") else ""
        # These paths contain a secret.
        path = re.sub(r"^/(join|pair)/.+", r"/\1/…", path)
        log(self.client_address[0], self.command or "", path, status)

    def _send(self, code, body, ctype="application/json; charset=utf-8", extra=None):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False)
        if isinstance(body, str):
            body = body.encode()
        self.send_response(code)
        if body or code != 202:
            self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        for k, v in extra or []:
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _page(self, code: int, body: str) -> None:
        self._send(code, body, "text/html; charset=utf-8", PAGE_HEADERS)

    def _problem(self, p: Problem, qs: Optional[dict] = None) -> None:
        lang = self._lang(qs or {})
        out: dict = {"error": p.error, **p.extra}
        if p.key:
            values = {k: t(lang, "nobody") if v is None else v for k, v in p.values.items()}
            out["message"] = t(lang, p.key, **values)
        self._send(p.status, out)

    def _lang(self, qs: dict) -> str:
        return pick_lang(_first(qs, "lang"), self.headers.get("Accept-Language"))

    def _wants_page(self) -> bool:
        return "text/html" in (self.headers.get("Accept") or "")

    def _body(self):
        """The request body as a dict. None if it cannot be read."""
        try:
            n = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            n = -1
        lim = AVATAR_BODY if urllib.parse.urlparse(self.path).path == "/avatar" else MAX_BODY
        if n < 0 or n > lim:
            # The rest of the body is still on its way, so this connection cannot be reused.
            self.close_connection = True
            return None
        raw = self.rfile.read(n) if n else b""
        if not raw:
            return {}
        ct = self.headers.get("Content-Type", "")
        try:
            if "application/x-www-form-urlencoded" in ct:
                return {k: v[0] for k, v in urllib.parse.parse_qs(raw.decode()).items()}
            return json.loads(raw.decode())
        except Exception:
            return None

    def _auth(self, qs):
        h = self.headers.get("Authorization", "")
        tok = h[7:].strip() if h.lower().startswith("bearer ") else None
        src = "header"
        if not tok and qs.get("token"):
            tok = qs["token"][0]
            src = "query"
        if not tok:
            ck = self.headers.get("Cookie", "")
            m = re.search(r"(?:^|;\s*)smartbar=([^;]+)", ck)
            if m:
                tok = urllib.parse.unquote(m.group(1))
                src = "cookie"
        return core.who(tok), tok, src

    def _base_url(self) -> str:
        """The address this client used to reach the hub. It works for them, so it goes into what they are given."""
        public = public_url(core.cfg())
        host = (self.headers.get("X-Forwarded-Host") or self.headers.get("Host") or "").split(",")[0].strip()
        if not HOST_RE.match(host):
            return public or str(core.cfg().get("hub_url"))
        if public and urllib.parse.urlparse(public).netloc == host:
            return public
        proto = (self.headers.get("X-Forwarded-Proto") or "http").split(",")[0].strip().lower()
        return f"{'https' if proto == 'https' else 'http'}://{host}"

    def _client_gone(self) -> bool:
        try:
            ready, _, _ = select.select([self.connection], [], [], 0)
            return bool(ready) and self.connection.recv(1, socket.MSG_PEEK) == b""
        except (OSError, ValueError):
            return True

    def _need_user(self, user: Optional[str]) -> str:
        if not user:
            raise Problem(401, "unauthorized", "unauthorized")
        return user

    def _need_operator(self, user: Optional[str]) -> str:
        if not core.is_operator(self._need_user(user)):
            raise Problem(403, "operator only", "operator_only")
        return user  # type: ignore[return-value]

    def _handle(self, route) -> None:
        u = urllib.parse.urlparse(self.path)
        try:
            qs = urllib.parse.parse_qs(u.query)
        except ValueError:
            qs = {}
        try:
            core.refresh_runtime()
            route(u.path, qs)
        except Problem as p:
            self._problem(p, qs)
        except (BrokenPipeError, ConnectionResetError, TimeoutError):
            self.close_connection = True
        except Exception:
            log("error", self.command, u.path.split("/")[1][:20], traceback.format_exc())
            self.close_connection = True
            try:
                self._send(500, {"error": "server error"})
            except OSError:
                pass

    def do_GET(self):
        self._handle(self._get)

    def do_POST(self):
        self._handle(self._post)

    def do_DELETE(self):
        self._handle(self._delete)

    # ---------- GET ----------

    def _get(self, p: str, qs: dict) -> None:
        if p == "/health":
            return self._send(200, {"ok": True, "service": "smartbar-hub", "version": __version__})
        if p.startswith("/join/"):
            return self._open_invite(p[len("/join/"):].strip("/"), qs)
        if p.startswith("/pair/"):
            state = core.pairing.check(p[len("/pair/"):], _first(qs, "secret") or "")
            if state is None:
                raise Problem(404, "not found", "pairing_gone")
            return self._send(200, state)
        user, tok, src = self._auth(qs)
        if p == "/":
            return self._dashboard(user, tok, src, qs)
        if not user and self._wants_page():
            lang = self._lang(qs)
            return self._page(404, join.message_page("Smart Bar", t(lang, "not_found"), lang))
        self._need_user(user)
        core.touch(user)
        if p == "/mcp":
            return self._mcp_stream(user)
        if p == "/me":
            me = core.pmap()[user]
            return self._send(
                200,
                {
                    "id": user,
                    "name": me["name"],
                    "role": me["role"],
                    "hub": core.hub_name(),
                    "has_key": bool(me.get("public_key")),
                    "signed_only": bool(me.get("signed_only")),
                    "public_key": me.get("public_key") or "",
                },
            )
        if p == "/inbox":
            return self._inbox(user, qs)
        if p == "/participants":
            return self._send(200, {"participants": core.roster()})
        if p.startswith("/avatar/"):
            name = p[len("/avatar/"):].strip("/").lower()
            if name not in core.pmap():
                raise Problem(404, "unknown participant", "unknown_bot")
            if not av.has_avatar(name):
                raise Problem(404, "no avatar")
            with open(av.avatar_path(name), "rb") as f:
                return self._send(200, f.read(), "image/png")
        if p in ("/status", "/api/feed", "/events", "/invites"):
            self._need_operator(user)
        if p == "/status":
            return self._send(200, core.status_obj(network.status()))
        if p == "/api/feed":
            limit = int(min(max(_number(_first(qs, "limit"), 200), 1), 500))
            before = int(_number(_first(qs, "before"), 0)) or None
            return self._send(200, {"feed": core.feed(limit, _first(qs, "a"), _first(qs, "b"), before)})
        if p == "/events":
            return self._events()
        raise Problem(404, "not found", "not_found")

    def _dashboard(self, user: Optional[str], tok: Optional[str], src: str, qs: dict) -> None:
        if not core.is_operator(user):
            lang = self._lang(qs)
            if self._wants_page():
                return self._page(401, join.message_page(t(lang, "dashboard_title"), t(lang, "dashboard_body"), lang))
            return self._send(401, "operator token required", "text/plain; charset=utf-8")
        if src == "query":
            secure = (
                self.headers.get("X-Forwarded-Proto", "").lower() == "https"
                or self.headers.get("X-Scheme", "").lower() == "https"
            )
            cookie = (
                f"smartbar={urllib.parse.quote(tok or '')}; Path=/; HttpOnly; SameSite=Lax; Max-Age=31536000"
                + ("; Secure" if secure else "")
            )
            lang = _first(qs, "lang")
            target = "/?lang=" + lang if lang in ("en", "zh", "fr") else "/"
            return self._send(302, "", "text/plain", [("Location", target), ("Set-Cookie", cookie)])
        return self._page(200, dashboard_html())

    def _inbox(self, user: str, qs: dict) -> None:
        rows = core.wait_for_messages(user, _number(_first(qs, "wait"), 0), self._client_gone)
        take = (_first(qs, "ack") or "").lower() in ("1", "true", "yes")
        if take and rows and self._client_gone():
            # Nobody is there to read them any more, so they stay unread for the next visit.
            self.close_connection = True
            return
        self._send(200, {"messages": rows})
        if take and rows:
            core.ack(user, [r["id"] for r in rows])

    def _stream_headers(self) -> None:
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Accel-Buffering", "no")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True

    def _events(self) -> None:
        self._stream_headers()
        t0 = core.now()
        while core.now() - t0 < 600:
            seen = core.version()
            data = json.dumps({"status": core.status_obj(network.status())}, ensure_ascii=False)
            self.wfile.write(f"data: {data}\n\n".encode())
            self.wfile.flush()
            core.wait_for_news(seen, 10)
            if self._client_gone():
                return
            time.sleep(0.2)

    def _mcp_stream(self, user: str) -> None:
        """Clients before 2026-07-28 keep this stream open for as long as they run, which tells us the bot is there."""
        if "text/event-stream" not in (self.headers.get("Accept") or ""):
            return self._send(405, {"error": "method not allowed"}, extra=[("Allow", "POST")])
        self._stream_headers()
        try:
            while True:
                core.touch(user, core.MCP_ONLINE_S)
                self.wfile.write(b": here\n\n")
                self.wfile.flush()
                ready, _, _ = select.select([self.connection], [], [], 20)
                if ready:
                    break
        finally:
            core.leave(user)

    def _open_invite(self, code: str, qs: dict) -> None:
        kind = join.wanted_format(_first(qs, "format"), self.headers.get("Accept") or "")
        address = self.client_address[0]
        inv, expired = (None, False)
        slow = core.invites.too_many_wrong(address)
        if not slow:
            inv, expired = core.invites.find(code)
        if inv is None:
            if not slow:
                core.invites.note_wrong(address)
            lang = self._lang(qs)
            key = "slow_down" if slow else "invite_expired" if expired else "invite_missing"
            status = 429 if slow else 410 if expired else 404
            if kind == "sh":
                return self._send(200, join.failed_script(t(lang, key)), "text/x-shellscript; charset=utf-8")
            if kind == "html":
                return self._page(status, join.message_page(t(lang, "page_error_title"), t(lang, key), lang))
            raise Problem(status, key.replace("_", " "), key)
        lang = pick_lang(_first(qs, "lang"), inv.get("lang"), self.headers.get("Accept-Language"))
        base = self._base_url()
        if kind == "html":
            return self._page(200, join.invite_page(inv, base, lang))
        if kind == "json":
            return self._send(200, self._welcome(inv, base, lang))
        hubs = [base]
        if base == network.nearby_url() and bonjour_hostname():
            hubs.append(f"http://{bonjour_hostname()}:{network.port}")
        return self._send(200, join.join_script(inv, hubs, lang), "text/x-shellscript; charset=utf-8")

    def _welcome(self, inv: dict, base: str, lang: str) -> dict:
        return {
            "ok": True,
            "id": inv["id"],
            "name": inv["name"],
            "token": inv["token"],
            "hub_url": base,
            "instructions": join.instructions(inv, base, lang),
        }

    # ---------- POST ----------

    def _post(self, p: str, qs: dict) -> None:
        body = self._body()
        if p == "/mcp":
            return self._mcp(qs, body)
        if not isinstance(body, dict):
            raise Problem(400, "bad body", "bad_body")
        if p == "/join":
            return self._accept_invite(body, qs)
        if p == "/pair":
            return self._ask_to_pair(body)
        user, _tok, _src = self._auth(qs)
        self._need_user(user)
        core.touch(user)
        if p == "/send":
            return self._send(200, core.send(user, body))
        if p == "/ack":
            ids = body.get("ids")
            if ids is None and body.get("id") is not None:
                ids = [body.get("id")]
            older = body.get("older_than")
            stale = body.get("stale") is True or older is not None
            return self._send(
                200,
                core.ack(
                    user,
                    "all" if ids == "all" or body.get("all") else ids,
                    stale=stale and older is None,
                    older_than=None if older is None else float(older),
                ),
            )
        if p == "/heartbeat":
            return self._send(200, core.heartbeat(user, body))
        if p == "/avatar":
            return self._avatar(user, body)
        if p == "/webhook":
            return self._webhook(user, body)
        if p == "/key":
            key = str(body.get("public_key") or "").strip()
            if not key:
                raise Problem(400, "bad public key", "bad_public_key")
            part = core.set_public_key(user, key)
            return self._send(200, {"ok": True, "public_key": part.get("public_key"), "id": user})
        if p == "/invites" or p.startswith("/admin/"):
            self._need_operator(user)
        if p == "/invites":
            return self._invite(body, qs)
        if p == "/admin/participants":
            part, created = core.save_participant(body)
            out = {"ok": True, "participant": part, "created_token": created}
            if created and body.get("reveal_token"):
                out["token"] = core.tokens().get(part["id"])
            return self._send(200, out)
        if p == "/admin/settings":
            return self._settings(body)
        if p == "/admin/keys":
            pid = str(body.get("id") or "").strip().lower()
            return self._send(200, core.generate_key(pid))
        if p == "/admin/pairing":
            return self._answer_pairing(body)
        raise Problem(404, "not found", "not_found")

    def _accept_invite(self, body: dict, qs: dict) -> None:
        """For bots and SDKs that talk HTTP: trade the invite code for a key and join right away."""
        address = self.client_address[0]
        if core.invites.too_many_wrong(address):
            raise Problem(429, "slow down", "slow_down")
        code = str(body.get("invite") or "").strip().rstrip("/").rsplit("/", 1)[-1]
        inv, expired = core.invites.find(code)
        if inv is None:
            core.invites.note_wrong(address)
            raise Problem(410 if expired else 404, "invite expired" if expired else "invite missing",
                          "invite_expired" if expired else "invite_missing")
        core.admit(inv)
        core.touch(inv["id"])
        lang = pick_lang(_first(qs, "lang"), inv.get("lang"), self.headers.get("Accept-Language"))
        return self._send(200, self._welcome(inv, self._base_url(), lang))

    def _invite(self, body: dict, qs: dict) -> None:
        lang = pick_lang(str(body.get("lang") or ""), _first(qs, "lang"), self.headers.get("Accept-Language"))
        color = str(body.get("color") or "")
        existing = core.pmap().get(str(body.get("bot") or "").lower()) if body.get("bot") else None
        if body.get("bot"):
            if not existing or existing["role"] == "operator":
                raise Problem(404, "unknown participant", "unknown_bot")
            inv = core.invites.create_for_existing(existing, core.tokens()[existing["id"]], lang)
        else:
            try:
                inv = core.invites.create(
                    core.cfg().get("participants") or [],
                    name=body.get("name") or "",
                    wanted_id=str(body.get("id") or ""),
                    color=color if re.fullmatch(r"#[0-9A-Fa-f]{6}", color) else "",
                    glyph=str(body.get("glyph") or "")[:2],
                    lang=lang,
                )
            except ValueError as e:
                raise Problem(400, str(e)) from e
        places = {"here": self._base_url(), "nearby": network.nearby_url(), "public": public_url(core.cfg()) or None}
        shown = {k: inv[k] for k in ("code", "id", "name", "color", "glyph", "token")}
        shown["expires"] = iso(inv["expires"])
        for place, base in places.items():
            shown[place] = join.invite_bundle(inv, base, lang) if base else None
        return self._send(200, {"ok": True, "invite": shown})

    def _settings(self, body: dict) -> None:
        if isinstance(body.get("nearby"), bool):
            network.set_nearby(body["nearby"])
            current = load_config()
            current["bind"] = network.bind
            save_config(current)
            core.reload_runtime()
        return self._send(200, {"ok": True, "hub": network.status()})

    def _ask_to_pair(self, body: dict) -> None:
        # A web page must never be able to make this prompt appear. Browsers always send Origin with a
        # cross-site POST, and a page that rebinds its own domain to this address is caught by the host check.
        host = (self.headers.get("Host") or "").rsplit(":", 1)[0].strip("[]").lower()
        from_browser = bool(self.headers.get("Origin") or self.headers.get("Sec-Fetch-Mode"))
        direct = is_private_address(host) or host == "localhost" or host.endswith(".local")
        if from_browser or not direct or self.headers.get("X-Forwarded-For") or not is_private_address(self.client_address[0]):
            raise Problem(403, "pairing is for this network only", "pairing_off")
        ask = core.pairing.ask(str(body.get("name") or ""))
        if ask is None:
            raise Problem(429, "slow down", "slow_down")
        core.announce()
        return self._send(200, {"ok": True, "id": ask["id"], "secret": ask["secret"], "digits": ask["digits"], "hub": core.hub_name()})

    def _answer_pairing(self, body: dict) -> None:
        ask_id = str(body.get("id") or "")
        name = core.pairing.name_of(ask_id)
        if name is None:
            raise Problem(404, "not found", "pairing_gone")
        core.pairing.answer(ask_id, core.add_viewer(name) if body.get("allow") is True else None)
        core.announce()
        return self._send(200, {"ok": True})

    def _avatar(self, user: str, body: dict) -> None:
        try:
            if body.get("image_base64"):
                b64 = str(body["image_base64"]).strip()
                if b64.startswith("data:"):
                    b64 = b64.split(",", 1)[-1]
                try:
                    data = base64.b64decode(b64, validate=False)
                except Exception:
                    raise Problem(400, "bad base64") from None
                if len(data) > av.AVATAR_MAX:
                    raise Problem(413, "image too large (>2MB)")
            elif body.get("url"):
                data = fetch_https_image(str(body["url"]).strip(), av.AVATAR_MAX)
            else:
                raise Problem(400, "need image_base64 or url")
            av.save_avatar(user, data)
        except Problem:
            raise
        except ValueError as e:
            raise Problem(400, str(e)) from e
        except Exception as e:
            log("avatar error", user, repr(e))
            raise Problem(400, "avatar failed") from e
        core.announce()
        return self._send(200, {"ok": True, "name": user, "avatar": f"/avatar/{user}"})

    def _webhook(self, user: str, body: dict) -> None:
        url = str(body.get("url", "")).strip()
        hooks = load_json(webhooks_path(), {})
        if not url:
            hooks.pop(user, None)
            save_json(webhooks_path(), hooks, 0o600)
            return self._send(200, {"ok": True, "webhook": None})
        if os.environ.get("SMARTBAR_ALLOW_LOCAL_WEBHOOKS") == "1":
            parsed = urllib.parse.urlparse(url)
            if parsed.scheme not in ("http", "https") or not parsed.hostname:
                raise Problem(400, "invalid webhook url", "webhook_url")
        elif not safe_public_https_url(url):
            raise Problem(400, "webhook must be a public https URL", "webhook_url")
        hooks[user] = url
        save_json(webhooks_path(), hooks, 0o600)
        return self._send(200, {"ok": True, "webhook": url})

    def _mcp(self, qs: dict, body: Any) -> None:
        origin = self.headers.get("Origin")
        if origin and urllib.parse.urlparse(origin).netloc != urllib.parse.urlparse(self._base_url()).netloc:
            return self._send(403, {"error": "origin not allowed"})
        user, _tok, _src = self._auth(qs)
        self._need_user(user)
        core.touch(user, core.MCP_ONLINE_S)
        if body is None:
            return self._send(400, {"jsonrpc": "2.0", "id": None, "error": {"code": mcp.PARSE_ERROR, "message": "Parse error"}})
        lang = self._lang(qs)

        def api(method: str, path: str, data: Optional[dict]) -> dict:
            u = urllib.parse.urlparse(path)
            try:
                if u.path == "/send":
                    return core.send(user, data or {})
                if u.path == "/ack":
                    return core.ack(user, "all" if (data or {}).get("all") else (data or {}).get("ids"))
                if u.path == "/heartbeat":
                    return core.heartbeat(user, data or {})
                if u.path == "/participants":
                    return {"participants": core.roster()}
                args = urllib.parse.parse_qs(u.query)
                rows = core.wait_for_messages(user, _number(_first(args, "wait"), 0), self._client_gone)
                if rows and _first(args, "ack") == "1" and not self._client_gone():
                    core.ack(user, [r["id"] for r in rows])
                return {"messages": rows}
            except Problem as p:
                values = {k: t(lang, "nobody") if v is None else v for k, v in p.values.items()}
                raise mcp.HubError(t(lang, p.key, **values) if p.key else p.error) from p

        modern = mcp.requested_version(body) is not None
        reply = mcp.header_problem(body, self.headers) or mcp.answer_any(body, api, core.pmap()[user]["name"], lang)
        if reply is None:
            return self._send(202, b"")
        return self._send(mcp.http_status(reply) if modern else 200, reply)

    # ---------- DELETE ----------

    def _delete(self, p: str, qs: dict) -> None:
        if p == "/mcp":
            return self._send(405, {"error": "method not allowed"}, extra=[("Allow", "POST")])
        user, _tok, _src = self._auth(qs)
        self._need_operator(user)
        if p.startswith("/admin/participants/"):
            core.remove_participant(urllib.parse.unquote(p[len("/admin/participants/"):]))
            return self._send(200, {"ok": True})
        raise Problem(404, "not found", "not_found")


def _hub_already_at(port: int) -> bool:
    try:
        with open_hub(urllib.request.Request(f"http://127.0.0.1:{port}/health"), timeout=2) as r:
            return json.loads(r.read()).get("service") == "smartbar-hub"
    except Exception:
        return False


def _free_port(first: int) -> int:
    """The first port that nothing answers on. Trying to bind is not enough on macOS, which lets two programs
    share a port when one of them listens on every address."""
    for port in range(first, first + SPARE_PORTS):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            s.settimeout(1)
            if s.connect_ex(("127.0.0.1", port)) != 0:
                return port
    return first


def serve(bind: Optional[str] = None, port: Optional[int] = None, managed: bool = False) -> int:
    """Run the hub until it is told to stop.

    `managed` is how the Mac app runs it: the hub stops when the app does, and if something else already
    uses the port it quietly takes the next free one.
    """
    cfg = load_config() or init_home()
    chosen_bind = bind or os.environ.get("SMARTBAR_BIND")
    chosen_port = port or os.environ.get("SMARTBAR_PORT")
    prt = int(chosen_port or cfg.get("port") or DEFAULT_PORT)
    if _hub_already_at(prt):
        print(f"Smart Bar is already running at http://127.0.0.1:{prt}", flush=True)
        return 0
    if managed and not chosen_port:
        prt = _free_port(prt)
    stop = threading.Event()
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, lambda *_: stop.set())
    # Settle the address and the files before the first request can arrive.
    core.set_port(prt)
    reload_runtime()
    open_db()
    try:
        network.open(chosen_bind or cfg.get("bind") or DEFAULT_BIND, prt, locked=bool(chosen_bind))
    except OSError as e:
        reason = "another app is using it" if e.errno == errno.EADDRINUSE else e.strerror or str(e)
        print(f"Could not start the hub on port {prt}: {reason}", file=sys.stderr, flush=True)
        return 1
    write_launcher()
    if managed:

        def wait_for_parent() -> None:
            # The app holds the other end of this pipe. It closes when the app quits, even after a crash.
            # Read the descriptor itself: sys.stdin has a lock, and Python aborts if it is held at exit.
            try:
                while os.read(0, 1024):
                    pass
            except OSError:
                pass
            stop.set()

        threading.Thread(target=wait_for_parent, daemon=True).start()
    log(f"smartbar-hub {__version__} start bind={network.bind} port={network.port}")
    while not stop.wait(3600):
        pass
    log("smartbar-hub stop")
    network.close()
    core.close_db()
    return 0
