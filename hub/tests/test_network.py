"""Nearby devices: where the hub listens, how it is announced, and how another Mac is let in."""
import ctypes
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.request
from unittest import mock

from base import HubCase, free_port
from smartbar import bonjour, netutil, server
from smartbar.config import load_config, load_json

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

IFCONFIG = """lo0: flags=8049<UP,LOOPBACK,RUNNING,MULTICAST> mtu 16384
\tinet 127.0.0.1 netmask 0xff000000
en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
\tether 2a:b8:b5:26:61:98
\tinet6 fe80::4a5:ca40:c762:5dd2%en0 prefixlen 64 secured scopeid 0x5
\tinet 10.112.0.2 netmask 0xfffffff8 broadcast 10.112.0.7
\tstatus: active
en4: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
\tinet 192.168.7.7 netmask 0xffffff00 broadcast 192.168.7.255
\tstatus: inactive
utun3: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1000
\tinet 100.101.102.103 --> 100.101.102.103 netmask 0xffffffff
"""


class AddressTest(unittest.TestCase):
    def test_picks_the_wifi_or_ethernet_address(self):
        self.assertEqual(netutil.parse_ifconfig(IFCONFIG), ["10.112.0.2"])

    def test_txt_record_and_name_limits(self):
        self.assertEqual(bonjour.txt_record({"v": "1", "ver": "2.0"}), b"\x03v=1\x07ver=2.0")
        self.assertEqual(bonjour.service_name("工作室" * 20), "工作室" * 7)
        self.assertEqual(bonjour.service_name("  "), "Smart Bar")


class FakeDnsSd:
    """Stands in for the system library and answers like it does."""

    def __init__(self, error=0):
        self.error = error
        self.read_end, self.write_end = os.pipe()
        self.registered = None
        self.released = False

    def DNSServiceRegister(self, ref, flags, interface, name, kind, domain, host, port, txt_len, txt, callback, context):
        self.registered = (name.decode(), kind.decode(), port, txt)
        self.callback = callback
        os.write(self.write_end, b"x")
        return 0

    def DNSServiceRefSockFD(self, ref):
        return self.read_end

    def DNSServiceProcessResult(self, ref):
        os.read(self.read_end, 1)
        self.callback(None, 0, self.error, b"", b"", b"", None)
        return 0

    def DNSServiceRefDeallocate(self, ref):
        self.released = True
        os.close(self.read_end)
        os.close(self.write_end)


class AnnounceTest(unittest.TestCase):
    def wait(self, test):
        deadline = time.time() + 5
        while time.time() < deadline and not test():
            time.sleep(0.02)
        self.assertTrue(test())

    def test_announces_and_withdraws(self):
        lib = FakeDnsSd()
        a = bonjour.Announcer(lambda: lib)
        a.start("Studio", 8799, {"v": "1"})
        self.wait(lambda: a.state == "on")
        import socket

        self.assertEqual(lib.registered, ("Studio", "_smartbar._tcp", socket.htons(8799), b"\x03v=1"))
        a.stop()
        self.assertEqual(a.state, "off")
        self.wait(lambda: lib.released)

    def test_tells_when_permission_is_missing(self):
        a = bonjour.Announcer(lambda: FakeDnsSd(bonjour.POLICY_DENIED))
        a.start("Studio", 8799, {})
        self.wait(lambda: a.state == "denied")
        a.stop()

    def test_works_without_the_library(self):
        a = bonjour.Announcer(lambda: None)
        a.start("Studio", 8799, {})
        self.assertEqual(a.state, "unavailable")

    @unittest.skipUnless(sys.platform == "darwin", "macOS only")
    def test_system_library_loads(self):
        self.assertIsInstance(bonjour._library(), ctypes.CDLL)


class NearbyTest(HubCase):
    def test_switch_while_running(self):
        pid, token = self.bot("Steady")
        self.assertFalse(self.api("GET", "/status", self.operator)[1]["hub"]["nearby"])
        self.assertEqual(self.api("POST", "/admin/settings", token, {"nearby": True})[0], 403)
        with mock.patch.object(server, "lan_address", return_value="10.0.0.5"):
            self.network._address = ("", 0.0)
            status, out = self.api("POST", "/admin/settings", self.operator, {"nearby": True})
            self.assertEqual((status, out["hub"]["nearby"]), (200, True))
            self.assertEqual(self.network.bind, "0.0.0.0")
            self.assertEqual(load_config()["bind"], "0.0.0.0")
            self.assertEqual(self.api("POST", "/heartbeat", token, {})[0], 200)
            inv = self.invite("Phone")
            self.assertEqual(inv["nearby"]["url"], f"http://10.0.0.5:{self.network.port}/join/{inv['code']}")
            self.assertTrue(inv["here"]["url"].startswith("http://127.0.0.1:"))
        self.assertEqual(self.api("POST", "/admin/settings", self.operator, {"nearby": False})[0], 200)
        self.assertEqual(self.network.bind, "127.0.0.1")
        self.assertEqual(self.api("POST", "/heartbeat", token, {})[0], 200)

    def test_choice_made_at_launch_is_respected(self):
        self.network.locked = True
        try:
            status, out = self.api("POST", "/admin/settings", self.operator, {"nearby": True})
            self.assertEqual(status, 409)
            self.assertIn("message", out)
        finally:
            self.network.locked = False


class PairingTest(HubCase):
    def ask(self, name="MacBook Air"):
        status, out = self.api("POST", "/pair", None, {"name": name})
        self.assertEqual(status, 200)
        return out

    def test_allow(self):
        ask = self.ask()
        path = f"/pair/{ask['id']}?secret={ask['secret']}"
        self.assertEqual(self.api("GET", path)[1], {"state": "waiting", "token": None})
        waiting = self.api("GET", "/status", self.operator)[1]["pairing"]
        self.assertEqual([(w["name"], w["digits"]) for w in waiting], [("MacBook Air", ask["digits"])])
        self.assertNotIn(ask["secret"], str(waiting))
        _, bot = self.bot("Nosy")
        self.assertEqual(self.api("POST", "/admin/pairing", bot, {"id": ask["id"], "allow": True})[0], 403)
        self.assertEqual(self.api("POST", "/admin/pairing", self.operator, {"id": ask["id"], "allow": True})[0], 200)
        token = self.api("GET", path)[1]["token"]
        status, seen = self.api("GET", "/status", token)
        self.assertEqual(status, 200)
        # A Mac that watches the hub is not one of the bots, and bots cannot see or write to it.
        viewer = seen["viewers"][0]["id"]
        self.assertNotIn(viewer, seen["agents"])
        self.assertNotIn(viewer, str(self.api("GET", "/participants", bot)[1]))
        self.assertEqual(self.api("POST", "/send", bot, {"to": viewer, "text": "psst"})[0], 400)
        self.assertEqual(self.api("DELETE", "/admin/participants/" + viewer, self.operator)[0], 200)
        self.assertEqual(self.api("GET", "/status", token)[0], 401)

    def test_decline(self):
        ask = self.ask()
        self.api("POST", "/admin/pairing", self.operator, {"id": ask["id"], "allow": False})
        self.assertEqual(self.api("GET", f"/pair/{ask['id']}?secret={ask['secret']}")[1], {"state": "declined", "token": None})
        self.assertEqual(self.api("POST", "/admin/pairing", self.operator, {"id": ask["id"], "allow": True})[0], 404)

    def test_the_answer_needs_the_secret(self):
        ask = self.ask()
        self.assertEqual(self.api("GET", f"/pair/{ask['id']}?secret=guess")[0], 404)
        self.api("POST", "/admin/pairing", self.operator, {"id": ask["id"], "allow": False})

    def test_web_pages_cannot_make_the_prompt_appear(self):
        for headers in ({"Origin": "https://evil.example"}, {"Origin": "null"}, {"Sec-Fetch-Mode": "no-cors"}, {"Host": "evil.example:8799"}, {"X-Forwarded-For": "1.2.3.4"}):
            self.assertEqual(self.http("POST", "/pair", None, {"name": "Apple"}, headers)[0], 403, headers)
        self.assertEqual(self.api("GET", "/status", self.operator)[1]["pairing"], [])

    def test_no_flood_of_prompts(self):
        asks = [self.ask(f"Mac {i}") for i in range(5)]
        self.assertEqual(self.api("POST", "/pair", None, {"name": "One more"})[0], 429)
        for ask in asks:
            self.api("POST", "/admin/pairing", self.operator, {"id": ask["id"], "allow": False})


class ManagedTest(unittest.TestCase):
    """How the Mac app runs the hub."""

    def start(self, home, **env):
        full = {k: v for k, v in os.environ.items() if not k.startswith("SMARTBAR_")}
        full.update(PYTHONPATH=ROOT, SMARTBAR_HOME=home, PYTHONUNBUFFERED="1", **env)
        return subprocess.Popen([sys.executable, "-m", "smartbar", "serve", "--managed"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=full)

    def url(self, home):
        deadline = time.time() + 10
        while time.time() < deadline:
            url = load_json(os.path.join(home, "bar.json"), {}).get("hub_url")
            try:
                with urllib.request.urlopen(url + "/health", timeout=1) as r:
                    if r.status == 200:
                        return url
            except Exception:
                time.sleep(0.05)
        self.fail("hub did not start")

    def set_port(self, home, port):
        import json

        with open(os.path.join(home, "config.json"), "w", encoding="utf-8") as f:
            json.dump({"port": port, "participants": []}, f)

    def test_starts_empty_and_stops_with_the_app(self):
        with tempfile.TemporaryDirectory() as home:
            self.set_port(home, free_port())
            hub = self.start(home)
            try:
                self.url(home)
                self.assertEqual([p["id"] for p in load_json(os.path.join(home, "bar.json"), {})["participants"]], ["operator"])
                self.assertEqual(os.stat(os.path.join(home, "operator.token")).st_mode & 0o777, 0o600)
                done = subprocess.run([os.path.join(home, "bin", "smartbar"), "list"], capture_output=True, text=True, timeout=10, env={"PATH": "/usr/bin:/bin"})
                self.assertIn("operator", done.stdout)
                # The app quitting, or crashing, closes this pipe.
                hub.stdin.close()
                self.assertEqual(hub.wait(5), 0)
            finally:
                hub.kill()
                hub.stdout.close()

    def test_moves_aside_when_the_port_is_taken(self):
        import socket

        with tempfile.TemporaryDirectory() as home, socket.socket() as other:
            other.bind(("127.0.0.1", 0))
            other.listen()
            taken = other.getsockname()[1]
            self.set_port(home, taken)
            hub = self.start(home)
            try:
                self.assertNotEqual(self.url(home), f"http://127.0.0.1:{taken}")
                hub.send_signal(signal.SIGTERM)
                self.assertEqual(hub.wait(5), 0)
            finally:
                hub.kill()
                hub.stdin.close()
                hub.stdout.close()

    def test_a_second_hub_steps_back(self):
        with tempfile.TemporaryDirectory() as home:
            self.set_port(home, free_port())
            first = self.start(home)
            try:
                self.url(home)
                second = self.start(home)
                out, _ = second.communicate(timeout=10)
                self.assertEqual(second.returncode, 0)
                self.assertIn("already running", out)
            finally:
                first.stdin.close()
                first.wait(5)
                first.stdout.close()


if __name__ == "__main__":
    unittest.main()
