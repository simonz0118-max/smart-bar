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


if __name__ == "__main__":
    unittest.main()
