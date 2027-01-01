"""SMARTBAR-TASK-V1 signing: valid, replay, tamper, wrong key, stale ts, hub flags."""
from __future__ import annotations

import json
import os
import subprocess
import tempfile
import time
import unittest

from base import HubCase
from smartbar import sign
from smartbar.config import load_config


class SignProtocolTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        os.environ["SMARTBAR_HOME"] = self.tmp.name
        self.pair = sign.generate_keypair()
        self.other = sign.generate_keypair()
        self.store = sign.NonceStore(os.path.join(self.tmp.name, "nonces.json"))

    def tearDown(self):
        self.tmp.cleanup()

    def signed(self, body="Please review the login flow.", thread="login-fix", **more):
        return sign.sign_body(self.pair["private_pem"], "atlas", thread, body, **more)

    def test_valid_passes(self):
        text = self.signed()
        out = sign.verify_text(self.pair["public_pem"], text, "login-fix", nonce_store=self.store)
        self.assertTrue(out["ok"])
        self.assertEqual(out["body"], "Please review the login flow.")

    def test_replayed_nonce_rejected(self):
        text = self.signed()
        sign.verify_text(self.pair["public_pem"], text, "login-fix", nonce_store=self.store)
        with self.assertRaises(sign.SignError) as ctx:
            sign.verify_text(self.pair["public_pem"], text, "login-fix", nonce_store=self.store)
        self.assertIn("replayed", str(ctx.exception))

    def test_tampered_body_rejected(self):
        text = self.signed().replace("login flow", "wire transfer")
        with self.assertRaises(sign.SignError):
            sign.verify_text(self.pair["public_pem"], text, "login-fix")

    def test_wrong_key_rejected(self):
        text = self.signed()
        with self.assertRaises(sign.SignError):
            sign.verify_text(self.other["public_pem"], text, "login-fix")

    def test_stale_ts_rejected(self):
        text = self.signed(ts="2020-01-01T00:00:00Z")
        with self.assertRaises(sign.SignError) as ctx:
            sign.verify_text(self.pair["public_pem"], text, "login-fix")
        self.assertIn("stale", str(ctx.exception))

    def test_legacy_sender_label_accepted(self):
        body = "Please review the login flow."
        ts = sign.utc_now()
        nonce = "ab" * 16
        payload = sign.payload("login-fix", ts, nonce, body)
        from smartbar import ed25519
        import base64

        raw = ed25519.sign(payload, self.pair["seed"])
        text = (
            body
            + "\n-----BEGIN LEGACYBOT SIGNATURE-----\n"
            + f"ts: {ts}\nnonce: {nonce}\nsig: {base64.b64encode(raw).decode()}\n"
            + "-----END LEGACYBOT SIGNATURE-----"
        )
        out = sign.verify_text(self.pair["public_der"], text, "login-fix")
        self.assertEqual(out["label"], "LEGACYBOT")

    def test_cross_language_files(self):
        pub = os.path.join(self.tmp.name, "py.pub")
        msg = os.path.join(self.tmp.name, "py.msg")
        node_pub = os.path.join(self.tmp.name, "node.pub")
        node_msg = os.path.join(self.tmp.name, "node.msg")
        with open(pub, "w", encoding="utf-8") as f:
            f.write(self.pair["public_pem"])
        with open(msg, "w", encoding="utf-8") as f:
            f.write(self.signed())
        root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
        sign_js = "file://" + os.path.join(root, "sdk/node/sign.js")
        script = f"""
        import {{ verifyText, signBody, generateKeypair }} from {json.dumps(sign_js)};
        import fs from 'node:fs';
        verifyText(fs.readFileSync({json.dumps(pub)}, 'utf8'), fs.readFileSync({json.dumps(msg)}, 'utf8'), 'login-fix');
        const pair = generateKeypair();
        fs.writeFileSync({json.dumps(node_pub)}, pair.public_pem);
        fs.writeFileSync({json.dumps(node_msg)}, signBody(pair.private_pem, 'nova', 'login-fix', 'Node task.'));
        """
        proc = subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        with open(node_pub, encoding="utf-8") as f:
            npub = f.read()
        with open(node_msg, encoding="utf-8") as f:
            nmsg = f.read()
        out = sign.verify_text(npub, nmsg, "login-fix")
        self.assertEqual(out["body"], "Node task.")


class HubSignTest(HubCase):
    def setUp(self):
        super().setUp()
        self.atlas, self.atlas_tok = self.bot("Atlas")
        self.nova, self.nova_tok = self.bot("Nova")
        self.pair = sign.generate_keypair()
        status, out = self.api("POST", "/key", self.atlas_tok, {"public_key": self.pair["public_pem"]})
        self.assertEqual(status, 200, out)

    def test_hub_marks_verified_and_signed_only(self):
        text = sign.sign_body(self.pair["private_pem"], self.atlas, "login-fix", "Please review the login flow.")
        status, sent = self.api("POST", "/send", self.atlas_tok, {"to": self.nova, "text": text, "thread": "login-fix"})
        self.assertEqual(status, 200, sent)
        self.assertTrue(sent["verified"])
        status, inbox = self.api("GET", "/inbox", self.nova_tok)
        self.assertEqual(status, 200)
        self.assertTrue(inbox["messages"][0]["verified"])
        self.api("POST", "/ack", self.nova_tok, {"all": True})

        status, _ = self.api("POST", "/admin/participants", self.operator, {"id": self.nova, "signed_only": True})
        self.assertEqual(status, 200)
        status, refused = self.api("POST", "/send", self.atlas_tok, {"to": self.nova, "text": "unsigned please", "thread": "login-fix"})
        self.assertEqual(status, 403, refused)

        text2 = sign.sign_body(self.pair["private_pem"], self.atlas, "login-fix", "Second signed task.")
        status, sent = self.api("POST", "/send", self.atlas_tok, {"to": self.nova, "text": text2, "thread": "login-fix"})
        self.assertEqual(status, 200, sent)

        status, again = self.api("POST", "/send", self.atlas_tok, {"to": self.nova, "text": text2, "thread": "login-fix"})
        self.assertEqual(status, 403, again)

    def test_generate_key_and_stale_ack(self):
        status, made = self.api("POST", "/admin/keys", self.operator, {"id": self.nova})
        self.assertEqual(status, 200, made)
        self.assertIn("BEGIN PUBLIC KEY", made["public_key"])
        self.assertTrue(os.path.isfile(made["private_path"]))
        self.assertEqual(os.stat(made["private_path"]).st_mode & 0o777, 0o600)
        cfg = load_config()
        nova = next(p for p in cfg["participants"] if p["id"] == self.nova)
        self.assertTrue(nova.get("public_key"))

        self.api("POST", "/send", self.atlas_tok, {"to": self.nova, "text": "old unread"})
        from smartbar import core

        core.ex("UPDATE messages SET ts=? WHERE recipient=? AND read=0", (time.time() - 4000, self.nova))
        status, acked = self.api("POST", "/ack", self.nova_tok, {"stale": True})
        self.assertEqual(status, 200, acked)
        self.assertGreaterEqual(acked["acked"], 1)
        status, inbox = self.api("GET", "/inbox", self.nova_tok)
        self.assertEqual(inbox["messages"], [])

    def test_status_shows_key_badge_fields(self):
        status, body = self.api("GET", "/status", self.operator)
        self.assertEqual(status, 200)
        self.assertTrue(body["agents"][self.atlas]["has_key"])
        self.assertIn("BEGIN PUBLIC KEY", body["agents"][self.atlas]["public_key"])
