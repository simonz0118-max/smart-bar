"""Paths, config, and token storage for the Smart Bar hub."""
from __future__ import annotations

import json
import os
import re
import secrets
import stat
from copy import deepcopy
from typing import Any

ID_RE = re.compile(r"^[a-z][a-z0-9_-]{0,31}$")
DEFAULT_PORT = 8799
DEFAULT_BIND = "127.0.0.1"

DEMO_PARTICIPANTS = [
    {
        "id": "operator",
        "name": "Operator",
        "role": "operator",
        "color": "#E8E8E8",
        "glyph": "O",
        "show_on_bar": False,
        "busy_style": "arc",
        "always_online": True,
    },
    {
        "id": "atlas",
        "name": "Atlas",
        "role": "agent",
        "color": "#9EC8FF",
        "glyph": "A",
        "show_on_bar": True,
        "busy_style": "ring",
        "always_online": False,
    },
    {
        "id": "nova",
        "name": "Nova",
        "role": "agent",
        "color": "#FF739E",
        "glyph": "N",
        "show_on_bar": True,
        "busy_style": "arc",
        "always_online": False,
    },
    {
        "id": "quill",
        "name": "Quill",
        "role": "agent",
        "color": "#FF9E38",
        "glyph": "Q",
        "show_on_bar": True,
        "busy_style": "arc",
        "always_online": False,
    },
]


def home_dir() -> str:
    return os.path.abspath(os.path.expanduser(os.environ.get("SMARTBAR_HOME", "~/.smartbar")))


def config_path() -> str:
    return os.path.join(home_dir(), "config.json")


def tokens_path() -> str:
    return os.path.join(home_dir(), "tokens.json")


def webhooks_path() -> str:
    return os.path.join(home_dir(), "webhooks.json")


def db_path() -> str:
    return os.path.join(home_dir(), "hub.db")


def avatars_dir() -> str:
    return os.path.join(home_dir(), "avatars")


def public_url_path() -> str:
    return os.path.join(home_dir(), "public_url.txt")


def bar_config_path() -> str:
    return os.path.join(home_dir(), "bar.json")


def ensure_home() -> str:
    path = home_dir()
    os.makedirs(path, exist_ok=True)
    os.makedirs(avatars_dir(), exist_ok=True)
    try:
        os.chmod(path, 0o700)
    except OSError:
        pass
    return path


def load_json(path: str, default: Any) -> Any:
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return deepcopy(default)


def save_json(path: str, obj: Any, mode: int = 0o600) -> None:
    ensure_home()
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(obj, f, indent=2, ensure_ascii=False)
        f.write("\n")
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def default_config(demo: bool = True) -> dict:
    participants = deepcopy(DEMO_PARTICIPANTS) if demo else [deepcopy(DEMO_PARTICIPANTS[0])]
    return {
        "version": 1,
        "bind": os.environ.get("SMARTBAR_BIND", DEFAULT_BIND),
        "port": int(os.environ.get("SMARTBAR_PORT", str(DEFAULT_PORT))),
        "hub_url": os.environ.get("SMARTBAR_HUB_URL", f"http://127.0.0.1:{DEFAULT_PORT}"),
        "public_url": os.environ.get("SMARTBAR_PUBLIC_URL", ""),
        "timezone": os.environ.get("SMARTBAR_TZ", "UTC"),
        "online_timeout_s": 90,
        "operator_id": "operator",
        "participants": participants,
    }


def validate_id(pid: str) -> str:
    pid = (pid or "").strip().lower()
    if not ID_RE.match(pid):
        raise ValueError("id must match ^[a-z][a-z0-9_-]{0,31}$")
    return pid


def normalize_participant(raw: dict) -> dict:
    pid = validate_id(str(raw.get("id", "")))
    role = str(raw.get("role") or "agent").strip().lower()
    if role not in ("agent", "operator"):
        raise ValueError("role must be agent or operator")
    name = str(raw.get("name") or pid).strip()[:64] or pid
    color = str(raw.get("color") or "#FFFFFF").strip()
    if not re.match(r"^#[0-9A-Fa-f]{6}$", color):
        color = "#FFFFFF"
    glyph = str(raw.get("glyph") or name[:1] or "?").strip()[:2] or "?"
    busy = str(raw.get("busy_style") or "arc").strip().lower()
    if busy not in ("arc", "ring"):
        busy = "arc"
    return {
        "id": pid,
        "name": name,
        "role": role,
        "color": color,
        "glyph": glyph,
        "show_on_bar": bool(raw.get("show_on_bar", role != "operator")),
        "busy_style": busy,
        "always_online": bool(raw.get("always_online", role == "operator")),
    }


def load_config() -> dict:
    cfg = load_json(config_path(), {})
    if not cfg:
        return {}
    base = default_config(demo=False)
    base.update({k: cfg[k] for k in cfg if k != "participants"})
    parts = []
    for p in cfg.get("participants") or []:
        try:
            parts.append(normalize_participant(p))
        except ValueError:
            continue
    if not any(p["role"] == "operator" for p in parts):
        parts.insert(0, normalize_participant(DEMO_PARTICIPANTS[0]))
    base["participants"] = parts
    base["port"] = int(base.get("port") or DEFAULT_PORT)
    base["bind"] = str(base.get("bind") or DEFAULT_BIND)
    return base


def save_config(cfg: dict) -> None:
    save_json(config_path(), cfg, 0o600)


def load_tokens() -> dict:
    data = load_json(tokens_path(), {})
    return data if isinstance(data, dict) else {}


def save_tokens(tokens: dict) -> None:
    save_json(tokens_path(), tokens, 0o600)
    try:
        os.chmod(tokens_path(), stat.S_IRUSR | stat.S_IWUSR)
    except OSError:
        pass


def new_token() -> str:
    return secrets.token_urlsafe(32)


def ensure_tokens(cfg: dict) -> dict:
    tokens = load_tokens()
    changed = False
    ids = {p["id"] for p in cfg.get("participants") or []}
    for pid in ids:
        if not tokens.get(pid):
            tokens[pid] = new_token()
            changed = True
    for stale in [k for k in tokens if k not in ids]:
        tokens.pop(stale, None)
        changed = True
    if changed or not os.path.exists(tokens_path()):
        save_tokens(tokens)
    return tokens


def write_bar_config(cfg: dict) -> None:
    """Public bar settings (no tokens). The macOS app reads this file."""
    bar = {
        "hub_url": cfg.get("hub_url") or f"http://127.0.0.1:{cfg.get('port', DEFAULT_PORT)}",
        "operator_id": cfg.get("operator_id") or "operator",
        "participants": [
            {
                "id": p["id"],
                "name": p["name"],
                "color": p["color"],
                "glyph": p["glyph"],
                "show_on_bar": p["show_on_bar"],
                "busy_style": p["busy_style"],
            }
            for p in cfg.get("participants") or []
        ],
    }
    save_json(bar_config_path(), bar, 0o644)


def write_operator_token_file(cfg: dict, tokens: dict) -> None:
    op = cfg.get("operator_id") or "operator"
    tok = tokens.get(op)
    if not tok:
        return
    path = os.path.join(home_dir(), "operator.token")
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(tok + "\n")
    os.chmod(path, 0o600)


def init_home(demo: bool = True, force: bool = False) -> dict:
    ensure_home()
    if os.path.exists(config_path()) and not force:
        cfg = load_config()
    else:
        cfg = default_config(demo=demo)
        save_config(cfg)
    tokens = ensure_tokens(cfg)
    write_bar_config(cfg)
    write_operator_token_file(cfg, tokens)
    return cfg


def participant_map(cfg: dict) -> dict:
    return {p["id"]: p for p in cfg.get("participants") or []}


def public_url(cfg: dict) -> str:
    env = (os.environ.get("SMARTBAR_PUBLIC_URL") or "").strip().rstrip("/")
    if env:
        return env
    file_url = ""
    try:
        with open(public_url_path(), encoding="utf-8") as f:
            file_url = f.read().strip().rstrip("/")
    except Exception:
        pass
    return file_url or str(cfg.get("public_url") or "").rstrip("/")
