"""Everything a bot can be handed to get onto the hub: one command, plain instructions, or an MCP config."""
from __future__ import annotations

import html
import json
import os
import re
import shlex
import urllib.parse
from datetime import datetime
from typing import Optional

from .config import is_loopback_url, launcher_path
from .i18n import t
from .netutil import is_private_address

TEMPLATES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "templates")
MARK = re.compile(r"@@([A-Z_]+)@@")
MCP_SERVER_NAME = "smartbar"


def _template(name: str) -> str:
    with open(os.path.join(TEMPLATES, name), encoding="utf-8") as f:
        return f.read()


def _fill(text: str, values: dict[str, str]) -> str:
    return MARK.sub(lambda m: values[m.group(1)], text)


def _words(text: str) -> str:
    """Text as a quoted shell word made of plain ASCII, to be shown with printf %b.

    Some shells damage multi-byte characters when a script reaches them through a pipe, and a name must
    never be able to run as code. This takes care of both.
    """
    text = text.replace("\\", "\\\\")
    return shlex.quote("".join(c if c.isascii() else "".join(f"\\0{b:o}" for b in c.encode()) for c in text))


def _is_near(base: str) -> bool:
    host = urllib.parse.urlparse(base).hostname or ""
    return host == "localhost" or host.endswith(".local") or is_private_address(host)


def join_link(base: str, code: str) -> str:
    return f"{base.rstrip('/')}/join/{code}"


def join_command(link: str) -> str:
    return f"curl -fsSL {link} | sh"


def join_script(inv: dict, hubs: list[str], lang: str) -> str:
    name = inv["name"]
    bar = _fill(
        _template("bar.sh"),
        {
            "HUBS": shlex.quote(" ".join(hubs)),
            "DIRECT": "'*'" if _is_near(hubs[0]) else "''",
            "LANG": lang,
            "T_UNREACHABLE": _words(t(lang, "sh_unreachable", url=hubs[0])),
            "T_USAGE": _words(t(lang, "sh_usage")),
            "T_CONNECTED": _words("✓ " + t(lang, "sh_connected", name=name)),
            "T_READ": _words(t(lang, "sh_read")),
            "T_SEND": _words(t(lang, "sh_send")),
            "T_EXAMPLE": _words(t(lang, "sh_example", name=name.replace('"', "'"))),
            "T_WHO": _words(t(lang, "sh_who")),
            "T_BUSY": _words(t(lang, "sh_busy")),
            "T_BUSY_EXAMPLE": _words(t(lang, "sh_busy_example")),
            "T_IDLE": _words(t(lang, "sh_idle")),
            "T_AGENT": _words(t(lang, "sh_agent")),
        },
    )
    return _fill(
        _template("join.sh"),
        {
            "BOT": shlex.quote(inv["id"]),
            "TOKEN": inv["token"],
            "BAR": bar.rstrip("\n"),
            "T_CURL": _words(t(lang, "sh_curl")),
            "T_FOLDER": _words(t(lang, "sh_folder")),
        },
    )


def failed_script(message: str) -> str:
    """Sent to `curl … | sh` when a link is no longer good, so the person reads a sentence and not an error code."""
    return f"printf '%b\\n' {_words(message)} >&2\nexit 1\n"


def instructions(inv: dict, base: str, lang: str) -> str:
    return "\n".join(
        [
            t(lang, "ai_intro", name=inv["name"]),
            "",
            t(lang, "ai_shell"),
            join_command(join_link(base, inv["code"])),
            "",
            t(lang, "ai_http", url=base),
            f"Authorization: Bearer {inv['token']}",
            "• " + t(lang, "ai_hello"),
            "• " + t(lang, "ai_inbox"),
            "• " + t(lang, "ai_send"),
            "• " + t(lang, "ai_who"),
            "",
            t(lang, "ai_done"),
            t(lang, "ai_unreachable"),
            t(lang, "ai_private"),
        ]
    )


def mcp_config(token: str, base: str) -> dict:
    """The MCP settings for one bot.

    On this Mac it is a local command, because Claude Desktop accepts nothing else: it discards its whole
    MCP section when it finds a web address in there. Other devices do not have that command, so they
    get the address instead.
    """
    launcher = launcher_path()
    if is_loopback_url(base) and os.path.exists(launcher):
        # No address here: the command looks up where the hub on this Mac is, so a changed port is no problem.
        server: dict = {"command": launcher, "args": ["mcp"], "env": {"SMARTBAR_TOKEN": token}}
    else:
        server = {"type": "http", "url": base + "/mcp", "headers": {"Authorization": "Bearer " + token}}
    return {"mcpServers": {MCP_SERVER_NAME: server}}


def invite_bundle(inv: dict, base: str, lang: str) -> dict:
    link = join_link(base, inv["code"])
    return {
        "url": link,
        "command": join_command(link),
        "instructions": instructions(inv, base, lang),
        "mcp": json.dumps(mcp_config(inv["token"], base), indent=2, ensure_ascii=False),
    }


def _date(ts: float, lang: str) -> str:
    d = datetime.fromtimestamp(ts)
    if lang == "zh":
        return f"{d.month}月{d.day}日"
    if lang == "fr":
        months = "janvier février mars avril mai juin juillet août septembre octobre novembre décembre".split()
        return f"{'1er' if d.day == 1 else d.day} {months[d.month - 1]}"
    return f"{d.strftime('%B')} {d.day}"


def invite_page(inv: dict, base: str, lang: str) -> str:
    bundle = invite_bundle(inv, base, lang)
    e = html.escape
    return _fill(
        _template("join.html"),
        {
            "LANG": "zh-Hans" if lang == "zh" else lang,
            "TITLE": e(t(lang, "page_title", name=inv["name"])),
            "GLYPH": e(inv["glyph"]),
            "COLOR": e(inv["color"]),
            "LEAD": e(t(lang, "page_lead")),
            "AI": e(t(lang, "page_ai")),
            "AI_HINT": e(t(lang, "page_ai_hint")),
            "AI_TEXT": e(bundle["instructions"]),
            "COMMAND": e(t(lang, "page_command")),
            "COMMAND_HINT": e(t(lang, "page_command_hint")),
            "COMMAND_TEXT": e(bundle["command"]),
            "MCP": e(t(lang, "page_mcp")),
            "MCP_HINT": e(t(lang, "page_mcp_hint")),
            "MCP_TEXT": e(bundle["mcp"]),
            "COPY": e(t(lang, "page_copy")),
            "COPIED": e(t(lang, "page_copied")),
            "PRIVATE": e(t(lang, "page_private", date=_date(inv["expires"], lang))),
        },
    )


def message_page(title: str, body: str, lang: str) -> str:
    """A calm page with one sentence, used instead of a bare error."""
    return _fill(
        _template("message.html"),
        {"LANG": "zh-Hans" if lang == "zh" else lang, "TITLE": html.escape(title), "BODY": html.escape(body)},
    )


def wanted_format(query: Optional[str], accept: str) -> str:
    if query in ("sh", "json", "html"):
        return query
    accept = accept.lower()
    if "text/html" in accept:
        return "html"
    if "application/json" in accept:
        return "json"
    return "sh"
