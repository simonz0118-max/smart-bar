"""smartbar CLI: init, serve, register agents, print tokens."""
from __future__ import annotations

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request

from .config import (
    bar_config_path,
    config_path,
    default_config,
    ensure_tokens,
    home_dir,
    init_home,
    load_config,
    load_tokens,
    new_token,
    normalize_participant,
    save_config,
    save_tokens,
    tokens_path,
    write_bar_config,
    write_operator_token_file,
)


def _print(obj) -> None:
    if isinstance(obj, (dict, list)):
        print(json.dumps(obj, indent=2, ensure_ascii=False))
    else:
        print(obj)


def cmd_init(args) -> int:
    cfg = init_home(demo=not args.minimal, force=args.force)
    tokens = load_tokens()
    print(f"Smart Bar home: {home_dir()}")
    print(f"Config: {config_path()}")
    print(f"Tokens: {tokens_path()} (mode 0600, not printed)")
    print(f"Bar config: {bar_config_path()}")
    print(f"Operator id: {cfg.get('operator_id')}")
    print("Participants:")
    for p in cfg.get("participants") or []:
        print(f"  {p['id']:16} {p['name']:16} role={p['role']}")
    print("Run `smartbar token --id operator` to print a token.")
    print("Start the hub with `smartbar serve`.")
    _ = tokens
    return 0


def cmd_serve(args) -> int:
    if not load_config():
        init_home(demo=True)
    from .server import serve

    serve(bind=args.bind, port=args.port)
    return 0


def cmd_list(_args) -> int:
    cfg = load_config() or init_home()
    _print(
        [
            {"id": p["id"], "name": p["name"], "role": p["role"], "show_on_bar": p["show_on_bar"]}
            for p in cfg.get("participants") or []
        ]
    )
    return 0


def cmd_register(args) -> int:
    cfg = load_config() or init_home(demo=False)
    try:
        part = normalize_participant(
            {
                "id": args.id,
                "name": args.name or args.id,
                "role": args.role,
                "color": args.color,
                "glyph": args.glyph,
                "show_on_bar": not args.hide,
                "busy_style": args.busy_style,
                "always_online": args.role == "operator",
            }
        )
    except ValueError as e:
        print(str(e), file=sys.stderr)
        return 2
    parts = [p for p in cfg.get("participants") or [] if p["id"] != part["id"]]
    parts.append(part)
    cfg["participants"] = parts
    save_config(cfg)
    tokens = ensure_tokens(cfg)
    write_bar_config(cfg)
    write_operator_token_file(cfg, tokens)
    print(f"registered {part['id']}")
    if args.show_token:
        print(tokens[part["id"]])
    else:
        print(f"token stored in {tokens_path()} — print with: smartbar token --id {part['id']}")
    return 0


def cmd_unregister(args) -> int:
    cfg = load_config()
    if not cfg:
        print("hub is not initialized", file=sys.stderr)
        return 2
    pid = args.id.strip().lower()
    if pid == (cfg.get("operator_id") or "operator"):
        print("cannot remove the operator", file=sys.stderr)
        return 2
    cfg["participants"] = [p for p in cfg.get("participants") or [] if p["id"] != pid]
    save_config(cfg)
    tokens = load_tokens()
    tokens.pop(pid, None)
    save_tokens(tokens)
    write_bar_config(cfg)
    print(f"removed {pid}")
    return 0


def cmd_token(args) -> int:
    cfg = load_config() or init_home()
    tokens = ensure_tokens(cfg)
    pid = (args.id or cfg.get("operator_id") or "operator").strip().lower()
    if args.rotate:
        if pid not in {p["id"] for p in cfg.get("participants") or []}:
            print("unknown participant", file=sys.stderr)
            return 2
        tokens[pid] = new_token()
        save_tokens(tokens)
        write_operator_token_file(cfg, tokens)
    tok = tokens.get(pid)
    if not tok:
        print("unknown participant", file=sys.stderr)
        return 2
    print(tok)
    return 0


def cmd_doctor(_args) -> int:
    home = home_dir()
    ok = True
    print(f"home: {home} {'ok' if os.path.isdir(home) else 'MISSING'}")
    if not os.path.isdir(home):
        ok = False
    cfg = load_config()
    print(f"config: {config_path()} {'ok' if cfg else 'MISSING'}")
    if not cfg:
        ok = False
    tok_path = tokens_path()
    if os.path.exists(tok_path):
        mode = os.stat(tok_path).st_mode & 0o777
        print(f"tokens: {tok_path} mode={oct(mode)}")
        if mode & 0o077:
            print("warning: tokens.json is group/world readable")
            ok = False
    else:
        print("tokens: MISSING")
        ok = False
    bind = (cfg or {}).get("bind") or os.environ.get("SMARTBAR_BIND") or "127.0.0.1"
    print(f"bind: {bind}")
    if bind not in ("127.0.0.1", "localhost", "::1") and os.environ.get("SMARTBAR_ALLOW_PUBLIC_BIND") != "1":
        print("note: hub is configured to bind beyond localhost")
    return 0 if ok else 1


def _hub_url(cfg) -> str:
    return (os.environ.get("SMARTBAR_HUB_URL") or (cfg or {}).get("hub_url") or "http://127.0.0.1:8799").rstrip("/")


def cmd_heartbeat(args) -> int:
    cfg = load_config() or {}
    tokens = load_tokens()
    pid = args.id.strip().lower()
    tok = args.token or os.environ.get("SMARTBAR_TOKEN") or tokens.get(pid)
    if not tok:
        print("missing token: pass --token or SMARTBAR_TOKEN", file=sys.stderr)
        return 2
    url = _hub_url(cfg) + "/heartbeat"
    interval = max(5, int(args.interval))
    busy = args.busy
    print(f"heartbeat {pid} every {interval}s busy={busy} -> {url}", flush=True)
    while True:
        payload = json.dumps({"busy": busy, "detail": args.detail or ""}).encode()
        req = urllib.request.Request(
            url,
            data=payload,
            headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=8) as r:
                r.read()
        except urllib.error.URLError as e:
            print(f"heartbeat failed: {e}", file=sys.stderr, flush=True)
        if args.once:
            return 0
        time.sleep(interval)


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="smartbar", description="Smart Bar hub CLI")
    sub = p.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("init", help="create ~/.smartbar config and tokens")
    s.add_argument("--minimal", action="store_true", help="operator only, no demo agents")
    s.add_argument("--force", action="store_true", help="overwrite existing config")
    s.set_defaults(func=cmd_init)

    s = sub.add_parser("serve", help="run the hub (binds localhost by default)")
    s.add_argument("--bind", default=None)
    s.add_argument("--port", type=int, default=None)
    s.set_defaults(func=cmd_serve)

    s = sub.add_parser("list", help="list participants")
    s.set_defaults(func=cmd_list)

    s = sub.add_parser("register", help="register an agent or operator")
    s.add_argument("--id", required=True)
    s.add_argument("--name", default="")
    s.add_argument("--role", default="agent", choices=["agent", "operator"])
    s.add_argument("--color", default="#FFFFFF")
    s.add_argument("--glyph", default="")
    s.add_argument("--busy-style", default="arc", choices=["arc", "ring"])
    s.add_argument("--hide", action="store_true", help="do not show on the dock")
    s.add_argument("--show-token", action="store_true")
    s.set_defaults(func=cmd_register)

    s = sub.add_parser("unregister", help="remove a participant")
    s.add_argument("--id", required=True)
    s.set_defaults(func=cmd_unregister)

    s = sub.add_parser("token", help="print a participant token")
    s.add_argument("--id", default="")
    s.add_argument("--rotate", action="store_true")
    s.set_defaults(func=cmd_token)

    s = sub.add_parser("doctor", help="check local config and token permissions")
    s.set_defaults(func=cmd_doctor)

    s = sub.add_parser("heartbeat", help="keep a CLI agent visible as online/busy")
    s.add_argument("--id", required=True)
    s.add_argument("--token", default="")
    s.add_argument("--interval", type=int, default=30)
    s.add_argument("--busy", action="store_true")
    s.add_argument("--detail", default="")
    s.add_argument("--once", action="store_true")
    s.set_defaults(func=cmd_heartbeat)
    return p


def main(argv=None) -> int:
    args = build_parser().parse_args(argv)
    return int(args.func(args) or 0)
