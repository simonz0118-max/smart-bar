import json
import os
import tempfile
import unittest

from smartbar.cli import main
from smartbar.config import load_config, load_tokens


class CliTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        os.environ["SMARTBAR_HOME"] = self.tmp.name

    def tearDown(self):
        self.tmp.cleanup()

    def test_init_register_token(self):
        self.assertEqual(main(["init", "--minimal"]), 0)
        cfg = load_config()
        self.assertEqual([p["id"] for p in cfg["participants"]], ["operator"])
        self.assertEqual(main(["register", "--id", "coder", "--name", "Coder", "--color", "#22AA88"]), 0)
        ids = [p["id"] for p in load_config()["participants"]]
        self.assertIn("coder", ids)
        tok = load_tokens()["coder"]
        self.assertGreater(len(tok), 20)
        with open(os.path.join(self.tmp.name, "bar.json"), encoding="utf-8") as f:
            bar = json.load(f)
        self.assertTrue(any(p["id"] == "coder" for p in bar["participants"]))
        self.assertNotIn("token", json.dumps(bar))
        bar["overrides"] = {"coder": {"name": "Local name"}}
        with open(os.path.join(self.tmp.name, "bar.json"), "w", encoding="utf-8") as f:
            json.dump(bar, f)
        self.assertEqual(main(["register", "--id", "reader", "--name", "Reader"]), 0)
        with open(os.path.join(self.tmp.name, "bar.json"), encoding="utf-8") as f:
            again = json.load(f)
        self.assertEqual(again["overrides"]["coder"]["name"], "Local name")

    def test_signing_commands_read_the_local_token(self):
        self.assertEqual(main(["init", "--minimal"]), 0)
        self.assertEqual(main(["register", "--id", "atlas", "--name", "Atlas"]), 0)
        from smartbar.cli import _token_for

        self.assertEqual(_token_for("atlas"), load_tokens()["atlas"])
        self.assertEqual(_token_for("atlas", "explicit"), "explicit")
        self.assertEqual(main(["keygen", "--id", "atlas"]), 0)
        self.assertTrue(os.path.isfile(os.path.join(self.tmp.name, "keys", "atlas.pem")))


if __name__ == "__main__":
    unittest.main()
