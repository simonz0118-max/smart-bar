"""Outbound HTTP helpers, SSRF guards, and a few facts about this machine's network."""
from __future__ import annotations

import functools
import ipaddress
import json
import re
import socket
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

from . import __version__

USER_AGENT = "smartbar-hub/" + __version__


_direct = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def open_hub(req: urllib.request.Request, timeout: float):
    """Open a request to a hub. A system-wide proxy is for the internet, so this computer and its network skip it."""
    host = urllib.parse.urlparse(req.full_url).hostname or ""
    near = host == "localhost" or host.endswith(".local") or is_private_address(host)
    return _direct.open(req, timeout=timeout) if near else urllib.request.urlopen(req, timeout=timeout)


def http_post_json(url: str, payload: dict, headers: dict | None = None, timeout: int = 15) -> int:
    data = json.dumps(payload, ensure_ascii=False).encode()
    h = {"Content-Type": "application/json", "User-Agent": USER_AGENT}
    if headers:
        h.update(headers)
    req = urllib.request.Request(url, data=data, headers=h, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code
    except Exception:
        return 0


def safe_public_https_url(url: str) -> bool:
    try:
        u = urllib.parse.urlparse(url)
        if u.scheme != "https" or not u.hostname:
            return False
        port = u.port or 443
        for info in socket.getaddrinfo(u.hostname, port):
            ip = ipaddress.ip_address(info[4][0])
            if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved or ip.is_multicast:
                return False
        return True
    except Exception:
        return False


def fetch_https_image(url: str, max_bytes: int) -> bytes:
    if not safe_public_https_url(url):
        raise ValueError("url must be a public https URL")
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=15) as r:
        final = r.geturl()
        if urllib.parse.urlparse(final).scheme != "https":
            raise ValueError("redirect to non-https")
        data = r.read(max_bytes + 1)
    if len(data) > max_bytes:
        raise ValueError("image too large (>2MB)")
    return data


def is_private_address(address: str) -> bool:
    try:
        ip = ipaddress.ip_address(address.split("%")[0])
    except ValueError:
        return False
    return ip.is_private or ip.is_loopback or ip.is_link_local


def _run(*args: str) -> str:
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=3).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def parse_ifconfig(text: str) -> list[str]:
    """Private IPv4 addresses of active Wi-Fi and Ethernet ports (en*), skipping VPN tunnels."""
    found: list[tuple[int, str]] = []
    for block in re.split(r"\n(?=\S)", text):
        head = re.match(r"en(\d+):", block)
        if not head or "status: inactive" in block:
            continue
        for address in re.findall(r"^\s+inet (\d+\.\d+\.\d+\.\d+)", block, re.M):
            ip = ipaddress.ip_address(address)
            if ip.is_private and not ip.is_link_local:
                found.append((int(head.group(1)), address))
    return [address for _, address in sorted(found)]


def lan_address() -> str:
    """The address other devices on the same network can use, or "" when there is none."""
    if sys.platform == "darwin":
        found = parse_ifconfig(_run("/sbin/ifconfig"))
        if found:
            return found[0]
    try:
        # Connecting a UDP socket sends nothing. It only asks the system which address it would use.
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("192.0.2.1", 9))
            address = s.getsockname()[0]
    except OSError:
        return ""
    return address if is_private_address(address) and not address.startswith("127.") else ""


@functools.lru_cache(maxsize=1)
def computer_name() -> str:
    if sys.platform == "darwin":
        name = _run("/usr/sbin/scutil", "--get", "ComputerName").strip()
        if name:
            return name
    return socket.gethostname().split(".")[0] or "Smart Bar"


@functools.lru_cache(maxsize=1)
def bonjour_hostname() -> str:
    """This Mac's .local name. It stays the same when the router hands out a new address."""
    if sys.platform == "darwin":
        name = _run("/usr/sbin/scutil", "--get", "LocalHostName").strip()
        if re.fullmatch(r"[A-Za-z0-9-]+", name):
            return name.lower() + ".local"
    return ""
