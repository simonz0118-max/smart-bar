"""Invites: a private link that brings exactly one bot onto the hub.

An invite already holds the bot's future token, so an MCP config copied today still works when the
app is started tomorrow. The bot itself is only added to the hub on its first contact. Until then it
does not show up on the dock, and an unused invite simply expires.
"""
from __future__ import annotations

import hmac
import secrets
import threading
import time
from collections import deque
from typing import Optional

from .config import (
    clean_name,
    invites_path,
    load_json,
    new_token,
    next_color,
    save_json,
    slugify,
    unique_id,
    unique_name,
    validate_id,
)

LIFETIME_S = 7 * 24 * 3600
# No look-alike characters, so a code can also be read aloud or typed.
ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789"
CODE_LENGTH = 16
WRONG_CODES_PER_MINUTE = 30


def new_code() -> str:
    return "".join(secrets.choice(ALPHABET) for _ in range(CODE_LENGTH))


class InviteBook:
    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._items: dict[str, dict] = {}
        self._wrong: dict[str, deque] = {}

    def load(self) -> None:
        data = load_json(invites_path(), {})
        with self._lock:
            self._items = {k: v for k, v in data.items() if isinstance(v, dict)} if isinstance(data, dict) else {}

    def _save(self) -> None:
        save_json(invites_path(), self._items, 0o600)

    def _drop_expired(self) -> None:
        now = time.time()
        gone = [code for code, inv in self._items.items() if inv.get("expires", 0) < now - LIFETIME_S]
        for code in gone:
            del self._items[code]

    def create(
        self,
        participants: list[dict],
        name: str = "",
        wanted_id: str = "",
        color: str = "",
        glyph: str = "",
        busy_style: str = "arc",
        lang: str = "en",
    ) -> dict:
        """Make an invite for a new bot. Asking again for the same unused name returns the same invite."""
        now = time.time()
        name = unique_name(clean_name(name, "Bot"), [p["name"] for p in participants])
        with self._lock:
            self._drop_expired()
            for inv in self._items.values():
                if inv["name"].casefold() == name.casefold() and not inv.get("joined") and inv["expires"] > now:
                    inv["expires"] = now + LIFETIME_S
                    inv["lang"] = lang
                    if color:
                        inv["color"] = color
                    if glyph:
                        inv["glyph"] = glyph
                    self._save()
                    return dict(inv)
            waiting = [i for i in self._items.values() if not i.get("joined") and i["expires"] > now]
            base = validate_id(wanted_id) if wanted_id else slugify(name)
            inv = {
                "code": new_code(),
                "id": unique_id(base, [p["id"] for p in participants] + [i["id"] for i in waiting]),
                "name": name,
                "color": color or next_color([p["color"] for p in participants] + [i["color"] for i in waiting]),
                "glyph": glyph or name[:1].upper(),
                "busy_style": busy_style,
                "token": new_token(),
                "lang": lang,
                "created": now,
                "expires": now + LIFETIME_S,
                "joined": None,
            }
            self._items[inv["code"]] = inv
            self._save()
            return dict(inv)

    def create_for_existing(self, participant: dict, token: str, lang: str = "en") -> dict:
        """Make a fresh link for a bot that is already on the hub, for example to move it to a new machine."""
        now = time.time()
        with self._lock:
            self._drop_expired()
            inv = {
                "code": new_code(),
                "id": participant["id"],
                "name": participant["name"],
                "color": participant["color"],
                "glyph": participant["glyph"],
                "busy_style": participant["busy_style"],
                "token": token,
                "lang": lang,
                "created": now,
                "expires": now + LIFETIME_S,
                "joined": now,
            }
            self._items[inv["code"]] = inv
            self._save()
            return dict(inv)

    def find(self, code: str) -> tuple[Optional[dict], bool]:
        """Return (invite, expired). A link keeps working until it expires, so running it twice is fine."""
        with self._lock:
            for known, inv in self._items.items():
                if hmac.compare_digest(known.encode(), (code or "").strip().lower().encode()):
                    if inv["expires"] < time.time():
                        return None, True
                    return dict(inv), False
        return None, False

    def by_token(self, token: str) -> Optional[dict]:
        now = time.time()
        with self._lock:
            for inv in self._items.values():
                if not inv.get("joined") and inv["expires"] > now and hmac.compare_digest(inv["token"].encode(), token.encode()):
                    return dict(inv)
        return None

    def mark_joined(self, code: str) -> None:
        with self._lock:
            if code in self._items:
                self._items[code]["joined"] = time.time()
                self._save()

    def forget_bot(self, bot_id: str) -> None:
        """Called when a bot is removed, so an old link cannot bring it back."""
        with self._lock:
            gone = [code for code, inv in self._items.items() if inv["id"] == bot_id]
            for code in gone:
                del self._items[code]
            if gone:
                self._save()

    def too_many_wrong(self, address: str) -> bool:
        with self._lock:
            hits = self._wrong.get(address)
            if not hits:
                return False
            while hits and hits[0] < time.time() - 60:
                hits.popleft()
            return len(hits) >= WRONG_CODES_PER_MINUTE

    def note_wrong(self, address: str) -> None:
        with self._lock:
            self._wrong.setdefault(address, deque(maxlen=WRONG_CODES_PER_MINUTE)).append(time.time())
            if len(self._wrong) > 1000:
                self._wrong.clear()
