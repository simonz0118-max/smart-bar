"""Smart Bar HTTP hub: SQLite inbox, bearer tokens, status, dashboard."""
from __future__ import annotations

import base64
import hmac
import json
import os
import re
import sqlite3
import threading
import time
import urllib.parse
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Optional
from zoneinfo import ZoneInfo

from . import avatar as av
from .config import (
    db_path,
    ensure_home,
    ensure_tokens,
    init_home,
    load_config,
    load_json,
    participant_map,
    public_url,
    save_config,
    save_json,
    webhooks_path,
    write_bar_config,
    write_operator_token_file,
)
from .netutil import fetch_https_image, http_post_json, safe_public_https_url

MAX_BODY = 256 * 1024
AVATAR_BODY = 3 * 1024 * 1024
ONLINE_S_DEFAULT = 90

_state_lock = threading.RLock()
_cfg: dict = {}
_tokens: dict = {}
_db: Optional[sqlite3.Connection] = None
_dblock = threading.RLock()
_heartbeats: dict[str, dict] = {}
_hb_lock = threading.Lock()
_inbox_hit: dict[str, float] = {}
_inbox_lock = threading.Lock()


def now() -> float:
    return time.time()


def tzinfo():
    name = str((_cfg or {}).get("timezone") or "UTC")
    try:
        return ZoneInfo(name)
    except Exception:
        return timezone.utc


def day_of(ts: float) -> str:
    return datetime.fromtimestamp(ts, tzinfo()).strftime("%Y-%m-%d")


def iso(ts: Optional[float]) -> Optional[str]:
    if not ts:
        return None
    return datetime.fromtimestamp(ts, tzinfo()).isoformat(timespec="seconds")


def log(*args: Any) -> None:
    print(iso(now()) or "", *args, flush=True)


def reload_runtime() -> None:
    global _cfg, _tokens
    ensure_home()
    cfg = load_config()
    if not cfg:
        cfg = init_home(demo=True)
    tokens = ensure_tokens(cfg)
    write_bar_config(cfg)
    write_operator_token_file(cfg, tokens)
    with _state_lock:
        _cfg = cfg
        _tokens = tokens


def cfg() -> dict:
    with _state_lock:
        return _cfg


def tokens() -> dict:
    with _state_lock:
        return dict(_tokens)


def participants() -> list:
    return list(cfg().get("participants") or [])


def pmap() -> dict:
    return participant_map(cfg())


def operator_id() -> str:
    return str(cfg().get("operator_id") or "operator")


def online_timeout() -> float:
    try:
        return float(cfg().get("online_timeout_s") or ONLINE_S_DEFAULT)
    except Exception:
        return float(ONLINE_S_DEFAULT)


def who(tok: Optional[str]) -> Optional[str]:
    if not tok:
        return None
    for pid, stored in tokens().items():
        if stored and hmac.compare_digest(tok, stored):
            return pid
    return None


def db() -> sqlite3.Connection:
    global _db
    if _db is None:
        raise RuntimeError("database not open")
    return _db


def open_db() -> None:
    global _db
    ensure_home()
    conn = sqlite3.connect(db_path(), check_same_thread=False)
    conn.row_factory = sqlite3.Row
    with _dblock:
        conn.executescript(
            """
            PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS messages(
              id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL, sender TEXT, recipient TEXT,
              thread TEXT, text TEXT, read INTEGER DEFAULT 0, read_ts REAL,
              delivered INTEGER DEFAULT 0);
            CREATE INDEX IF NOT EXISTS ix_rcpt ON messages(recipient, read);
            CREATE TABLE IF NOT EXISTS seen(name TEXT PRIMARY KEY, ts REAL);
            """
        )
        conn.commit()
    _db = conn


def q(sql: str, args=()):
    with _dblock:
        return [dict(r) for r in db().execute(sql, args).fetchall()]


def ex(sql: str, args=()):
    with _dblock:
        cur = db().execute(sql, args)
        db().commit()
        return cur.lastrowid


def touch(name: str) -> None:
    ex(
        "INSERT INTO seen(name, ts) VALUES(?,?) ON CONFLICT(name) DO UPDATE SET ts=excluded.ts",
        (name, now()),
    )


def note_inbox_hit(name: str) -> None:
    with _inbox_lock:
        _inbox_hit[name] = now()


def set_heartbeat(name: str, busy: Optional[bool], detail: str = "") -> None:
    with _hb_lock:
        cur = _heartbeats.get(name) or {}
        if busy is not None:
            cur["busy"] = bool(busy)
        if detail:
            cur["detail"] = detail[:200]
        cur["ts"] = now()
        _heartbeats[name] = cur
    touch(name)


def busy_of(pid: str, t: float) -> bool:
    with _hb_lock:
        hb = _heartbeats.get(pid) or {}
    if hb.get("ts") and t - hb["ts"] < max(online_timeout() * 2, 180) and "busy" in hb:
        return bool(hb["busy"])
    last_sent = q("SELECT MAX(ts) m FROM messages WHERE sender=?", (pid,))[0]["m"] or 0
    if t - last_sent < 90:
        return True
    with _inbox_lock:
        hit = _inbox_hit.get(pid, 0)
    if hit and t - hit < 180 and last_sent < hit:
        return True
    return False


def is_online(pid: str, t: float, seen: dict) -> bool:
    p = pmap().get(pid) or {}
    if p.get("always_online"):
        return True
    ls = seen.get(pid)
    return bool(ls and t - ls < online_timeout())


def status_obj() -> dict:
    t = now()
    today = day_of(t)
    start = datetime.strptime(today, "%Y-%m-%d").replace(tzinfo=tzinfo()).timestamp()
    seen = {r["name"]: r["ts"] for r in q("SELECT * FROM seen")}
    agents = {}
    for p in participants():
        pid = p["id"]
        sent = q("SELECT COUNT(*) c FROM messages WHERE sender=? AND ts>=?", (pid, start))[0]["c"]
        recv = q("SELECT COUNT(*) c FROM messages WHERE recipient=? AND ts>=?", (pid, start))[0]["c"]
        unread = q("SELECT COUNT(*) c FROM messages WHERE recipient=? AND read=0", (pid,))[0]["c"]
        last = q(
            "SELECT ts, sender, recipient, text FROM messages WHERE sender=? OR recipient=? ORDER BY id DESC LIMIT 1",
            (pid, pid),
        )
        ls = seen.get(pid)
        with _hb_lock:
            detail = (_heartbeats.get(pid) or {}).get("detail") or ""
        agents[pid] = {
            "id": pid,
            "name": p["name"],
            "role": p["role"],
            "color": p["color"],
            "glyph": p["glyph"],
            "show_on_bar": p["show_on_bar"],
            "busy_style": p["busy_style"],
            "online": is_online(pid, t, seen),
            "last_seen": iso(ls),
            "unread": unread,
            "queued": 0,
            "sent_today": sent,
            "recv_today": recv,
            "last_msg": (last[0]["sender"] + "→" + last[0]["recipient"] + ": " + last[0]["text"][:60]) if last else "",
            "last_msg_ts": iso(last[0]["ts"]) if last else None,
            "avatar": av.has_avatar(pid),
            "avatar_v": av.avatar_version(pid),
            "busy": busy_of(pid, t),
            "detail": detail,
        }
    recent = q("SELECT id, ts, sender, recipient, thread, text, read FROM messages ORDER BY id DESC LIMIT 8")
    active = [r for r in recent if t - r["ts"] < 15]
    return {
        "now": iso(t),
        "public_url": public_url(cfg()),
        "hub_url": cfg().get("hub_url"),
        "operator_id": operator_id(),
        "participants": [
            {"id": p["id"], "name": p["name"], "role": p["role"], "show_on_bar": p["show_on_bar"]}
            for p in participants()
        ],
        "agents": agents,
        "active": [{"from": r["sender"], "to": r["recipient"], "ts": iso(r["ts"])} for r in active],
        "recent": [dict(r, ts=iso(r["ts"])) for r in recent],
    }


def feed(limit=200, a=None, b=None, before=None):
    conds, args = [], []
    if a and b:
        conds.append("((sender=? AND recipient=?) OR (sender=? AND recipient=?))")
        args += [a, b, b, a]
    elif a:
        conds.append("(sender=? OR recipient=?)")
        args += [a, a]
    if before:
        conds.append("id < ?")
        args.append(before)
    where = (" WHERE " + " AND ".join(conds)) if conds else ""
    rows = q("SELECT * FROM messages" + where + " ORDER BY id DESC LIMIT ?", tuple(args) + (limit,))
    out = []
    for r in rows:
        out.append(
            {
                "id": r["id"],
                "ts": iso(r["ts"]),
                "from": r["sender"],
                "to": r["recipient"],
                "thread": r["thread"],
                "text": r["text"],
                "read": bool(r["read"]),
                "status": "read" if r["read"] else "delivered",
            }
        )
    return out


def push_webhook(recipient: str, msg: dict) -> None:
    hooks = load_json(webhooks_path(), {})
    url = hooks.get(recipient)
    if not url:
        return

    def run():
        st = 0
        for i in range(3):
            st = http_post_json(url, msg)
            if 200 <= st < 300:
                break
            time.sleep(2 * (i + 1))
        if 200 <= st < 300:
            ex("UPDATE messages SET delivered=1 WHERE id=?", (msg["msg_id"],))
        log(f"webhook push to={recipient} msg={msg['msg_id']} status={st}")

    threading.Thread(target=run, daemon=True).start()


def dashboard_html() -> str:
    path = os.path.join(os.path.dirname(__file__), "dashboard.html")
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except Exception:
        return "<h1>Smart Bar</h1>"


class HubHandler(BaseHTTPRequestHandler):
    server_version = "smartbar-hub/1.0"
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        path = urllib.parse.urlparse(self.path).path
        log(self.client_address[0], self.command, path, args[1] if len(args) > 1 else "")

    def _send(self, code, body, ctype="application/json; charset=utf-8", extra=None):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False)
        if isinstance(body, str):
            body = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        for k, v in extra or []:
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _body(self):
        n = int(self.headers.get("Content-Length") or 0)
        lim = AVATAR_BODY if urllib.parse.urlparse(self.path).path == "/avatar" else MAX_BODY
        if n > lim:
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
        return who(tok), tok, src

    def _is_operator(self, user: Optional[str]) -> bool:
        if not user:
            return False
        p = pmap().get(user) or {}
        return user == operator_id() or p.get("role") == "operator"

    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        qs = urllib.parse.parse_qs(u.query)
        p = u.path
        if p == "/health":
            return self._send(200, {"ok": True, "service": "smartbar-hub"})
        user, tok, src = self._auth(qs)
        if p == "/":
            if not self._is_operator(user):
                return self._send(401, "operator token required", "text/plain; charset=utf-8")
            if src == "query":
                secure = (
                    self.headers.get("X-Forwarded-Proto", "").lower() == "https"
                    or self.headers.get("X-Scheme", "").lower() == "https"
                )
                cookie = (
                    f"smartbar={urllib.parse.quote(tok)}; Path=/; HttpOnly; SameSite=Lax; Max-Age=31536000"
                    + ("; Secure" if secure else "")
                )
                return self._send(302, "", "text/plain", [("Location", "/"), ("Set-Cookie", cookie)])
            return self._send(200, dashboard_html(), "text/html; charset=utf-8")
        if not user:
            return self._send(401, {"error": "unauthorized"})
        touch(user)
        if p == "/inbox":
            try:
                wait = min(max(float(qs.get("wait", ["0"])[0]), 0), 55)
            except Exception:
                wait = 0
            deadline = now() + wait
            while True:
                rows = q(
                    "SELECT id, ts, sender, thread, text FROM messages WHERE recipient=? AND read=0 ORDER BY id",
                    (user,),
                )
                if rows or now() >= deadline:
                    break
                time.sleep(0.4)
                touch(user)
            if rows:
                note_inbox_hit(user)
            return self._send(
                200,
                {
                    "messages": [
                        {
                            "id": r["id"],
                            "from": r["sender"],
                            "thread": r["thread"],
                            "text": r["text"],
                            "ts": iso(r["ts"]),
                        }
                        for r in rows
                    ]
                },
            )
        if p == "/participants":
            return self._send(
                200,
                {
                    "participants": [
                        {
                            "id": x["id"],
                            "name": x["name"],
                            "role": x["role"],
                            "color": x["color"],
                            "glyph": x["glyph"],
                            "show_on_bar": x["show_on_bar"],
                        }
                        for x in participants()
                    ]
                },
            )
        if p.startswith("/avatar/"):
            name = p[len("/avatar/") :].strip("/").lower()
            if name not in pmap():
                return self._send(404, {"error": "unknown participant"})
            if not av.has_avatar(name):
                return self._send(404, {"error": "no avatar"})
            with open(av.avatar_path(name), "rb") as f:
                data = f.read()
            return self._send(200, data, "image/png")
        if p in ("/status", "/api/feed"):
            if not self._is_operator(user):
                return self._send(403, {"error": "operator only"})
            if p == "/status":
                return self._send(200, status_obj())
            a = qs.get("a", [None])[0]
            b = qs.get("b", [None])[0]
            try:
                limit = min(max(int(qs.get("limit", ["200"])[0]), 1), 500)
            except Exception:
                limit = 200
            try:
                before = int(qs["before"][0]) if qs.get("before") else None
            except Exception:
                before = None
            return self._send(200, {"feed": feed(limit, a, b, before)})
        if p == "/events":
            if not self._is_operator(user):
                return self._send(403, {"error": "operator only"})
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Connection", "keep-alive")
            self.end_headers()
            last = None
            t0 = now()
            try:
                while now() - t0 < 600:
                    mx = q("SELECT COALESCE(MAX(id),0) m, COALESCE(SUM(read),0) r FROM messages")[0]
                    key = (mx["m"], mx["r"], int(now() // 10))
                    if key != last:
                        data = json.dumps({"status": status_obj()}, ensure_ascii=False)
                        self.wfile.write(f"data: {data}\n\n".encode())
                        self.wfile.flush()
                        last = key
                    else:
                        self.wfile.write(b": ping\n\n")
                        self.wfile.flush()
                    time.sleep(2)
            except Exception:
                pass
            self.close_connection = True
            return
        return self._send(404, {"error": "not found"})

    def do_POST(self):
        u = urllib.parse.urlparse(self.path)
        qs = urllib.parse.parse_qs(u.query)
        p = u.path
        user, tok, src = self._auth(qs)
        body = self._body()
        if body is None:
            return self._send(400, {"error": "bad body"})
        if not user:
            return self._send(401, {"error": "unauthorized"})
        touch(user)
        ids = pmap()
        if p == "/send":
            to = str(body.get("to", "")).strip().lower()
            text = body.get("text", "")
            thread = body.get("thread")
            if to not in ids:
                return self._send(400, {"error": "unknown recipient", "participants": list(ids)})
            if not isinstance(text, str) or not text.strip():
                return self._send(400, {"error": "empty text"})
            if len(text) > 20000:
                return self._send(413, {"error": "text too long"})
            if to == user:
                return self._send(400, {"error": "cannot send to self"})
            thread = str(thread)[:200] if thread is not None else None
            mid = ex(
                "INSERT INTO messages(ts, sender, recipient, thread, text) VALUES(?,?,?,?,?)",
                (now(), user, to, thread, text),
            )
            reply = public_url(cfg()) or (cfg().get("hub_url") or "")
            push_webhook(
                to,
                {
                    "from": user,
                    "text": text,
                    "thread": thread,
                    "msg_id": mid,
                    "reply_api": reply.rstrip("/") + "/send",
                },
            )
            pend = q(
                "SELECT id, ts, sender, thread, text FROM messages WHERE recipient=? AND read=0 ORDER BY id",
                (user,),
            )
            resp = {"ok": True, "id": mid}
            if pend:
                note_inbox_hit(user)
                resp["unread"] = len(pend)
                resp["inbox"] = [
                    {"id": r["id"], "from": r["sender"], "thread": r["thread"], "text": r["text"], "ts": iso(r["ts"])}
                    for r in pend
                ]
            return self._send(200, resp)
        if p == "/ack":
            ids_body = body.get("ids")
            if ids_body is None and body.get("id") is not None:
                ids_body = [body.get("id")]
            if ids_body == "all" or body.get("all"):
                ex("UPDATE messages SET read=1, read_ts=? WHERE recipient=? AND read=0", (now(), user))
                return self._send(200, {"ok": True})
            if not isinstance(ids_body, list):
                return self._send(400, {"error": "ids list required"})
            clean = [int(i) for i in ids_body if str(i).isdigit()][:1000]
            if clean:
                ex(
                    f"UPDATE messages SET read=1, read_ts=? WHERE recipient=? AND id IN ({','.join('?' * len(clean))})",
                    [now(), user] + clean,
                )
            return self._send(200, {"ok": True, "acked": len(clean)})
        if p == "/heartbeat":
            busy = body.get("busy")
            if busy is not None and not isinstance(busy, bool):
                if str(busy).lower() in ("1", "true", "yes", "busy"):
                    busy = True
                elif str(busy).lower() in ("0", "false", "no", "idle"):
                    busy = False
                else:
                    return self._send(400, {"error": "busy must be boolean"})
            set_heartbeat(user, busy if isinstance(busy, bool) else None, str(body.get("detail") or ""))
            return self._send(200, {"ok": True, "id": user, "busy": busy_of(user, now())})
        if p == "/avatar":
            try:
                if body.get("image_base64"):
                    b64 = str(body["image_base64"]).strip()
                    if b64.startswith("data:"):
                        b64 = b64.split(",", 1)[-1]
                    try:
                        data = base64.b64decode(b64, validate=False)
                    except Exception:
                        return self._send(400, {"error": "bad base64"})
                    if len(data) > av.AVATAR_MAX:
                        return self._send(413, {"error": "image too large (>2MB)"})
                elif body.get("url"):
                    data = fetch_https_image(str(body["url"]).strip(), av.AVATAR_MAX)
                else:
                    return self._send(400, {"error": "need image_base64 or url"})
                av.save_avatar(user, data)
            except ValueError as e:
                return self._send(400, {"error": str(e)})
            except Exception as e:
                log("avatar error", user, repr(e))
                return self._send(400, {"error": "avatar failed"})
            log(f"avatar saved for {user}")
            return self._send(200, {"ok": True, "name": user, "avatar": f"/avatar/{user}"})
        if p == "/webhook":
            url = str(body.get("url", "")).strip()
            hooks = load_json(webhooks_path(), {})
            if not url:
                hooks.pop(user, None)
                save_json(webhooks_path(), hooks, 0o600)
                return self._send(200, {"ok": True, "webhook": None})
            allow_local = os.environ.get("SMARTBAR_ALLOW_LOCAL_WEBHOOKS") == "1"
            if not allow_local and not safe_public_https_url(url):
                return self._send(400, {"error": "webhook must be a public https URL"})
            if allow_local:
                parsed = urllib.parse.urlparse(url)
                if parsed.scheme not in ("http", "https") or not parsed.hostname:
                    return self._send(400, {"error": "invalid webhook url"})
            hooks[user] = url
            save_json(webhooks_path(), hooks, 0o600)
            return self._send(200, {"ok": True, "webhook": url})
        if p == "/admin/participants":
            if not self._is_operator(user):
                return self._send(403, {"error": "operator only"})
            from .config import normalize_participant, new_token, save_tokens

            try:
                part = normalize_participant(body)
            except ValueError as e:
                return self._send(400, {"error": str(e)})
            current = load_config()
            parts = [x for x in current.get("participants") or [] if x["id"] != part["id"]]
            parts.append(part)
            current["participants"] = parts
            save_config(current)
            toks = tokens()
            created = False
            if not toks.get(part["id"]):
                toks[part["id"]] = new_token()
                save_tokens(toks)
                created = True
            reload_runtime()
            out = {"ok": True, "participant": part, "created_token": created}
            if created and body.get("reveal_token"):
                out["token"] = tokens().get(part["id"])
            return self._send(200, out)
        return self._send(404, {"error": "not found"})


class HubServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def serve(bind: Optional[str] = None, port: Optional[int] = None) -> None:
    reload_runtime()
    open_db()
    host = bind or os.environ.get("SMARTBAR_BIND") or cfg().get("bind") or "127.0.0.1"
    prt = int(port or os.environ.get("SMARTBAR_PORT") or cfg().get("port") or 8799)
    httpd = HubServer((host, prt), HubHandler)
    log(f"smartbar-hub start bind={host} port={prt} home={os.environ.get('SMARTBAR_HOME', '~/.smartbar')}")
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        log("smartbar-hub stop")
    finally:
        httpd.server_close()
