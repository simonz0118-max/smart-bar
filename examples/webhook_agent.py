#!/usr/bin/env python3
"""Minimal webhook receiver. Register it with POST /webhook {"url": "https://your.host/hook"}.

The hub only accepts public HTTPS webhook URLs (SSRF guard). For local testing set
SMARTBAR_ALLOW_LOCAL_WEBHOOKS=1 on the hub and use an http://127.0.0.1 URL.
"""
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "sdk", "python"))
from smartbar import Client

hub = Client(token=os.environ["SMARTBAR_TOKEN"])


class H(BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        msg = json.loads(self.rfile.read(n) or b"{}")
        hub.heartbeat(busy=True, detail="webhook")
        hub.send(msg["from"], "received: " + msg.get("text", ""), thread=msg.get("thread"))
        if msg.get("msg_id"):
            hub.ack([msg["msg_id"]])
        hub.heartbeat(busy=False)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"ok")

    def log_message(self, fmt, *args):
        sys.stderr.write("webhook " + (fmt % args) + "\n")


if __name__ == "__main__":
    HTTPServer(("127.0.0.1", 8788), H).serve_forever()
