"""Let another Mac on the same network use this hub, after its owner clicks Allow.

Both screens show the same four digits, so the owner knows which Mac is asking. Nothing is typed.
"""
from __future__ import annotations

import hmac
import secrets
import threading
import time
from typing import Optional

from .config import clean_name

WAIT_S = 300
MAX_WAITING = 5


class PairingDesk:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._asks: dict[str, dict] = {}

    def _drop_old(self) -> None:
        now = time.time()
        for key in [k for k, a in self._asks.items() if a["until"] < now]:
            del self._asks[key]

    def ask(self, name: str) -> Optional[dict]:
        with self._lock:
            self._drop_old()
            if sum(a["state"] == "waiting" for a in self._asks.values()) >= MAX_WAITING:
                return None
            ask = {
                "id": secrets.token_urlsafe(8),
                "secret": secrets.token_urlsafe(24),
                "digits": f"{secrets.randbelow(10000):04d}",
                "name": clean_name(name, "Mac"),
                "state": "waiting",
                "token": None,
                "until": time.time() + WAIT_S,
            }
            self._asks[ask["id"]] = ask
            return dict(ask)

    def waiting(self) -> list[dict]:
        with self._lock:
            self._drop_old()
            return [
                {"id": a["id"], "name": a["name"], "digits": a["digits"]}
                for a in self._asks.values()
                if a["state"] == "waiting"
            ]

    def name_of(self, ask_id: str) -> Optional[str]:
        with self._lock:
            self._drop_old()
            ask = self._asks.get(ask_id)
            return ask["name"] if ask and ask["state"] == "waiting" else None

    def find_by_digits(self, digits: str) -> Optional[str]:
        with self._lock:
            self._drop_old()
            return next((a["id"] for a in self._asks.values() if a["state"] == "waiting" and a["digits"] == digits), None)

    def answer(self, ask_id: str, token: Optional[str]) -> bool:
        """A token means the owner allowed it. None means the owner declined."""
        with self._lock:
            ask = self._asks.get(ask_id)
            if not ask or ask["state"] != "waiting":
                return False
            ask["state"] = "allowed" if token else "declined"
            ask["token"] = token
            return True

    def check(self, ask_id: str, secret: str) -> Optional[dict]:
        with self._lock:
            self._drop_old()
            ask = self._asks.get(ask_id)
            if not ask or not hmac.compare_digest(ask["secret"].encode(), secret.encode()):
                return None
            return {"state": ask["state"], "token": ask["token"]}
