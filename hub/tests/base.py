"""A real hub on a free port with its own temporary home, shared by the test files."""
from __future__ import annotations

import json
import os
import socket
import tempfile
import unittest
import urllib.error
import urllib.request

from smartbar import core, server
from smartbar.config import init_home, load_tokens


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class HubCase(unittest.TestCase):
    demo = False

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.env = {k: os.environ.pop(k) for k in list(os.environ) if k.startswith("SMARTBAR_")}
        os.environ["SMARTBAR_HOME"] = cls.tmp.name
        os.environ["SMARTBAR_BONJOUR"] = "0"
        init_home(demo=cls.demo, force=True)
        server.reload_runtime()
        server.open_db()
        cls.network = server.network
        cls.network.open("127.0.0.1", free_port())
        server.reload_runtime()
        cls.base = f"http://127.0.0.1:{cls.network.port}"
        cls.operator = load_tokens()["operator"]

    @classmethod
    def tearDownClass(cls):
        cls.network.close()
        core.close_db()
        core.set_port(None)
        for k in [k for k in os.environ if k.startswith("SMARTBAR_")]:
            del os.environ[k]
        os.environ.update(cls.env)
        cls.tmp.cleanup()

    def http(self, method, path, token=None, body=None, headers=None, timeout=10):
        """Returns (status, headers, text)."""
        h = dict(headers or {})
        data = None
        if body is not None:
            data = json.dumps(body).encode()
            h.setdefault("Content-Type", "application/json")
        if token:
            h["Authorization"] = "Bearer " + token
        req = urllib.request.Request(self.base + path, data=data, headers=h, method=method)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return r.status, r.headers, r.read().decode()
        except urllib.error.HTTPError as e:
            with e:
                return e.code, e.headers, e.read().decode()

    def api(self, method, path, token=None, body=None, headers=None):
        """Returns (status, decoded JSON)."""
        status, _, text = self.http(method, path, token, body, headers)
        return status, json.loads(text)

    def invite(self, name="Claude", **more):
        status, out = self.api("POST", "/invites", self.operator, {"name": name, **more})
        self.assertEqual(status, 200, out)
        return out["invite"]

    def bot(self, name):
        """Invite a bot and let it make first contact. Returns (id, token)."""
        inv = self.invite(name)
        status, _ = self.api("POST", "/heartbeat", inv["token"], {"busy": False})
        self.assertEqual(status, 200)
        return inv["id"], inv["token"]

    def agents(self):
        return self.api("GET", "/status", self.operator)[1]["agents"]
