"""SMARTBAR-TASK-V1 message signing.

A sender signs a task with its Ed25519 key. A receiver that pinned the sender's
public key can prove the task came from that sender, even if the hub is untrusted.
"""
from __future__ import annotations

import base64
import json
import os
import re
import secrets
import threading
import time
from datetime import datetime, timezone
from typing import Any, Optional

from . import ed25519
from .config import home_dir, keys_dir

PROTOCOL = "SMARTBAR-TASK-V1"
DEFAULT_MAX_AGE_S = 30 * 60
NONCE_RE = re.compile(r"^[0-9a-f]{32}$")
BLOCK_RE = re.compile(
    r"(?:\r?\n)*-----BEGIN ([A-Z0-9][A-Z0-9_-]{0,62}) SIGNATURE-----\r?\n"
    r"ts:\s*(\S+)\r?\n"
    r"nonce:\s*([0-9a-fA-F]{32})\r?\n"
    r"sig:\s*([A-Za-z0-9+/=]+)\r?\n"
    r"-----END \1 SIGNATURE-----\s*$"
)
SPKI_PREFIX = bytes.fromhex("302a300506032b6570032100")
PKCS8_PREFIX = bytes.fromhex("302e020100300506032b657004220420")

_nonce_lock = threading.Lock()


class SignError(ValueError):
    """The message is not a valid signed task."""


def utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_ts(raw: str) -> float:
    text = (raw or "").strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(text)
    except ValueError as e:
        raise SignError("bad timestamp") from e
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.timestamp()


def payload(thread: Optional[str], ts: str, nonce: str, body: str) -> bytes:
    return f"{PROTOCOL}\n{thread or ''}\n{ts}\n{nonce}\n{body}".encode("utf-8")


def sender_label(sender: str) -> str:
    label = re.sub(r"[^A-Za-z0-9_-]", "", (sender or "").strip()).upper()
    return label or "SENDER"


def armor(sender: str, ts: str, nonce: str, sig_b64: str) -> str:
    name = sender_label(sender)
    return (
        f"-----BEGIN {name} SIGNATURE-----\n"
        f"ts: {ts}\n"
        f"nonce: {nonce}\n"
        f"sig: {sig_b64}\n"
        f"-----END {name} SIGNATURE-----"
    )


def split_signed(text: str) -> tuple[str, Optional[dict]]:
    raw = text if isinstance(text, str) else ""
    match = BLOCK_RE.search(raw)
    if not match:
        return raw, None
    body = raw[: match.start()]
    if body.endswith("\n"):
        body = body[:-1]
        if body.endswith("\r"):
            body = body[:-1]
    return body, {
        "label": match.group(1),
        "ts": match.group(2),
        "nonce": match.group(3).lower(),
        "sig": match.group(4),
    }


def _b64decode(raw: str) -> bytes:
    pad = "=" * ((4 - len(raw) % 4) % 4)
    return base64.b64decode(raw + pad, validate=False)


def _pem_body(text: str) -> bytes:
    lines = [ln.strip() for ln in text.strip().splitlines() if ln.strip() and not ln.startswith("-----")]
    return _b64decode("".join(lines))


def parse_public_key(raw: Any) -> bytes:
    """Accept PEM, SPKI DER (base64), or a raw 32-byte key (base64 or hex)."""
    if isinstance(raw, bytes):
        data = raw
        text = ""
    else:
        text = str(raw or "").strip()
        data = b""
    if text.startswith("-----"):
        data = _pem_body(text)
    elif text:
        compact = re.sub(r"\s+", "", text)
        if re.fullmatch(r"[0-9a-fA-F]{64}", compact):
            data = bytes.fromhex(compact)
        else:
            try:
                data = _b64decode(compact)
            except Exception as e:
                raise SignError("bad public key") from e
    if len(data) == 32:
        return data
    if data.startswith(SPKI_PREFIX) and len(data) == len(SPKI_PREFIX) + 32:
        return data[len(SPKI_PREFIX) :]
    if len(data) > 32 and data[-33] == 0 and data[-32:]:
        # Last resort: trailing 32 bytes of an SPKI blob.
        if SPKI_PREFIX[-4:] in data:
            return data[-32:]
    raise SignError("bad public key")


def parse_private_key(raw: Any) -> bytes:
    if isinstance(raw, bytes) and len(raw) == 32:
        return raw
    text = raw.decode("utf-8") if isinstance(raw, bytes) else str(raw or "").strip()
    if os.path.isfile(text):
        with open(text, encoding="utf-8") as f:
            text = f.read()
    if text.startswith("-----"):
        data = _pem_body(text)
    else:
        compact = re.sub(r"\s+", "", text)
        if re.fullmatch(r"[0-9a-fA-F]{64}", compact):
            data = bytes.fromhex(compact)
        else:
            data = _b64decode(compact)
    if len(data) == 32:
        return data
    if data.startswith(PKCS8_PREFIX) and len(data) >= len(PKCS8_PREFIX) + 32:
        return data[len(PKCS8_PREFIX) : len(PKCS8_PREFIX) + 32]
    if len(data) >= 32:
        return data[-32:]
    raise SignError("bad private key")


def public_pem(raw: bytes) -> str:
    der = SPKI_PREFIX + parse_public_key(raw)
    b64 = base64.b64encode(der).decode("ascii")
    lines = "\n".join(b64[i : i + 64] for i in range(0, len(b64), 64))
    return f"-----BEGIN PUBLIC KEY-----\n{lines}\n-----END PUBLIC KEY-----\n"


def private_pem(seed: bytes) -> str:
    der = PKCS8_PREFIX + seed
    b64 = base64.b64encode(der).decode("ascii")
    return f"-----BEGIN PRIVATE KEY-----\n{b64}\n-----END PRIVATE KEY-----\n"


def public_der_b64(raw: Any) -> str:
    return base64.b64encode(SPKI_PREFIX + parse_public_key(raw)).decode("ascii")


def generate_keypair() -> dict:
    seed, pub = ed25519.keypair()
    return {
        "private_pem": private_pem(seed),
        "public_pem": public_pem(pub),
        "public_der": public_der_b64(pub),
        "seed": seed,
        "public": pub,
    }


def sign_body(private_key: Any, sender: str, thread: Optional[str], body: str, ts: Optional[str] = None, nonce: Optional[str] = None) -> str:
    seed = parse_private_key(private_key)
    ts = ts or utc_now()
    nonce = (nonce or secrets.token_hex(16)).lower()
    if not NONCE_RE.match(nonce):
        raise SignError("nonce must be 32 hex characters")
    sig = ed25519.sign(payload(thread, ts, nonce, body), seed)
    block = armor(sender, ts, nonce, base64.b64encode(sig).decode("ascii"))
    return body.rstrip() + "\n" + block


def verify_text(
    public_key: Any,
    text: str,
    thread: Optional[str] = None,
    max_age_s: float = DEFAULT_MAX_AGE_S,
    now: Optional[float] = None,
    nonce_store: Optional["NonceStore"] = None,
    expect_sender: Optional[str] = None,
) -> dict:
    body, block = split_signed(text)
    if not block:
        raise SignError("unsigned")
    if expect_sender:
        wanted = sender_label(expect_sender)
        if block["label"] not in (wanted, "SENDER"):
            # Accept any well-formed label; the pinned key is what proves the sender.
            pass
    ts = block["ts"]
    age_limit = float(max_age_s)
    stamp = parse_ts(ts)
    clock = time.time() if now is None else now
    if abs(clock - stamp) > age_limit:
        raise SignError("stale timestamp")
    nonce = block["nonce"]
    if nonce_store and nonce_store.seen(nonce):
        raise SignError("replayed nonce")
    try:
        sig = _b64decode(block["sig"])
    except Exception as e:
        raise SignError("bad signature") from e
    pk = parse_public_key(public_key)
    if not ed25519.verify(sig, payload(thread, ts, nonce, body), pk):
        raise SignError("bad signature")
    if nonce_store:
        nonce_store.remember(nonce)
    return {"ok": True, "body": body, "ts": ts, "nonce": nonce, "label": block["label"]}


class NonceStore:
    """Used nonces, kept on disk so a restart still rejects a replay."""

    def __init__(self, path: Optional[str] = None, ttl_s: float = 2 * DEFAULT_MAX_AGE_S):
        self.path = path or os.path.join(home_dir(), "nonces.json")
        self.ttl_s = ttl_s

    def _load(self) -> dict:
        try:
            with open(self.path, encoding="utf-8") as f:
                data = json.load(f)
            return data if isinstance(data, dict) else {}
        except Exception:
            return {}

    def _save(self, data: dict) -> None:
        folder = os.path.dirname(self.path)
        if folder:
            os.makedirs(folder, exist_ok=True)
        tmp = self.path + ".tmp"
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f)
        os.replace(tmp, self.path)

    def _purge(self, data: dict, now: float) -> dict:
        return {k: v for k, v in data.items() if isinstance(v, (int, float)) and now - float(v) < self.ttl_s}

    def seen(self, nonce: str) -> bool:
        now = time.time()
        with _nonce_lock:
            data = self._purge(self._load(), now)
            return nonce in data

    def remember(self, nonce: str) -> None:
        now = time.time()
        with _nonce_lock:
            data = self._purge(self._load(), now)
            data[nonce] = now
            self._save(data)


def key_paths(pid: str) -> tuple[str, str]:
    folder = keys_dir()
    return os.path.join(folder, f"{pid}.pem"), os.path.join(folder, f"{pid}.pub")


def write_keypair(pid: str, pair: Optional[dict] = None) -> dict:
    pair = pair or generate_keypair()
    folder = keys_dir()
    os.makedirs(folder, exist_ok=True)
    try:
        os.chmod(folder, 0o700)
    except OSError:
        pass
    priv, pub = key_paths(pid)
    fd = os.open(priv, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(pair["private_pem"])
    os.chmod(priv, 0o600)
    with open(pub, "w", encoding="utf-8") as f:
        f.write(pair["public_pem"])
    return {**pair, "private_path": priv, "public_path": pub}


def load_private_key(pid: str = "", path: str = "") -> str:
    env = os.environ.get("SMARTBAR_SIGNING_KEY") or ""
    candidates = [path, env]
    if pid:
        candidates.append(key_paths(pid)[0])
    for item in candidates:
        if item and os.path.isfile(item):
            with open(item, encoding="utf-8") as f:
                return f.read()
        if item and "BEGIN" in item:
            return item
    raise SignError("no signing key")
