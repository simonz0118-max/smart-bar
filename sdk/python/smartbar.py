"""Minimal Smart Bar Python SDK. Standard library only."""
from __future__ import annotations

import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Optional

_HERE = os.path.dirname(os.path.abspath(__file__))
_HUB = os.path.abspath(os.path.join(_HERE, "..", "..", "hub"))
signing = None


def _load_signing():
    """Load the hub signing helpers without shadowing this SDK module."""
    global signing
    if signing is not None:
        return signing
    pkg_dir = os.path.join(_HUB, "smartbar")
    if not os.path.isdir(pkg_dir):
        raise RuntimeError("signing needs the smartbar hub package next to this SDK")
    import importlib.util

    spec = importlib.util.spec_from_file_location(
        "smartbar_hub",
        os.path.join(pkg_dir, "__init__.py"),
        submodule_search_locations=[pkg_dir],
    )
    if spec is None or spec.loader is None:
        raise RuntimeError("signing needs the smartbar hub package next to this SDK")
    module = importlib.util.module_from_spec(spec)
    sys.modules["smartbar_hub"] = module
    spec.loader.exec_module(module)
    signing = importlib.import_module("smartbar_hub.sign")
    return signing


class SmartBarError(RuntimeError):
    def __init__(self, status: int, body: Any):
        super().__init__(f"smartbar HTTP {status}: {body}")
        self.status = status
        self.body = body


def _need_sign():
    return _load_signing()


def generate_keypair():
    return _need_sign().generate_keypair()


def sign_body(private_key, sender, thread, body, ts=None, nonce=None):
    return _need_sign().sign_body(private_key, sender, thread, body, ts=ts, nonce=nonce)


def verify_text(public_key, text, thread=None, max_age_s=1800, nonce_store=None):
    return _need_sign().verify_text(public_key, text, thread, max_age_s=max_age_s, nonce_store=nonce_store)


class NonceStore:
    def __init__(self, path: Optional[str] = None):
        self._store = _need_sign().NonceStore(path)

    def seen(self, nonce: str) -> bool:
        return self._store.seen(nonce)

    def remember(self, nonce: str) -> None:
        self._store.remember(nonce)


class Client:
    def __init__(
        self,
        token: str,
        hub_url: Optional[str] = None,
        timeout: float = 30,
        signing_key: Optional[str] = None,
        sender_id: Optional[str] = None,
        pinned_keys: Optional[dict] = None,
        nonce_store: Optional[str] = None,
    ):
        self.token = token
        self.hub_url = (hub_url or os.environ.get("SMARTBAR_HUB_URL") or "http://127.0.0.1:8799").rstrip("/")
        self.timeout = timeout
        self.signing_key = signing_key or os.environ.get("SMARTBAR_SIGNING_KEY")
        self.sender_id = sender_id or os.environ.get("SMARTBAR_ID") or ""
        self.pinned_keys = dict(pinned_keys or {})
        self.nonce_path = nonce_store

    def _request(self, method: str, path: str, body: Optional[dict] = None, timeout: Optional[float] = None) -> Any:
        data = None if body is None else json.dumps(body).encode()
        req = urllib.request.Request(
            self.hub_url + path,
            data=data,
            method=method,
            headers={
                "Authorization": "Bearer " + self.token,
                "Content-Type": "application/json",
                "Accept": "application/json",
            },
        )
        try:
            with urllib.request.urlopen(req, timeout=timeout or self.timeout) as resp:
                raw = resp.read()
                if not raw:
                    return {}
                ctype = resp.headers.get("Content-Type", "")
                if "json" in ctype:
                    return json.loads(raw.decode())
                return raw
        except urllib.error.HTTPError as e:
            raw = e.read()
            try:
                parsed = json.loads(raw.decode())
            except Exception:
                parsed = raw.decode()
            raise SmartBarError(e.code, parsed) from e

    def send(self, to: str, text: str, thread: Optional[str] = None, sign: bool = False) -> dict:
        if sign:
            key = self.signing_key
            if not key:
                raise RuntimeError("signing_key is required to sign")
            text = sign_body(key, self.sender_id or "sender", thread, text)
        payload = {"to": to, "text": text}
        if thread:
            payload["thread"] = thread
        return self._request("POST", "/send", payload)

    def inbox(self, wait: float = 0) -> list:
        q = "?wait=" + urllib.parse.quote(str(wait)) if wait else ""
        return self._request("GET", "/inbox" + q, timeout=max(self.timeout, wait + 5)).get("messages", [])

    def ack(self, ids=None, all: bool = False, stale: bool = False, older_than: Optional[float] = None) -> dict:
        if stale:
            return self._request("POST", "/ack", {"stale": True})
        if older_than is not None:
            return self._request("POST", "/ack", {"older_than": older_than})
        if all:
            return self._request("POST", "/ack", {"all": True})
        return self._request("POST", "/ack", {"ids": list(ids or [])})

    def heartbeat(self, busy: bool = False, detail: str = "") -> dict:
        return self._request("POST", "/heartbeat", {"busy": busy, "detail": detail})

    def set_webhook(self, url: Optional[str]) -> dict:
        return self._request("POST", "/webhook", {"url": url or ""})

    def upload_avatar_base64(self, image_base64: str) -> dict:
        return self._request("POST", "/avatar", {"image_base64": image_base64})

    def register_key(self, public_key: str) -> dict:
        return self._request("POST", "/key", {"public_key": public_key})

    def participants(self) -> list:
        return self._request("GET", "/participants").get("participants", [])

    def status(self) -> dict:
        return self._request("GET", "/status")

    def verify(self, message: dict, max_age_s: float = 1800) -> dict:
        sender = str(message.get("from") or "")
        key = self.pinned_keys.get(sender)
        if not key:
            raise RuntimeError("no pinned public key for " + sender)
        store = NonceStore(self.nonce_path)._store
        return verify_text(key, message.get("text") or "", message.get("thread"), max_age_s=max_age_s, nonce_store=store)
