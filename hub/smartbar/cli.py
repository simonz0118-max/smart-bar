"""smartbar command line: run the hub, invite bots, join, and look after tokens."""
from __future__ import annotations

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Optional

from .config import (
    DEFAULT_PORT,
    bar_config_path,
    config_path,
    ensure_tokens,
    home_dir,
    init_home,
    load_config,
    load_json,
    load_tokens,
    new_token,
    normalize_participant,
    save_config,
    save_tokens,
    tokens_path,
    write_bar_config,
    write_operator_token_file,
)
from .i18n import pick_lang
from .netutil import open_hub
from . import sign as signing


class CliError(Exception):
    pass


def _print(obj) -> None:
    if isinstance(obj, (dict, list)):
        print(json.dumps(obj, indent=2, ensure_ascii=False))
    else:
        print(obj)


def _hub_url(cfg: Optional[dict] = None) -> str:
    """Where the hub is. bar.json is written by the running hub, so it also knows a changed port."""
    env = os.environ.get("SMARTBAR_HUB_URL")
    live = load_json(bar_config_path(), {}).get("hub_url")
    return str(env or live or (cfg or {}).get("hub_url") or f"http://127.0.0.1:{DEFAULT_PORT}").rstrip("/")


def _call(url: str, token: str = "", body: Optional[dict] = None, timeout: float = 15) -> Any:
    headers = {"Content-Type": "application/json", "Accept": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    data = None if body is None else json.dumps(body).encode()
    try:
        with open_hub(urllib.request.Request(url, data=data, headers=headers), timeout=timeout) as r:
            return json.loads(r.read().decode() or "{}")
    except urllib.error.HTTPError as e:
        raw = e.read().decode(errors="replace")
        try:
            parsed = json.loads(raw)
            raw = parsed.get("message") or parsed.get("error") or raw
        except (ValueError, AttributeError):
            pass
        raise CliError(raw) from e
    except (OSError, ValueError) as e:
        raise CliError("Could not reach the hub. Open Smart Bar, or run: smartbar serve") from e


def _as_operator(path: str, body: Optional[dict] = None) -> Any:
    cfg = load_config()
    token = os.environ.get("SMARTBAR_TOKEN") or load_tokens().get((cfg or {}).get("operator_id") or "operator")
    if not token:
        raise CliError("The hub is not set up yet. Run: smartbar serve")
    return _call(_hub_url(cfg) + path, token, body)


def cmd_init(args) -> int:
    cfg = init_home(demo=args.demo, force=args.force)
    print(f"Smart Bar home: {home_dir()}")
    print(f"Config: {config_path()}")
    print(f"Tokens: {tokens_path()} (mode 0600, not printed)")
    print(f"Bar config: {bar_config_path()}")
    print(f"Operator id: {cfg.get('operator_id')}")
    print("Participants:")
    for p in cfg.get("participants") or []:
        print(f"  {p['id']:16} {p['name']:16} role={p['role']}")
    print("Start the hub with `smartbar serve`, then add a bot with `smartbar invite --name Claude`.")
    return 0


def cmd_serve(args) -> int:
    from .server import serve

    return serve(bind=args.bind, port=args.port, managed=args.managed)


def cmd_invite(args) -> int:
    lang = pick_lang(args.lang, os.environ.get("LANG"))
    invite = _as_operator("/invites", {"name": args.name, "lang": lang})["invite"]
    place = invite["here"]
    if args.nearby:
        place = invite["public"] or invite["nearby"]
        if not place:
            raise CliError("This hub only listens on this computer. Turn on Nearby Devices in Smart Bar › Settings › Hub.")
    if args.mcp:
        print(place["mcp"])
    elif args.command:
        print(place["command"])
    else:
        print(place["instructions"])
    return 0


def cmd_join(args) -> int:
    link = args.link.strip()
    base, _, code = link.partition("/join/")
    if not code:
        raise CliError("Paste the whole invite link, for example: smartbar join http://127.0.0.1:8799/join/…")
    me = _call(base + "/join", body={"invite": code})
    url, token = me["hub_url"], me["token"]
    print(f"{me['name']} is on Smart Bar. Keep this running to stay online. Press Control-C to leave.")
    print()
    print(f"export SMARTBAR_HUB_URL={url}")
    print(f"export SMARTBAR_TOKEN={token}", flush=True)
    if args.once:
        return 0
    try:
        while True:
            time.sleep(30)
            try:
                _call(url + "/heartbeat", token, {})
            except CliError as e:
                print(e, file=sys.stderr, flush=True)
    except KeyboardInterrupt:
        _call(url + "/heartbeat", token, {"online": False})
    return 0


def cmd_mcp(_args) -> int:
    token = os.environ.get("SMARTBAR_TOKEN", "")
    if not token:
        raise CliError("SMARTBAR_TOKEN is missing. In Smart Bar, choose Add Bot and copy the MCP config.")
    from .mcp import run_stdio

    return run_stdio(_hub_url, token)


def cmd_approve(args) -> int:
    waiting = _as_operator("/status").get("pairing") or []
    if args.digits:
        waiting = [w for w in waiting if w["digits"] == args.digits]
    if not waiting:
        raise CliError("No Mac is waiting to connect.")
    if len(waiting) > 1:
        for w in waiting:
            print(f"{w['digits']}  {w['name']}")
        raise CliError("More than one Mac is waiting. Run: smartbar approve <digits>")
    _as_operator("/admin/pairing", {"id": waiting[0]["id"], "allow": True})
    print(f"{waiting[0]['name']} can now use this hub.")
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
    cfg = load_config() or init_home()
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
        raise CliError(str(e)) from e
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
        raise CliError("hub is not initialized")
    pid = args.id.strip().lower()
    if pid == (cfg.get("operator_id") or "operator"):
        raise CliError("cannot remove the operator")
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
            raise CliError("unknown participant")
        tokens[pid] = new_token()
        save_tokens(tokens)
        write_operator_token_file(cfg, tokens)
    tok = tokens.get(pid)
    if not tok:
        raise CliError("unknown participant")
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
    bind = os.environ.get("SMARTBAR_BIND") or (cfg or {}).get("bind") or "127.0.0.1"
    print(f"bind: {bind}")
    if bind not in ("127.0.0.1", "localhost", "::1") and os.environ.get("SMARTBAR_ALLOW_PUBLIC_BIND") != "1":
        print("note: hub is configured to bind beyond localhost")
    try:
        health = _call(_hub_url(cfg) + "/health", timeout=3)
        print(f"hub: running at {_hub_url(cfg)} version={health.get('version', '1.0.0')}")
    except CliError:
        print(f"hub: not running at {_hub_url(cfg)}")
    return 0 if ok else 1


def _token_for(pid: str, explicit: str = "") -> str:
    pid = (pid or "").strip().lower()
    return explicit or os.environ.get("SMARTBAR_TOKEN") or (load_tokens().get(pid) if pid else "") or ""


def cmd_heartbeat(args) -> int:
    cfg = load_config() or {}
    pid = args.id.strip().lower()
    tok = args.token or os.environ.get("SMARTBAR_TOKEN") or load_tokens().get(pid)
    if not tok:
        raise CliError("missing token: pass --token or SMARTBAR_TOKEN")
    url = _hub_url(cfg) + "/heartbeat"
    interval = max(5, int(args.interval))
    print(f"heartbeat {pid} every {interval}s busy={args.busy} -> {url}", flush=True)
    while True:
        try:
            _call(url, tok, {"busy": args.busy, "detail": args.detail or ""}, timeout=8)
        except CliError as e:
            print(f"heartbeat failed: {e}", file=sys.stderr, flush=True)
        if args.once:
            return 0
        time.sleep(interval)


def cmd_keygen(args) -> int:
    pid = (args.id or os.environ.get("SMARTBAR_ID") or "bot").strip().lower()
    pair = signing.write_keypair(pid)
    if args.register:
        token = _token_for(pid, args.token)
        if not token:
            raise CliError("No token for this bot. Pass --id, --token, or SMARTBAR_TOKEN.")
        _call(_hub_url() + "/key", token, {"public_key": pair["public_pem"]})
    if args.public:
        print(pair["public_pem"], end="")
    else:
        print(f"private key: {pair['private_path']} (mode 0600, not printed)")
        print(f"public key:  {pair['public_path']}")
        print(pair["public_pem"], end="")
    return 0


def cmd_send(args) -> int:
    sender = (args.id or os.environ.get("SMARTBAR_ID") or "").strip().lower()
    token = _token_for(sender, args.token)
    if not token:
        raise CliError("missing token: pass --id, --token, or SMARTBAR_TOKEN")
    text = args.text if args.text is not None else sys.stdin.read()
    thread = args.thread or None
    if args.sign:
        try:
            key = signing.load_private_key(sender, args.key)
        except signing.SignError as e:
            raise CliError(str(e)) from e
        if not sender:
            # The signature label is cosmetic; the pinned key is what receivers check.
            sender = "sender"
        text = signing.sign_body(key, sender, thread, text)
    body = {"to": args.to, "text": text}
    if thread:
        body["thread"] = thread
    _print(_call(_hub_url() + "/send", token, body))
    return 0


def cmd_verify(args) -> int:
    text = args.text if args.text is not None else sys.stdin.read()
    key = args.key
    if not key and args.id:
        pub = signing.key_paths(args.id.strip().lower())[1]
        if os.path.isfile(pub):
            key = pub
    if not key:
        raise CliError("pass --key with the sender's public key")
    store = None if args.no_replay else signing.NonceStore(args.nonce_store or None)
    try:
        result = signing.verify_text(
            open(key, encoding="utf-8").read() if os.path.isfile(key) else key,
            text,
            args.thread or None,
            max_age_s=args.max_age,
            nonce_store=store,
        )
    except signing.SignError as e:
        raise CliError(str(e)) from e
    _print(result)
    return 0


def cmd_ack(args) -> int:
    pid = (args.id or os.environ.get("SMARTBAR_ID") or "").strip().lower()
    if not pid:
        cfg = load_config() or {}
        pid = str(cfg.get("operator_id") or "operator")
    token = _token_for(pid, args.token)
    if not token:
        raise CliError("missing token: pass --id, --token, or SMARTBAR_TOKEN")
    body: dict = {}
    if args.stale:
        body["stale"] = True
    elif args.older_than is not None:
        body["older_than"] = args.older_than
    elif args.all:
        body["all"] = True
    else:
        body["ids"] = args.ids
    _print(_call(_hub_url() + "/ack", token, body))
    return 0


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="smartbar", description="Smart Bar hub CLI")
    sub = p.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("serve", help="run the hub (this computer only, unless you choose otherwise)")
    s.add_argument("--bind", default=None)
    s.add_argument("--port", type=int, default=None)
    s.add_argument("--managed", action="store_true", help=argparse.SUPPRESS)
    s.set_defaults(func=cmd_serve)

    s = sub.add_parser("invite", help="print an invite that you can paste to any bot")
    s.add_argument("--name", default="", help="name shown on the dock, for example Claude")
    s.add_argument("--nearby", action="store_true", help="for a bot on another device")
    kind = s.add_mutually_exclusive_group()
    kind.add_argument("--command", action="store_true", help="only the one-line join command")
    kind.add_argument("--mcp", action="store_true", help="only the MCP config")
    s.add_argument("--lang", default="", choices=["", "en", "zh", "fr"])
    s.set_defaults(func=cmd_invite)

    s = sub.add_parser("join", help="join a hub with an invite link and stay online")
    s.add_argument("link")
    s.add_argument("--once", action="store_true", help="join, print the key, and exit")
    s.set_defaults(func=cmd_join)

    s = sub.add_parser("mcp", help="MCP server on standard input and output, started by AI apps")
    s.set_defaults(func=cmd_mcp)

    s = sub.add_parser("approve", help="let a waiting Mac use this hub")
    s.add_argument("digits", nargs="?", default="")
    s.set_defaults(func=cmd_approve)

    s = sub.add_parser("init", help="create ~/.smartbar config and tokens (serve does this for you)")
    s.add_argument("--demo", action="store_true", help="add three example bots")
    s.add_argument("--minimal", action="store_true", help=argparse.SUPPRESS)
    s.add_argument("--force", action="store_true", help="overwrite existing config")
    s.set_defaults(func=cmd_init)

    s = sub.add_parser("list", help="list participants")
    s.set_defaults(func=cmd_list)

    s = sub.add_parser("register", help="register an agent or operator by hand")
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

    s = sub.add_parser("doctor", help="check local config, token permissions, and the hub")
    s.set_defaults(func=cmd_doctor)

    s = sub.add_parser("keygen", help="make an Ed25519 signing key for a bot")
    s.add_argument("--id", default="", help="bot id; keys are stored in ~/.smartbar/keys")
    s.add_argument("--public", action="store_true", help="print only the public key")
    s.add_argument("--register", action="store_true", help="pin the public key on the hub")
    s.add_argument("--token", default="")
    s.set_defaults(func=cmd_keygen)

    s = sub.add_parser("send", help="send a message, optionally signed")
    s.add_argument("--to", required=True)
    s.add_argument("--text", default=None)
    s.add_argument("--thread", default="")
    s.add_argument("--sign", action="store_true")
    s.add_argument("--id", default="", help="sender id, used in the signature label and default key path")
    s.add_argument("--key", default="", help="private key path or PEM")
    s.add_argument("--token", default="")
    s.set_defaults(func=cmd_send)

    s = sub.add_parser("verify", help="check a signed message")
    s.add_argument("--key", default="", help="sender public key path, PEM, or base64")
    s.add_argument("--id", default="", help="load the pinned public key for this sender id")
    s.add_argument("--thread", default="")
    s.add_argument("--text", default=None)
    s.add_argument("--max-age", type=float, default=signing.DEFAULT_MAX_AGE_S)
    s.add_argument("--nonce-store", default="")
    s.add_argument("--no-replay", action="store_true", help="do not record or reject used nonces")
    s.set_defaults(func=cmd_verify)

    s = sub.add_parser("ack", help="mark messages read, including stale unread")
    s.add_argument("--id", default="", help="bot id; looks up the token in tokens.json")
    s.add_argument("--token", default="")
    s.add_argument("--all", action="store_true")
    s.add_argument("--stale", action="store_true", help="ack unread messages older than 30 minutes")
    s.add_argument("--older-than", type=float, default=None)
    s.add_argument("ids", nargs="*", type=int)
    s.set_defaults(func=cmd_ack)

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
    try:
        return int(args.func(args) or 0)
    except CliError as e:
        print(e, file=sys.stderr)
        return 2
