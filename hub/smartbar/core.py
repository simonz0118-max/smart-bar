"""Hub state and operations: who is here, who said what. No HTTP in this file."""
from __future__ import annotations

import hmac
import os
import sqlite3
import threading
import time
from datetime import datetime, timezone
from typing import Any, Callable, Optional
from zoneinfo import ZoneInfo

from . import __version__
from . import avatar as av
from . import sign as signing
from .config import (
    clean_name,
    config_path,
    db_path,
    ensure_home,
    ensure_tokens,
    init_home,
    invites_path,
    is_loopback_url,
    load_config,
    load_json,
    load_tokens,
    new_token,
    normalize_participant,
    operator_token_path,
    participant_map,
    public_url,
    save_config,
    save_json,
    save_tokens,
    slugify,
    tokens_path,
    unique_id,
    webhooks_path,
    write_bar_config,
    write_operator_token_file,
)
from .invites import InviteBook
from .netutil import computer_name, http_post_json
from .pairing import PairingDesk

ONLINE_S_DEFAULT = 90
# An MCP client over HTTP only calls when its tools are used, so silence says little about it.
MCP_ONLINE_S = 600
SEEN_WRITE_S = 30
MAX_TEXT = 20000

_state_lock = threading.RLock()
_cfg: dict = {}
_tokens: dict = {}
_stamp: tuple = ()
_port: Optional[int] = None

_db: Optional[sqlite3.Connection] = None
_dblock = threading.RLock()

_seen_lock = threading.Lock()
_seen: dict[str, float] = {}
_seen_saved: dict[str, float] = {}
_left: set[str] = set()
_patience: dict[str, float] = {}

_heartbeats: dict[str, dict] = {}
_hb_lock = threading.Lock()
_inbox_hit: dict[str, float] = {}
_inbox_lock = threading.Lock()

_news = threading.Condition()
_version = 0

invites = InviteBook()
pairing = PairingDesk()


class Problem(Exception):
    """A request that cannot be fulfilled.

    `error` is the short, stable text that clients may compare against. `key` picks the friendly,
    translated sentence that is sent along with it as "message".
    """

    def __init__(self, status: int, error: str, key: str = "", extra: Optional[dict] = None, **values: Any) -> None:
        super().__init__(error)
        self.status = status
        self.error = error
        self.key = key
        self.extra = extra or {}
        self.values = values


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


# ---------- configuration ----------


def _files_stamp() -> tuple:
    out = []
    for path in (config_path(), tokens_path(), invites_path(), operator_token_path()):
        try:
            st = os.stat(path)
            out.append((st.st_mtime_ns, st.st_size))
        except OSError:
            out.append(None)
    return tuple(out)


def reload_runtime() -> None:
    global _cfg, _tokens, _stamp
    with _state_lock:
        ensure_home()
        cfg = load_config() or init_home()
        tokens = ensure_tokens(cfg)
        if _port and is_loopback_url(str(cfg.get("hub_url") or "")):
            cfg["hub_url"] = f"http://127.0.0.1:{_port}"
        write_bar_config(cfg)
        write_operator_token_file(cfg, tokens)
        invites.load()
        _cfg = cfg
        _tokens = tokens
        _stamp = _files_stamp()
    announce()


def refresh_runtime() -> None:
    """Notice changes made by the command line tool while the hub is running."""
    if _files_stamp() != _stamp:
        reload_runtime()


def set_port(port: int) -> None:
    global _port
    _port = port


def cfg() -> dict:
    with _state_lock:
        return _cfg


def tokens() -> dict:
    with _state_lock:
        return dict(_tokens)


def participants() -> list:
    """Everyone who can send and receive. Macs that only watch the hub are not included."""
    return [p for p in cfg().get("participants") or [] if not p.get("viewer")]


def viewers() -> list:
    return [p for p in cfg().get("participants") or [] if p.get("viewer")]


def pmap() -> dict:
    return participant_map(cfg())


def operator_id() -> str:
    return str(cfg().get("operator_id") or "operator")


def hub_name() -> str:
    return clean_name(cfg().get("hub_name"), "") or computer_name()


def is_operator(user: Optional[str]) -> bool:
    if not user:
        return False
    p = pmap().get(user) or {}
    return user == operator_id() or p.get("role") == "operator"


def online_timeout() -> float:
    try:
        return float(cfg().get("online_timeout_s") or ONLINE_S_DEFAULT)
    except Exception:
        return float(ONLINE_S_DEFAULT)


def who(tok: Optional[str]) -> Optional[str]:
    """Find whose token this is. The first contact of an invited bot adds it to the hub."""
    if not tok:
        return None
    given = tok.encode()
    for pid, stored in tokens().items():
        if stored and hmac.compare_digest(given, stored.encode()):
            return pid
    inv = invites.by_token(tok)
    return admit(inv)["id"] if inv else None


def admit(inv: dict) -> dict:
    """Turn an invite into a real participant. Calling it again changes nothing."""
    with _state_lock:
        current = load_config()
        known = participant_map(current).get(inv["id"])
        if known is None:
            known = normalize_participant({**inv, "role": "agent", "show_on_bar": True, "always_online": False})
            toks = load_tokens()
            toks[known["id"]] = inv["token"]
            save_tokens(toks)
            current["participants"] = list(current.get("participants") or []) + [known]
            save_config(current)
            log(f"new bot {known['id']}")
        invites.mark_joined(inv["code"])
        reload_runtime()
    return known


def save_participant(raw: dict) -> tuple[dict, bool]:
    """Add or update a participant. Keys that are left out keep their current value."""
    with _state_lock:
        current = load_config()
        pid = str(raw.get("id") or "").strip().lower()
        before = participant_map(current).get(pid) or {}
        merged = {**before, **{k: v for k, v in raw.items() if v is not None}, "id": pid}
        if "public_key" in raw:
            key = str(raw.get("public_key") or "").strip()
            if key:
                try:
                    merged["public_key"] = signing.public_pem(signing.parse_public_key(key))
                except signing.SignError as e:
                    raise Problem(400, "bad public key", "bad_public_key") from e
            else:
                merged.pop("public_key", None)
        try:
            part = normalize_participant(merged)
        except ValueError as e:
            raise Problem(400, str(e)) from e
        parts = list(current.get("participants") or [])
        spot = next((i for i, p in enumerate(parts) if p["id"] == pid), None)
        if spot is None:
            parts.append(part)
        else:
            parts[spot] = part
        current["participants"] = parts
        save_config(current)
        toks = load_tokens()
        created = not toks.get(pid)
        if created:
            toks[pid] = new_token()
            save_tokens(toks)
        reload_runtime()
    return part, created


def remove_participant(pid: str) -> None:
    pid = (pid or "").strip().lower()
    with _state_lock:
        if pid == operator_id():
            raise Problem(400, "cannot remove the operator", "keep_operator")
        current = load_config()
        if pid not in participant_map(current):
            raise Problem(404, "unknown participant", "unknown_bot")
        current["participants"] = [p for p in current["participants"] if p["id"] != pid]
        save_config(current)
        toks = load_tokens()
        toks.pop(pid, None)
        save_tokens(toks)
        invites.forget_bot(pid)
        hooks = load_json(webhooks_path(), {})
        if hooks.pop(pid, None):
            save_json(webhooks_path(), hooks, 0o600)
        reload_runtime()
    # A later bot with the same id must not inherit this one's unread messages, picture, or presence.
    ex("UPDATE messages SET read=1, read_ts=? WHERE recipient=? AND read=0", (now(), pid))
    ex("DELETE FROM seen WHERE name=?", (pid,))
    with _seen_lock:
        _seen.pop(pid, None)
        _seen_saved.pop(pid, None)
        _left.discard(pid)
        _patience.pop(pid, None)
    with _hb_lock:
        _heartbeats.pop(pid, None)
    av.remove_avatar(pid)
    log(f"removed {pid}")
    announce()


def set_public_key(pid: str, key: str) -> dict:
    part, _created = save_participant({"id": pid, "public_key": key})
    return part


def generate_key(pid: str) -> dict:
    """Make a keypair for a bot, keep the private key on this computer, pin the public key."""
    pid = (pid or "").strip().lower()
    if pid not in pmap():
        raise Problem(404, "unknown participant", "unknown_bot")
    pair = signing.write_keypair(pid)
    part = set_public_key(pid, pair["public_pem"])
    return {
        "ok": True,
        "id": pid,
        "public_key": pair["public_pem"],
        "public_der": pair["public_der"],
        "private_path": pair["private_path"],
        "participant": part,
    }


def add_viewer(name: str) -> str:
    """Let another Mac watch this hub. Returns its token."""
    with _state_lock:
        taken = [p["id"] for p in cfg().get("participants") or []]
        pid = unique_id("mac-" + slugify(name, "viewer")[:28].strip("-"), taken)
        save_participant({"id": pid, "name": name, "role": "operator", "show_on_bar": False, "viewer": True})
        return tokens()[pid]


# ---------- database ----------


def db() -> sqlite3.Connection:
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
            PRAGMA synchronous=NORMAL;
            CREATE TABLE IF NOT EXISTS messages(
              id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL, sender TEXT, recipient TEXT,
              thread TEXT, text TEXT, read INTEGER DEFAULT 0, read_ts REAL,
              delivered INTEGER DEFAULT 0, verified INTEGER);
            CREATE INDEX IF NOT EXISTS ix_rcpt ON messages(recipient, read);
            CREATE INDEX IF NOT EXISTS ix_sender_id ON messages(sender, id);
            CREATE INDEX IF NOT EXISTS ix_rcpt_id ON messages(recipient, id);
            CREATE INDEX IF NOT EXISTS ix_ts ON messages(ts);
            CREATE INDEX IF NOT EXISTS ix_unread ON messages(recipient) WHERE read=0;
            CREATE TABLE IF NOT EXISTS seen(name TEXT PRIMARY KEY, ts REAL);
            CREATE TABLE IF NOT EXISTS nonces(
              nonce TEXT PRIMARY KEY, sender TEXT, recipient TEXT, ts REAL);
            """
        )
        cols = {r[1] for r in conn.execute("PRAGMA table_info(messages)")}
        if "verified" not in cols:
            conn.execute("ALTER TABLE messages ADD COLUMN verified INTEGER")
        conn.commit()
        _db = conn
    with _seen_lock:
        _seen.clear()
        _seen.update({r["name"]: r["ts"] for r in q("SELECT name, ts FROM seen")})
        _seen_saved.clear()
        _seen_saved.update(_seen)


def close_db() -> None:
    global _db
    with _seen_lock:
        late = [(n, ts) for n, ts in _seen.items() if ts != _seen_saved.get(n)]
    with _dblock:
        if _db is None:
            return
        for name, ts in late:
            _save_seen(name, ts)
        _db.close()
        _db = None


def q(sql: str, args=()):
    with _dblock:
        return [dict(r) for r in db().execute(sql, args).fetchall()]


def ex(sql: str, args=()):
    with _dblock:
        cur = db().execute(sql, args)
        db().commit()
        return cur.lastrowid


# ---------- news: wake up everything that waits for a change ----------


def announce() -> None:
    global _version
    with _news:
        _version += 1
        _news.notify_all()


def version() -> int:
    return _version


def wait_for_news(since: int, timeout: float) -> int:
    with _news:
        if _version == since:
            _news.wait(timeout)
        return _version


# ---------- presence ----------


def _save_seen(name: str, ts: float) -> None:
    ex("INSERT INTO seen(name, ts) VALUES(?,?) ON CONFLICT(name) DO UPDATE SET ts=excluded.ts", (name, ts))


def touch(name: str, patience: float = 0) -> None:
    """Note that someone is here. Kept in memory and written to disk at most every 30 seconds."""
    t = now()
    timeout = online_timeout()
    with _seen_lock:
        was_online = name in _seen and name not in _left and t - _seen[name] < timeout
        _seen[name] = t
        _left.discard(name)
        _patience[name] = patience
        save = t - _seen_saved.get(name, 0) >= SEEN_WRITE_S
        if save:
            _seen_saved[name] = t
    if save:
        _save_seen(name, t)
    if not was_online:
        announce()


def leave(name: str) -> None:
    """Someone said goodbye, so show them as offline right away."""
    with _seen_lock:
        _left.add(name)
    with _hb_lock:
        _heartbeats.pop(name, None)
    announce()


def note_inbox_hit(name: str) -> None:
    with _inbox_lock:
        _inbox_hit[name] = now()


def set_heartbeat(name: str, busy: Optional[bool], detail: str = "") -> None:
    with _hb_lock:
        cur = _heartbeats.get(name) or {}
        before = (cur.get("busy"), cur.get("detail"))
        if busy is not None:
            cur["busy"] = bool(busy)
        if detail:
            cur["detail"] = detail[:200]
        elif busy is False:
            cur.pop("detail", None)
        cur["ts"] = now()
        _heartbeats[name] = cur
        changed = before != (cur.get("busy"), cur.get("detail"))
    touch(name)
    if changed:
        announce()


def busy_of(pid: str, t: float) -> bool:
    with _hb_lock:
        hb = dict(_heartbeats.get(pid) or {})
    if hb.get("ts") and t - hb["ts"] < max(online_timeout() * 2, 180) and "busy" in hb:
        return bool(hb["busy"])
    last_sent = q("SELECT ts FROM messages WHERE sender=? ORDER BY id DESC LIMIT 1", (pid,))
    last_ts = last_sent[0]["ts"] if last_sent else 0
    if t - last_ts < 90:
        return True
    with _inbox_lock:
        hit = _inbox_hit.get(pid, 0)
    return bool(hit and t - hit < 180 and last_ts < hit)


def last_seen(pid: str) -> Optional[float]:
    with _seen_lock:
        return _seen.get(pid)


def is_online(pid: str, t: Optional[float] = None) -> bool:
    p = pmap().get(pid) or {}
    if p.get("always_online"):
        return True
    with _seen_lock:
        ls = _seen.get(pid)
        gone = pid in _left
        patience = _patience.get(pid, 0)
    return bool(ls and not gone and (t or now()) - ls < max(online_timeout(), patience))


# ---------- operations ----------


def roster() -> list[dict]:
    t = now()
    return [
        {
            "id": x["id"],
            "name": x["name"],
            "role": x["role"],
            "color": x["color"],
            "glyph": x["glyph"],
            "show_on_bar": x["show_on_bar"],
            "online": is_online(x["id"], t),
            "has_key": bool(x.get("public_key")),
            "signed_only": bool(x.get("signed_only")),
        }
        for x in participants()
    ]


def find_recipient(raw: Any) -> Optional[str]:
    """Accept an id or a display name, because bots tend to use the name they see."""
    wanted = str(raw or "").strip()
    people = participants()
    for test in (
        lambda p: p["id"] == wanted.lower(),
        lambda p: p["name"].casefold() == wanted.casefold(),
        lambda p: p["id"] == slugify(wanted, ""),
    ):
        match = next((p["id"] for p in people if test(p)), None)
        if match:
            return match
    return None


def sign_max_age() -> float:
    try:
        return float(cfg().get("sign_max_age_s") or signing.DEFAULT_MAX_AGE_S)
    except Exception:
        return float(signing.DEFAULT_MAX_AGE_S)


def stale_unread_s() -> float:
    try:
        return float(cfg().get("stale_unread_s") or sign_max_age())
    except Exception:
        return sign_max_age()


def _nonce_seen(nonce: str) -> bool:
    rows = q("SELECT nonce FROM nonces WHERE nonce=?", (nonce,))
    return bool(rows)


def _remember_nonce(nonce: str, sender: str, recipient: str) -> None:
    cutoff = now() - max(sign_max_age() * 2, 3600)
    ex("DELETE FROM nonces WHERE ts < ?", (cutoff,))
    ex("INSERT OR IGNORE INTO nonces(nonce, sender, recipient, ts) VALUES(?,?,?,?)", (nonce, sender, recipient, now()))


def inspect_signature(sender: str, thread: Optional[str], text: str, recipient: str) -> Optional[bool]:
    """Hub-side check. True if the signature matches the sender's pinned key.

    Receivers should still verify themselves. None means the message is unsigned
    or the sender has no registered key.
    """
    _body, block = signing.split_signed(text)
    sender_key = (pmap().get(sender) or {}).get("public_key")
    if not block:
        return None
    if not sender_key:
        return False
    if _nonce_seen(block["nonce"]):
        return False
    try:
        signing.verify_text(sender_key, text, thread, max_age_s=sign_max_age())
    except signing.SignError:
        return False
    _remember_nonce(block["nonce"], sender, recipient)
    return True


def unread(user: str) -> list[dict]:
    rows = q(
        "SELECT id, ts, sender, thread, text, verified FROM messages WHERE recipient=? AND read=0 ORDER BY id",
        (user,),
    )
    return [
        {
            "id": r["id"],
            "from": r["sender"],
            "thread": r["thread"],
            "text": r["text"],
            "ts": iso(r["ts"]),
            "verified": None if r["verified"] is None else bool(r["verified"]),
        }
        for r in rows
    ]


def send(user: str, body: dict) -> dict:
    text = body.get("text", "")
    thread = body.get("thread")
    to = find_recipient(body.get("to"))
    if to is None:
        others = [p for p in participants() if p["id"] != user]
        raise Problem(
            400,
            "unknown recipient",
            "unknown_recipient",
            {"participants": [p["id"] for p in participants()]},
            to=clean_name(body.get("to"), "?"),
            bots=", ".join(f"{p['name']} ({p['id']})" for p in others) or None,
        )
    if not isinstance(text, str) or not text.strip():
        raise Problem(400, "empty text", "empty_text")
    if len(text) > MAX_TEXT:
        raise Problem(413, "text too long", "text_too_long")
    if to == user:
        raise Problem(400, "cannot send to self", "self_send")
    thread = str(thread)[:200] if thread else None
    verified = inspect_signature(user, thread, text, to)
    recipient = pmap().get(to) or {}
    if recipient.get("signed_only") and verified is not True:
        raise Problem(403, "signed messages only", "signed_only")
    mid = ex(
        "INSERT INTO messages(ts, sender, recipient, thread, text, verified) VALUES(?,?,?,?,?,?)",
        (now(), user, to, thread, text, None if verified is None else int(verified)),
    )
    announce()
    reply = public_url(cfg()) or str(cfg().get("hub_url") or "")
    push_webhook(
        to,
        {
            "from": user,
            "text": text,
            "thread": thread,
            "msg_id": mid,
            "verified": verified,
            "reply_api": reply.rstrip("/") + "/send",
        },
    )
    resp: dict = {"ok": True, "id": mid, "verified": verified}
    waiting = unread(user)
    if waiting:
        note_inbox_hit(user)
        resp["unread"] = len(waiting)
        resp["inbox"] = waiting
    return resp


def wait_for_messages(user: str, wait: float, gone: Callable[[], bool] = lambda: False) -> list[dict]:
    """Unread messages, waiting up to `wait` seconds for the first one. Sleeps until something happens."""
    deadline = now() + min(max(wait, 0), 55)
    while True:
        seen_version = version()
        rows = unread(user)
        left = deadline - now()
        if rows or left <= 0:
            break
        wait_for_news(seen_version, min(left, 5))
        if gone():
            return []
        touch(user)
    if rows:
        note_inbox_hit(user)
    return rows


def ack(user: str, ids: Any, stale: bool = False, older_than: Optional[float] = None) -> dict:
    if stale or older_than is not None:
        age = stale_unread_s() if older_than is None else max(0.0, float(older_than))
        cutoff = now() - age
        rows = q("SELECT id FROM messages WHERE recipient=? AND read=0 AND ts < ?", (user, cutoff))
        ids = [r["id"] for r in rows]
        if ids:
            ex(
                f"UPDATE messages SET read=1, read_ts=? WHERE recipient=? AND id IN ({','.join('?' * len(ids))})",
                [now(), user] + ids,
            )
            announce()
        return {"ok": True, "acked": len(ids), "stale": True}
    if ids == "all":
        ex("UPDATE messages SET read=1, read_ts=? WHERE recipient=? AND read=0", (now(), user))
        announce()
        return {"ok": True}
    if not isinstance(ids, list):
        raise Problem(400, "ids list required")
    clean = [int(i) for i in ids if str(i).isdigit()][:1000]
    if clean:
        ex(
            f"UPDATE messages SET read=1, read_ts=? WHERE recipient=? AND id IN ({','.join('?' * len(clean))})",
            [now(), user] + clean,
        )
        announce()
    return {"ok": True, "acked": len(clean)}


def _as_bool(value: Any, name: str) -> Optional[bool]:
    if value is None or isinstance(value, bool):
        return value
    word = str(value).strip().lower()
    if word in ("1", "true", "yes", "busy"):
        return True
    if word in ("0", "false", "no", "idle"):
        return False
    raise Problem(400, f"{name} must be boolean")


def heartbeat(user: str, body: dict) -> dict:
    if _as_bool(body.get("online"), "online") is False:
        leave(user)
        return {"ok": True, "id": user, "busy": False}
    set_heartbeat(user, _as_bool(body.get("busy"), "busy"), str(body.get("detail") or ""))
    return {"ok": True, "id": user, "busy": busy_of(user, now())}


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
    for r in rows:
        if "verified" not in r:
            r["verified"] = None
    return [
        {
            "id": r["id"],
            "ts": iso(r["ts"]),
            "from": r["sender"],
            "to": r["recipient"],
            "thread": r["thread"],
            "text": r["text"],
            "read": bool(r["read"]),
            "verified": None if r["verified"] is None else bool(r["verified"]),
            "status": "read" if r["read"] else "delivered",
        }
        for r in rows
    ]


def _last_message(pid: str) -> Optional[dict]:
    rows = q("SELECT id, ts, sender, recipient, text FROM messages WHERE sender=? ORDER BY id DESC LIMIT 1", (pid,))
    rows += q("SELECT id, ts, sender, recipient, text FROM messages WHERE recipient=? ORDER BY id DESC LIMIT 1", (pid,))
    return max(rows, key=lambda r: r["id"]) if rows else None


def status_obj(hub: Optional[dict] = None) -> dict:
    t = now()
    start = datetime.strptime(day_of(t), "%Y-%m-%d").replace(tzinfo=tzinfo()).timestamp()
    sent = {r["who"]: r["c"] for r in q("SELECT sender who, COUNT(*) c FROM messages WHERE ts>=? GROUP BY sender", (start,))}
    recv = {
        r["who"]: r["c"] for r in q("SELECT recipient who, COUNT(*) c FROM messages WHERE ts>=? GROUP BY recipient", (start,))
    }
    waiting = {r["who"]: r["c"] for r in q("SELECT recipient who, COUNT(*) c FROM messages WHERE read=0 GROUP BY recipient")}
    agents = {}
    people = participants()
    for p in people:
        pid = p["id"]
        last = _last_message(pid)
        with _hb_lock:
            detail = (_heartbeats.get(pid) or {}).get("detail") or ""
        online = is_online(pid, t)
        agents[pid] = {
            "id": pid,
            "name": p["name"],
            "role": p["role"],
            "color": p["color"],
            "glyph": p["glyph"],
            "show_on_bar": p["show_on_bar"],
            "busy_style": p["busy_style"],
            "online": online,
            "last_seen": iso(last_seen(pid)),
            "unread": waiting.get(pid, 0),
            "queued": 0,
            "sent_today": sent.get(pid, 0),
            "recv_today": recv.get(pid, 0),
            "last_msg": (last["sender"] + "→" + last["recipient"] + ": " + last["text"][:60]) if last else "",
            "last_msg_ts": iso(last["ts"]) if last else None,
            "avatar": av.has_avatar(pid),
            "avatar_v": av.avatar_version(pid),
            "busy": online and busy_of(pid, t),
            "detail": detail,
            "has_key": bool(p.get("public_key")),
            "signed_only": bool(p.get("signed_only")),
            "public_key": p.get("public_key") or "",
        }
    recent = q("SELECT id, ts, sender, recipient, thread, text, read FROM messages ORDER BY id DESC LIMIT 8")
    active = [r for r in recent if t - r["ts"] < 15]
    return {
        "now": iso(t),
        "public_url": public_url(cfg()),
        "hub_url": cfg().get("hub_url"),
        "hub": {"version": __version__, "name": hub_name(), **(hub or {})},
        "operator_id": operator_id(),
        "participants": [
            {"id": p["id"], "name": p["name"], "role": p["role"], "show_on_bar": p["show_on_bar"]} for p in people
        ],
        "agents": agents,
        "viewers": [{"id": v["id"], "name": v["name"]} for v in viewers()],
        "pairing": pairing.waiting(),
        "active": [{"from": r["sender"], "to": r["recipient"], "ts": iso(r["ts"])} for r in active],
        "recent": [dict(r, ts=iso(r["ts"])) for r in recent],
    }
