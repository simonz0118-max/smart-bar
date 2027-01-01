"""Outbound HTTP helpers and SSRF guards."""
from __future__ import annotations

import ipaddress
import json
import socket
import urllib.error
import urllib.parse
import urllib.request


def http_post_json(url: str, payload: dict, headers: dict | None = None, timeout: int = 15) -> int:
    data = json.dumps(payload, ensure_ascii=False).encode()
    h = {"Content-Type": "application/json", "User-Agent": "smartbar-hub/1.0"}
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
    req = urllib.request.Request(url, headers={"User-Agent": "smartbar-hub/1.0"})
    with urllib.request.urlopen(req, timeout=15) as r:
        final = r.geturl()
        if urllib.parse.urlparse(final).scheme != "https":
            raise ValueError("redirect to non-https")
        data = r.read(max_bytes + 1)
    if len(data) > max_bytes:
        raise ValueError("image too large (>2MB)")
    return data
