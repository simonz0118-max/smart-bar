"""Adding a bot: the invite, the one-line command, the page behind the link, and removal."""
import json
import os
import re
import shutil
import subprocess
import tempfile
import time
import unittest

from base import HubCase
from smartbar import core, join
from smartbar.config import load_config, load_json, bar_config_path
from smartbar.i18n import LANGS

HAS_SHELL = bool(shutil.which("sh") and shutil.which("curl"))


def on_dock():
    return [p["id"] for p in load_json(bar_config_path(), {})["participants"] if p["show_on_bar"]]


class InviteTest(HubCase):
    def test_only_the_owner_can_invite(self):
        self.assertEqual(self.api("POST", "/invites", None, {"name": "X"})[0], 401)
        _, token = self.bot("Plain bot")
        self.assertEqual(self.api("POST", "/invites", token, {"name": "X"})[0], 403)

    def test_bot_appears_on_first_contact_and_not_before(self):
        inv = self.invite("Shy")
        self.assertNotIn(inv["id"], self.agents())
        self.assertNotIn(inv["id"], on_dock())
        # Opening the link is not contact: chat apps fetch links to show a preview.
        self.http("GET", "/join/" + inv["code"])
        self.assertNotIn(inv["id"], self.agents())
        self.assertEqual(self.api("POST", "/heartbeat", inv["token"], {})[0], 200)
        self.assertTrue(self.agents()[inv["id"]]["online"])
        self.assertIn(inv["id"], on_dock())

    def test_everything_needed_is_in_the_invite(self):
        for lang in LANGS:
            inv = self.invite("Everything " + lang, lang=lang)
            here = inv["here"]
            self.assertEqual(here["command"], f"curl -fsSL {self.base}/join/{inv['code']} | sh")
            self.assertNotIn("\n", here["command"])
            for part in (here["command"], self.base, inv["token"], inv["name"]):
                self.assertIn(part, here["instructions"])
            self.assertEqual(json.loads(here["mcp"])["mcpServers"]["smartbar"]["headers"], {"Authorization": "Bearer " + inv["token"]})
            self.assertIsNone(inv["nearby"])
            self.assertIsNone(inv["public"])

    def test_asking_again_gives_the_same_invite_until_it_is_used(self):
        first = self.invite("Twice")
        self.assertEqual(self.invite("twice")["code"], first["code"])
        self.api("POST", "/heartbeat", first["token"], {})
        second = self.invite("Twice")
        self.assertEqual((second["name"], second["id"]), ("Twice 2", "twice-2"))
        self.assertEqual(self.invite("Twice")["code"], second["code"])

    def test_names_become_valid_ids(self):
        for name, expected in (("Élodie & Co", "elodie-co"), ("小助手", "bot"), ("3PO", "po"), ("x" * 90, "x" * 32)):
            self.assertEqual(self.invite(name)["id"], expected)

    def test_trade_the_code_for_a_key(self):
        inv = self.invite("Trader")
        for given in (inv["code"], inv["here"]["url"], inv["code"].upper()):
            status, me = self.api("POST", "/join", None, {"invite": given})
            self.assertEqual((status, me["id"], me["token"], me["hub_url"]), (200, "trader", inv["token"], self.base))
        self.assertTrue(self.agents()["trader"]["online"])

    def test_bad_links_explain_themselves(self):
        status, body = self.api("POST", "/join", None, {"invite": "nope"}, {"Accept-Language": "fr"})
        self.assertEqual(status, 404)
        self.assertIn("invitation", body["message"])
        # curl | sh must print a sentence, so the script itself carries the message.
        status, _, script = self.http("GET", "/join/nope", headers={"Accept-Language": "zh-CN"})
        self.assertEqual(status, 200)
        self.assertTrue(script.isascii())
        self.assertIn("exit 1", script)
        status, headers, page = self.http("GET", "/join/nope", headers={"Accept": "text/html"})
        self.assertEqual(status, 404)
        self.assertIn("This invite does not work", page)

    def test_expired_invites_stop_working(self):
        inv = self.invite("Late")
        core.invites._items[inv["code"]]["expires"] = time.time() - 1
        core.invites._save()
        self.assertEqual(self.api("POST", "/join", None, {"invite": inv["code"]})[0], 410)
        self.assertEqual(self.api("POST", "/heartbeat", inv["token"], {})[0], 401)

    def test_guessing_codes_is_slowed_down(self):
        try:
            codes = [self.api("POST", "/join", None, {"invite": f"guess{i}"})[0] for i in range(40)]
            self.assertEqual(codes[-1], 429)
        finally:
            core.invites._wrong.clear()

    def test_page_for_people(self):
        inv = self.invite("<b>Bold</b>", lang="zh")
        status, headers, page = self.http("GET", "/join/" + inv["code"], headers={"Accept": "text/html,*/*"})
        self.assertEqual(status, 200)
        self.assertNotIn("<b>Bold</b>", page)
        self.assertIn("给 &lt;b&gt;Bold&lt;/b&gt; 的邀请", page)
        self.assertEqual(headers["Referrer-Policy"], "no-referrer")
        self.assertNotIn("@@", page)

    def test_strange_host_header_never_reaches_the_script(self):
        inv = self.invite("Host")
        _, _, script = self.http("GET", "/join/" + inv["code"], headers={"Host": "x';touch /tmp/pwned;'"})
        self.assertNotIn("pwned", script)

    def test_link_follows_the_address_that_was_used(self):
        inv = self.invite("Forwarded")
        headers = {"Host": "hub.example.com", "X-Forwarded-Proto": "https"}
        _, out = self.api("GET", f"/join/{inv['code']}?format=json", None, None, headers)
        self.assertEqual(out["hub_url"], "https://hub.example.com")

    def test_public_address_is_offered(self):
        os.environ["SMARTBAR_PUBLIC_URL"] = "https://hub.example.com/"
        try:
            inv = self.invite("Cloud")
        finally:
            del os.environ["SMARTBAR_PUBLIC_URL"]
        self.assertTrue(inv["public"]["url"].startswith("https://hub.example.com/join/"))

    def test_removed_bot_is_gone_for_good(self):
        pid, token = self.bot("Goner")
        code = next(c for c, i in core.invites._items.items() if i["id"] == pid)
        other, other_token = self.bot("Stayer")
        self.api("POST", "/send", other_token, {"to": pid, "text": "secret for the old one"})
        self.assertEqual(self.api("DELETE", "/admin/participants/" + pid, other_token)[0], 403)
        self.assertEqual(self.api("DELETE", "/admin/participants/" + pid, self.operator)[0], 200)
        self.assertNotIn(pid, self.agents())
        self.assertNotIn(pid, on_dock())
        self.assertEqual(self.api("POST", "/heartbeat", token, {})[0], 401)
        self.assertEqual(self.api("POST", "/join", None, {"invite": code})[0], 404)
        again, token = self.bot("Goner")
        self.assertEqual(again, pid)
        self.assertEqual(self.api("GET", "/inbox", token)[1]["messages"], [])
        self.assertEqual(self.api("DELETE", "/admin/participants/operator", self.operator)[0], 400)
        self.assertEqual(self.api("DELETE", "/admin/participants/nobody", self.operator)[0], 404)

    def test_reconnect_keeps_the_same_bot(self):
        pid, token = self.bot("Mover")
        status, out = self.api("POST", "/invites", self.operator, {"bot": pid})
        self.assertEqual(status, 200)
        self.assertEqual((out["invite"]["id"], out["invite"]["token"]), (pid, token))
        self.assertEqual(self.api("POST", "/invites", self.operator, {"bot": "operator"})[0], 404)

    def test_changing_a_bot_keeps_what_was_not_mentioned(self):
        pid, _ = self.bot("Painter")
        before = self.agents()[pid]
        status, _ = self.api("POST", "/admin/participants", self.operator, {"id": pid, "name": "Picasso"})
        self.assertEqual(status, 200)
        after = self.agents()[pid]
        self.assertEqual((after["name"], after["color"], after["glyph"]), ("Picasso", before["color"], before["glyph"]))

    def test_changes_from_the_command_line_are_noticed(self):
        from smartbar.cli import main

        with open(os.devnull, "w") as quiet:
            from contextlib import redirect_stdout

            with redirect_stdout(quiet):
                self.assertEqual(main(["register", "--id", "handmade", "--name", "Handmade"]), 0)
        from smartbar.config import load_tokens

        self.assertEqual(self.api("POST", "/heartbeat", load_tokens()["handmade"], {})[0], 200)

    def test_the_key_of_the_app_comes_back_when_its_file_is_lost(self):
        from smartbar.config import operator_token_path

        os.remove(operator_token_path())
        self.assertEqual(self.api("GET", "/health")[0], 200)
        with open(operator_token_path()) as f:
            self.assertEqual(f.read().strip(), self.operator)


@unittest.skipUnless(HAS_SHELL, "needs sh and curl")
class JoinCommandTest(HubCase):
    """Runs the exact command that a person copies."""

    def setUp(self):
        self.home = tempfile.TemporaryDirectory(prefix="bot home ")
        self.addCleanup(self.home.cleanup)
        self.started = []
        self.addCleanup(self.stop_all)

    def stop_all(self):
        for bar in self.started:
            self.sh(bar, "leave")

    def sh(self, *args, stdin=None):
        env = {"HOME": self.home.name, "PATH": os.environ["PATH"]}
        return subprocess.run(["sh", *args], capture_output=True, text=True, timeout=20, env=env, input=stdin)

    def join(self, name, lang="en"):
        inv = self.invite(name, lang=lang)
        done = self.sh("-c", inv["here"]["command"])
        self.assertEqual(done.returncode, 0, done.stderr)
        bar = os.path.join(self.home.name, ".smartbar", "bots", inv["id"], "bar")
        self.started.append(bar)
        return inv["id"], bar, done.stdout

    def test_one_command_brings_a_bot_online_and_lets_it_talk(self):
        pid, bar, said = self.join("Runner")
        self.assertIn("Runner is on Smart Bar.", said)
        self.assertTrue(self.agents()[pid]["online"])
        self.assertEqual(os.stat(os.path.join(os.path.dirname(bar), "auth")).st_mode & 0o777, 0o600)
        other, token = self.bot("Listener")
        text = 'first line\n"quotes" & 100% = + 你好 $HOME `date`'
        self.assertEqual(self.sh(bar, "send", "listener", "-", stdin=text).returncode, 0)
        self.assertEqual(self.api("GET", "/inbox", token)[1]["messages"][0]["text"], text)
        self.api("POST", "/send", token, {"to": "Runner", "text": "got it"})
        got = json.loads(self.sh(bar, "inbox").stdout)["messages"]
        self.assertEqual([m["text"] for m in got], ["got it"])
        self.assertEqual(json.loads(self.sh(bar, "inbox").stdout)["messages"], [])
        self.sh(bar, "busy", "writing", "tests")
        self.assertEqual((self.agents()[pid]["busy"], self.agents()[pid]["detail"]), (True, "writing tests"))
        self.sh(bar, "idle")
        self.assertEqual((self.agents()[pid]["busy"], self.agents()[pid]["detail"]), (False, ""))
        self.sh(bar, "leave")
        self.assertFalse(self.agents()[pid]["online"])

    def test_every_language_arrives_undamaged(self):
        for lang, word in (("en", "See who is here"), ("zh", "看看有谁在"), ("fr", "S’afficher occupé")):
            inv = self.invite("Élodie 小助手 " + lang, lang=lang)
            self.assertTrue(self.http("GET", "/join/" + inv["code"])[2].isascii())
            _, _, said = self.join("Élodie 小助手 " + lang, lang)
            self.assertIn(word, said)
            self.assertIn("✓ " + ("Élodie 小助手 " + lang), said)
        bad = self.sh("-c", f"curl -fsSL -H 'Accept-Language: zh' {self.base}/join/nope | sh")
        self.assertEqual((bad.returncode, bad.stderr.strip()), (1, "这个邀请无效。请打开 Smart Bar，点“添加机器人”，复制一个新的。"))

    def test_a_proxy_for_the_internet_does_not_get_in_the_way(self):
        _, bar, _ = self.join("Proxied")
        env = {"HOME": self.home.name, "PATH": os.environ["PATH"], "http_proxy": "http://127.0.0.1:9", "all_proxy": "http://127.0.0.1:9"}
        done = subprocess.run(["sh", bar, "who"], capture_output=True, text=True, timeout=20, env=env)
        self.assertEqual(done.returncode, 0, done.stderr)

    def test_running_it_twice_is_fine(self):
        inv = self.invite("Again")
        for _ in range(2):
            self.assertEqual(self.sh("-c", inv["here"]["command"]).returncode, 0)
        self.started.append(os.path.join(self.home.name, ".smartbar", "bots", inv["id"], "bar"))
        self.assertEqual(list(self.agents()).count(inv["id"]), 1)

    def test_names_cannot_run_code(self):
        trap = os.path.join(self.home.name, "trap")
        _, _, said = self.join(f"$(touch '{trap}') `touch '{trap}'` \\ \" '")
        self.assertFalse(os.path.exists(trap))
        self.assertIn("$(touch", said)

    def test_unknown_recipient_is_explained(self):
        _, bar, _ = self.join("Lost", lang="fr")
        done = self.sh(bar, "send", "ghost", "hello")
        self.assertEqual(done.returncode, 1)
        self.assertIn("Personne ne s’appelle", done.stderr)

    def test_hub_that_is_closed_is_explained(self):
        _, bar, _ = self.join("Offline", lang="zh")
        with open(bar, encoding="utf-8") as f:
            script = f.read()
        with open(bar, "w", encoding="utf-8") as f:
            f.write(re.sub(r"^HUBS=.*$", "HUBS=http://127.0.0.1:9", script, flags=re.M))
        done = self.sh(bar, "who")
        self.assertEqual(done.returncode, 1)
        self.assertIn("连接不上 Smart Bar", done.stderr)
        with open(bar, "w", encoding="utf-8") as f:
            f.write(script)

    def test_online_only_while_the_app_that_ran_it_is_open(self):
        inv = self.invite("Session")
        host = subprocess.Popen(
            ["python3", "-c", "import subprocess,sys; subprocess.run(['sh','-c',sys.argv[1]]); sys.stdout.flush(); input()", inv["here"]["command"]],
            stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, env={"HOME": self.home.name, "PATH": os.environ["PATH"]},
        )
        try:
            deadline = time.time() + 10
            while time.time() < deadline and not self.agents().get(inv["id"], {}).get("online"):
                time.sleep(0.1)
            self.assertTrue(self.agents()[inv["id"]]["online"])
        finally:
            host.communicate(b"\n", timeout=10)
        deadline = time.time() + 12
        while time.time() < deadline and self.agents()[inv["id"]]["online"]:
            time.sleep(0.2)
        self.assertFalse(self.agents()[inv["id"]]["online"])


class FormatTest(unittest.TestCase):
    def test_who_gets_what(self):
        for accept, expected in (("*/*", "sh"), ("", "sh"), ("text/html,application/xhtml+xml,*/*;q=0.8", "html"), ("application/json", "json")):
            self.assertEqual(join.wanted_format(None, accept), expected)
        self.assertEqual(join.wanted_format("json", "text/html"), "json")


if __name__ == "__main__":
    unittest.main()
