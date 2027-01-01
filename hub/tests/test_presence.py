"""Who is online, how quickly messages arrive, and how little work the hub does meanwhile."""
import http.client
import json
import threading
import time
import unittest

from base import HubCase
from smartbar import core
from smartbar.i18n import LANGS, STRINGS, pick_lang, t


class PresenceTest(HubCase):
    def test_goodbye_is_immediate(self):
        pid, token = self.bot("Leaver")
        self.assertTrue(self.agents()[pid]["online"])
        self.api("POST", "/heartbeat", token, {"online": False})
        gone = self.agents()[pid]
        self.assertFalse(gone["online"])
        self.assertIsNotNone(gone["last_seen"])
        self.api("GET", "/inbox", token)
        self.assertTrue(self.agents()[pid]["online"])

    def test_polling_does_not_write_to_disk_every_time(self):
        pid, token = self.bot("Poller")
        writes = []
        original = core._save_seen
        core._save_seen = lambda name, ts: (writes.append(name), original(name, ts))
        try:
            for _ in range(20):
                self.api("GET", "/participants", token)
        finally:
            core._save_seen = original
        self.assertEqual(writes, [])

    def test_detail_disappears_when_the_work_is_done(self):
        pid, token = self.bot("Worker")
        self.api("POST", "/heartbeat", token, {"busy": True, "detail": "building"})
        self.api("POST", "/heartbeat", token, {})
        self.assertEqual(self.agents()[pid]["detail"], "building")
        self.api("POST", "/heartbeat", token, {"busy": False})
        self.assertEqual(self.agents()[pid]["detail"], "")

    def test_waiting_for_a_message_ends_as_soon_as_it_arrives(self):
        reader, reader_token = self.bot("Reader")
        _, writer_token = self.bot("Writer")
        got = {}

        def read():
            got["messages"] = self.api("GET", "/inbox?wait=8&ack=1", reader_token)[1]["messages"]
            got["at"] = time.time()

        waiting = threading.Thread(target=read)
        waiting.start()
        time.sleep(0.5)
        sent = time.time()
        self.api("POST", "/send", writer_token, {"to": reader, "text": "now"})
        waiting.join(8)
        self.assertEqual([m["text"] for m in got["messages"]], ["now"])
        self.assertLess(got["at"] - sent, 0.35)
        self.assertEqual(self.api("GET", "/inbox", reader_token)[1]["messages"], [])

    def test_a_reader_that_hung_up_loses_nothing(self):
        reader, reader_token = self.bot("Hung up")
        _, writer_token = self.bot("Patient writer")
        conn = http.client.HTTPConnection("127.0.0.1", self.network.port)
        conn.request("GET", "/inbox?wait=8&ack=1", headers={"Authorization": "Bearer " + reader_token})
        time.sleep(0.3)
        conn.close()
        self.api("POST", "/send", writer_token, {"to": reader, "text": "still here"})
        time.sleep(0.5)
        self.assertEqual([m["text"] for m in self.api("GET", "/inbox", reader_token)[1]["messages"]], ["still here"])

    def test_live_stream_reports_new_bots_at_once(self):
        conn = http.client.HTTPConnection("127.0.0.1", self.network.port, timeout=5)
        conn.request("GET", "/events", headers={"Authorization": "Bearer " + self.operator})
        stream = conn.getresponse()

        def event():
            while True:
                line = stream.readline().decode()
                if line.startswith("data: "):
                    return json.loads(line[6:])["status"]["agents"]

        self.assertNotIn("newcomer", event())
        began = time.time()
        self.bot("Newcomer")
        while "newcomer" not in event():
            self.assertLess(time.time() - began, 3)
        stream.close()
        conn.close()

    def test_oversized_and_broken_requests(self):
        _, token = self.bot("Clumsy")
        status, body = self.api("POST", "/send", token, {"to": "x", "text": "y" * 300_000})
        self.assertEqual(status, 400)
        status, _, text = self.http("POST", "/send", token, None, {"Content-Type": "application/json"})
        self.assertEqual((status, json.loads(text)["error"]), (400, "unknown recipient"))
        self.assertEqual(self.http("GET", "/health")[0], 200)

    def test_status_still_has_everything_older_apps_read(self):
        pid, _ = self.bot("Classic")
        status = self.api("GET", "/status", self.operator)[1]
        for key in ("now", "public_url", "hub_url", "operator_id", "participants", "agents", "active", "recent"):
            self.assertIn(key, status)
        for key in ("id", "name", "role", "color", "glyph", "show_on_bar", "busy_style", "online", "last_seen", "unread", "queued",
                    "sent_today", "recv_today", "last_msg", "last_msg_ts", "avatar", "avatar_v", "busy", "detail"):
            self.assertIn(key, status["agents"][pid])


class LanguageTest(unittest.TestCase):
    def test_every_sentence_exists_in_every_language(self):
        import string

        def blanks(text):
            return sorted(name for _, name, _, _ in string.Formatter().parse(text) if name)

        for lang in LANGS:
            self.assertEqual(set(STRINGS[lang]), set(STRINGS["en"]), lang)
            for key, text in STRINGS[lang].items():
                self.assertEqual(blanks(text), blanks(STRINGS["en"][key]), f"{lang} {key}")

    def test_choosing_a_language(self):
        self.assertEqual(pick_lang(None, "", "fr-CH, fr;q=0.9, en;q=0.8"), "fr")
        self.assertEqual(pick_lang("zh_CN.UTF-8"), "zh")
        self.assertEqual(pick_lang("de-DE,zh;q=0.5"), "zh")
        self.assertEqual(pick_lang("de"), "en")
        self.assertIn('{"to"', t("en", "bad_body"))


if __name__ == "__main__":
    unittest.main()
