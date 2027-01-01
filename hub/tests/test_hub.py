#!/usr/bin/env python3
"""Hub integration tests. Uses a temp SMARTBAR_HOME and a free localhost port."""
from __future__ import annotations

import base64
import json
import os
import socket
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

# Minimal 1x1 PNG
PNG_1X1 = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
)


def free_port() -> int:
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


class HubTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        os.environ["SMARTBAR_HOME"] = cls.tmp.name
        os.environ["SMARTBAR_BIND"] = "127.0.0.1"
        from smartbar.config import init_home, load_tokens
        from smartbar import server

        init_home(demo=True, force=True)
        cls.tokens = load_tokens()
        cls.port = free_port()
        os.environ["SMARTBAR_PORT"] = str(cls.port)
        server.reload_runtime()
        server.open_db()
        cls.httpd = ThreadingHTTPServer(("127.0.0.1", cls.port), server.HubHandler)
        cls.thread = threading.Thread(target=cls.httpd.serve_forever, daemon=True)
        cls.thread.start()
        cls.base = f"http://127.0.0.1:{cls.port}"
        # wait until healthy
        for _ in range(50):
            try:
                urllib.request.urlopen(cls.base + "/health", timeout=0.2)
                break
            except Exception:
                time.sleep(0.05)

    @classmethod
    def tearDownClass(cls):
        from smartbar import server

        cls.httpd.shutdown()
        cls.httpd.server_close()
        server.core.close_db()
        cls.tmp.cleanup()

    def req(self, method, path, token=None, body=None, raw=False):
        data = None
        headers = {}
        if body is not None:
            data = json.dumps(body).encode()
            headers["Content-Type"] = "application/json"
        if token:
            headers["Authorization"] = "Bearer " + token
        r = urllib.request.Request(self.base + path, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(r, timeout=5) as resp:
                payload = resp.read()
                if raw:
                    return resp.status, payload, dict(resp.headers)
                ctype = resp.headers.get("Content-Type", "")
                if "json" in ctype:
                    return resp.status, json.loads(payload.decode())
                return resp.status, payload.decode()
        except urllib.error.HTTPError as e:
            payload = e.read()
            try:
                parsed = json.loads(payload.decode())
            except Exception:
                parsed = payload.decode()
            if raw:
                return e.code, payload, dict(e.headers)
            return e.code, parsed

    def test_health_unauthenticated(self):
        code, body = self.req("GET", "/health")
        self.assertEqual(code, 200)
        self.assertTrue(body["ok"])

    def test_status_requires_operator(self):
        code, _ = self.req("GET", "/status")
        self.assertEqual(code, 401)
        code, _ = self.req("GET", "/status", token=self.tokens["nova"])
        self.assertEqual(code, 403)
        code, body = self.req("GET", "/status", token=self.tokens["operator"])
        self.assertEqual(code, 200)
        self.assertIn("atlas", body["agents"])
        self.assertTrue(body["agents"]["operator"]["online"])

    def test_send_inbox_ack(self):
        code, body = self.req("POST", "/send", token=self.tokens["nova"], body={"to": "quill", "text": "hello quill", "thread": "t1"})
        self.assertEqual(code, 200)
        self.assertTrue(body["ok"])
        mid = body["id"]
        code, inbox = self.req("GET", "/inbox", token=self.tokens["quill"])
        self.assertEqual(code, 200)
        self.assertEqual(len(inbox["messages"]), 1)
        self.assertEqual(inbox["messages"][0]["text"], "hello quill")
        code, ack = self.req("POST", "/ack", token=self.tokens["quill"], body={"ids": [mid]})
        self.assertEqual(code, 200)
        code, inbox = self.req("GET", "/inbox", token=self.tokens["quill"])
        self.assertEqual(inbox["messages"], [])

    def test_feed_and_paging(self):
        self.req("POST", "/send", token=self.tokens["atlas"], body={"to": "nova", "text": "one"})
        self.req("POST", "/send", token=self.tokens["nova"], body={"to": "atlas", "text": "two"})
        code, body = self.req("GET", "/api/feed?a=atlas&b=nova&limit=10", token=self.tokens["operator"])
        self.assertEqual(code, 200)
        self.assertGreaterEqual(len(body["feed"]), 2)
        newest = body["feed"][0]["id"]
        code, older = self.req("GET", f"/api/feed?a=atlas&limit=10&before={newest}", token=self.tokens["operator"])
        self.assertEqual(code, 200)
        self.assertTrue(all(m["id"] < newest for m in older["feed"]))

    def test_heartbeat_busy(self):
        code, body = self.req("POST", "/heartbeat", token=self.tokens["nova"], body={"busy": True, "detail": "compiling"})
        self.assertEqual(code, 200)
        self.assertTrue(body["busy"])
        code, st = self.req("GET", "/status", token=self.tokens["operator"])
        self.assertTrue(st["agents"]["nova"]["online"])
        self.assertTrue(st["agents"]["nova"]["busy"])
        self.assertEqual(st["agents"]["nova"]["detail"], "compiling")
        self.req("POST", "/heartbeat", token=self.tokens["nova"], body={"busy": False})

    def test_avatar_roundtrip(self):
        b64 = base64.b64encode(PNG_1X1).decode()
        # 1x1 is below the 8px minimum when Pillow is installed
        code, body = self.req("POST", "/avatar", token=self.tokens["quill"], body={"image_base64": b64})
        if code == 400:
            # generate a larger PNG with stdlib if Pillow rejects tiny images
            png = _solid_png(32, 32)
            code, body = self.req(
                "POST", "/avatar", token=self.tokens["quill"], body={"image_base64": base64.b64encode(png).decode()}
            )
        self.assertEqual(code, 200, body)
        code, data, headers = self.req("GET", "/avatar/quill", token=self.tokens["operator"], raw=True)
        self.assertEqual(code, 200)
        self.assertTrue(data.startswith(b"\x89PNG"))

    def test_register_via_admin(self):
        code, body = self.req(
            "POST",
            "/admin/participants",
            token=self.tokens["operator"],
            body={"id": "pixel", "name": "Pixel", "color": "#A78BFA", "glyph": "P", "reveal_token": True},
        )
        self.assertEqual(code, 200, body)
        self.assertTrue(body["ok"])
        self.assertIn("token", body)
        code, sent = self.req("POST", "/send", token=body["token"], body={"to": "atlas", "text": "hi from pixel"})
        self.assertEqual(code, 200, sent)

    def test_webhook_rejects_private_url(self):
        code, body = self.req("POST", "/webhook", token=self.tokens["nova"], body={"url": "https://127.0.0.1/hook"})
        self.assertEqual(code, 400)

    def test_dashboard_i18n_markup(self):
        code, html = self.req("GET", "/", token=self.tokens["operator"])
        self.assertEqual(code, 200)
        self.assertIn("zh", html)
        self.assertIn("fr", html)
        self.assertIn("Smart Bar", html)

    def test_tokens_file_mode(self):
        path = os.path.join(os.environ["SMARTBAR_HOME"], "tokens.json")
        mode = os.stat(path).st_mode & 0o777
        self.assertEqual(mode, 0o600)

    def test_no_personal_hardcoding_in_package(self):
        root = os.path.join(os.path.dirname(__file__), "..", "smartbar")
        banned = ["192.168." + "1.139", "da" + "zongguan", "na" + "nako", "pang" + "da", "ting" + "ting", "tail" + "scale", "/Users" + "/"]
        for dirpath, _, files in os.walk(root):
            for name in files:
                if name.endswith((".py", ".html")):
                    with open(os.path.join(dirpath, name), encoding="utf-8") as f:
                        text = f.read()
                    for b in banned:
                        self.assertNotIn(b, text, f"{name} contains {b}")


def _solid_png(w: int, h: int) -> bytes:
    import struct
    import zlib

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    raw = b"".join(b"\x00" + b"\xff\x80\x40" * w for _ in range(h))
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


if __name__ == "__main__":
    unittest.main()
