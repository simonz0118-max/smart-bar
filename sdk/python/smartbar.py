"""Minimal Smart Bar Python SDK. Standard library only."""
from __future__ import annotations

import json
import os
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Optional


class SmartBarError(RuntimeError):
    def __init__(self, status: int, body: Any):
        super().__init__(f"smartbar HTTP {status}: {body}")
        self.status = status
        self.body = body


class Client:
    def __init__(self, token: str, hub_url: Optional[str] = None, timeout: float = 30):
        self.token = token
        self.hub_url = (hub_url or os.environ.get("SMARTBAR_HUB_URL") or "http://127.0.0.1:8799").rstrip("/")
        self.timeout = timeout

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

    def send(self, to: str, text: str, thread: Optional[str] = None) -> dict:
        payload = {"to": to, "text": text}
        if thread:
            payload["thread"] = thread
        return self._request("POST", "/send", payload)

    def inbox(self, wait: float = 0) -> list:
        q = "?wait=" + urllib.parse.quote(str(wait)) if wait else ""
        return self._request("GET", "/inbox" + q, timeout=max(self.timeout, wait + 5)).get("messages", [])

    def ack(self, ids=None, all: bool = False) -> dict:
        if all:
            return self._request("POST", "/ack", {"all": True})
        return self._request("POST", "/ack", {"ids": list(ids or [])})

    def heartbeat(self, busy: bool = False, detail: str = "") -> dict:
        return self._request("POST", "/heartbeat", {"busy": busy, "detail": detail})

    def set_webhook(self, url: Optional[str]) -> dict:
        return self._request("POST", "/webhook", {"url": url or ""})

    def upload_avatar_base64(self, image_base64: str) -> dict:
        return self._request("POST", "/avatar", {"image_base64": image_base64})

    def participants(self) -> list:
        return self._request("GET", "/participants").get("participants", [])

    def status(self) -> dict:
        return self._request("GET", "/status")
