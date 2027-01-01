"""install.sh download checks: a 404 must not look like a successful zip."""
from __future__ import annotations

import os
import subprocess
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        return

    def do_GET(self):
        if self.path == "/ok.zip":
            body = b"PK\x03\x04fake-zip"
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        self.send_response(404)
        self.end_headers()
        self.wfile.write(b"missing")


class InstallDownloadTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.httpd = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        cls.thread = threading.Thread(target=cls.httpd.serve_forever, daemon=True)
        cls.thread.start()
        cls.base = f"http://127.0.0.1:{cls.httpd.server_address[1]}"

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()
        cls.httpd.server_close()

    def run_download(self, path):
        dest = os.path.join(self.tmp, "app.zip")
        script = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "install.sh"))
        cmd = f'SMARTBAR_INSTALL_LIB=1 source "{script}"; download_release "{self.base}{path}" "{dest}"'
        proc = subprocess.run(["bash", "-lc", cmd], capture_output=True, text=True)
        return proc.returncode, dest

    def setUp(self):
        self.tmp = tempfile.mkdtemp()

    def test_404_is_rejected_even_if_curl_retry_hides_the_status(self):
        code, dest = self.run_download("/missing.zip")
        self.assertNotEqual(code, 0)
        self.assertFalse(os.path.isfile(dest) and os.path.getsize(dest) > 0 and open(dest, "rb").read(2) == b"PK")

    def test_real_zip_is_accepted(self):
        code, dest = self.run_download("/ok.zip")
        self.assertEqual(code, 0)
        with open(dest, "rb") as f:
            self.assertEqual(f.read(2), b"PK")
