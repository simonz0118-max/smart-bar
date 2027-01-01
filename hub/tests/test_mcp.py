"""MCP for both generations of clients, over HTTP and as a local command."""
import json
import os
import subprocess
import sys
import time
import unittest

from base import HubCase
from smartbar import mcp
from smartbar.config import write_launcher

OLD = {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "t", "version": "1"}}}


def modern(method, req_id=1, version=mcp.MODERN, **params):
    return {"jsonrpc": "2.0", "id": req_id, "method": method, "params": {**params, "_meta": {mcp.VERSION_KEY: version}}}


class McpHttpTest(HubCase):
    def setUp(self):
        self.pid, self.token = self.bot("Mac " + self.id().rsplit(".", 1)[-1])

    def rpc(self, message, **headers):
        h = {"Accept": "application/json, text/event-stream", **{k.replace("_", "-"): v for k, v in headers.items()}}
        status, _, text = self.http("POST", "/mcp", self.token, message, h)
        return status, json.loads(text) if text else None

    def call(self, name, **args):
        _, out = self.rpc({"jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": {"name": name, "arguments": args}})
        result = out["result"]
        text = result["content"][0]["text"]
        return (None, text) if result.get("isError") else (json.loads(text), None)

    def test_handshake_of_older_clients(self):
        status, out = self.rpc(OLD)
        self.assertEqual(status, 200)
        self.assertEqual(out["result"]["protocolVersion"], "2025-06-18")
        self.assertIn(self.agents()[self.pid]["name"], out["result"]["instructions"])
        self.assertNotIn("resultType", out["result"])
        future = json.loads(json.dumps(OLD))
        future["params"]["protocolVersion"] = "2099-01-01"
        self.assertEqual(self.rpc(future)[1]["result"]["protocolVersion"], mcp.LEGACY[0])
        self.assertEqual(self.rpc({"jsonrpc": "2.0", "method": "notifications/initialized"}), (202, None))

    def test_newer_clients_need_no_handshake(self):
        h = {"MCP_Protocol_Version": mcp.MODERN}
        status, out = self.rpc(modern("server/discover"), Mcp_Method="server/discover", **h)
        self.assertEqual((status, out["result"]["resultType"]), (200, "complete"))
        self.assertIn(mcp.MODERN, out["result"]["supportedVersions"])
        status, out = self.rpc(modern("tools/list"), Mcp_Method="tools/list", **h)
        self.assertGreaterEqual(out["result"]["ttlMs"], 0)
        status, out = self.rpc(modern("tools/call", name="smartbar_participants", arguments={}), Mcp_Method="tools/call", Mcp_Name="smartbar_participants", **h)
        self.assertEqual((status, out["result"]["resultType"]), (200, "complete"))

    def test_newer_clients_get_the_errors_they_expect(self):
        h = {"MCP_Protocol_Version": mcp.MODERN}
        status, out = self.rpc(modern("nope"), Mcp_Method="nope", **h)
        self.assertEqual((status, out["error"]["code"]), (404, mcp.NO_METHOD))
        status, out = self.rpc(modern("tools/list"), Mcp_Method="tools/call", **h)
        self.assertEqual((status, out["error"]["code"]), (400, mcp.HEADER_MISMATCH))
        status, out = self.rpc(modern("tools/list"))
        self.assertEqual((status, out["error"]["code"]), (400, mcp.HEADER_MISMATCH))
        status, out = self.rpc(modern("tools/list", version="1900-01-01"), MCP_Protocol_Version="1900-01-01", Mcp_Method="tools/list")
        self.assertEqual((status, out["error"]["code"]), (400, mcp.UNSUPPORTED_VERSION))
        self.assertIn(mcp.MODERN, out["error"]["data"]["supported"])

    def test_tools(self):
        other, token = self.bot("Pen pal " + self.id()[-6:])
        sent, _ = self.call("smartbar_send", to=self.agents()[other]["name"], text="hi")
        self.assertTrue(sent["ok"])
        self.assertEqual(self.api("GET", "/inbox", token)[1]["messages"][0]["text"], "hi")
        self.api("POST", "/send", token, {"to": self.pid, "text": "hi back"})
        kept, _ = self.call("smartbar_inbox", keep_unread=True)
        self.assertEqual(len(kept["messages"]), 1)
        read, _ = self.call("smartbar_inbox")
        self.assertEqual(read["messages"][0]["text"], "hi back")
        self.assertEqual(self.call("smartbar_inbox")[0]["messages"], [])
        self.call("smartbar_status", busy=True, detail="thinking")
        self.assertEqual((self.agents()[self.pid]["busy"], self.agents()[self.pid]["detail"]), (True, "thinking"))
        self.assertIn("nobody called", self.call("smartbar_send", to="ghost", text="hi")[1])
        self.assertEqual(self.rpc({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "rm"}})[1]["error"]["code"], mcp.BAD_PARAMS)

    def test_batches_and_nonsense(self):
        ping = {"jsonrpc": "2.0", "method": "ping"}
        _, out = self.rpc([{**ping, "id": 1}, {**ping, "id": 2}, {"jsonrpc": "2.0", "method": "notifications/x"}])
        self.assertEqual([m["id"] for m in out], [1, 2])
        self.assertEqual(self.rpc({"hello": 1})[1]["error"]["code"], mcp.INVALID_REQUEST)

    def test_closed_to_strangers_and_web_pages(self):
        self.assertEqual(self.http("POST", "/mcp", None, OLD)[0], 401)
        self.assertEqual(self.http("POST", "/mcp", self.token, OLD, {"Origin": "https://evil.example"})[0], 403)
        self.assertEqual(self.http("POST", "/mcp", self.token, OLD, {"Origin": self.base})[0], 200)
        self.assertEqual(self.http("GET", "/mcp", self.token)[0], 405)
        self.assertEqual(self.http("DELETE", "/mcp", self.token)[0], 405)


class McpCommandTest(HubCase):
    """Starts the same command that goes into the Claude Desktop and Cursor settings."""

    def test_config_starts_a_working_server(self):
        self.assertTrue(write_launcher())
        inv = self.invite("Desktop")
        server = json.loads(inv["here"]["mcp"])["mcpServers"]["smartbar"]
        self.assertEqual(set(server), {"command", "args", "env"})
        self.assertNotIn(inv["id"], self.agents())
        # Desktop apps start it with almost no environment.
        proc = subprocess.Popen([server["command"], *server["args"]], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                text=True, encoding="utf-8", env={**server["env"], "PATH": "/usr/bin:/bin"})
        try:
            def ask(message):
                proc.stdin.write(json.dumps(message) + "\n")
                proc.stdin.flush()
                return json.loads(proc.stdout.readline())

            self.assertIn("as Desktop", ask(OLD)["result"]["instructions"])
            self.assertTrue(self.agents()[inv["id"]]["online"])
            proc.stdin.write("not json\n")
            self.assertEqual(ask({"jsonrpc": "2.0", "id": 2, "method": "ping"})["error"]["code"], mcp.PARSE_ERROR)
            self.assertEqual(json.loads(proc.stdout.readline()), {"jsonrpc": "2.0", "id": 2, "result": {}})
            self.assertEqual(len(ask({"jsonrpc": "2.0", "id": 3, "method": "tools/list"})["result"]["tools"]), len(mcp.TOOLS))
            # A long wait must not block everything else.
            proc.stdin.write(json.dumps({"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "smartbar_inbox", "arguments": {"wait": 20}}}) + "\n")
            began = time.time()
            self.assertEqual(ask({"jsonrpc": "2.0", "id": 5, "method": "ping"})["id"], 5)
            self.api("POST", "/send", self.operator, {"to": "desktop", "text": "你好"})
            answer = json.loads(proc.stdout.readline())
            self.assertEqual((answer["id"], json.loads(answer["result"]["content"][0]["text"])["messages"][0]["text"]), (4, "你好"))
            self.assertLess(time.time() - began, 3)
        finally:
            proc.stdin.close()
            proc.wait(10)
            proc.stdout.close()
        self.assertFalse(self.agents()[inv["id"]]["online"])

    def test_hub_that_is_closed_is_explained(self):
        env = {**os.environ, "SMARTBAR_HUB_URL": "http://127.0.0.1:9", "SMARTBAR_TOKEN": "x", "SMARTBAR_LANG": "zh"}
        ask = {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": "smartbar_inbox", "arguments": {}}}
        code = "import sys; sys.path.insert(0, sys.argv[1]); from smartbar.cli import main; main(['mcp'])"
        root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
        done = subprocess.run([sys.executable, "-c", code, root], input=json.dumps(ask) + "\n", capture_output=True, text=True, encoding="utf-8", timeout=20, env=env)
        result = json.loads(done.stdout)["result"]
        self.assertTrue(result["isError"])
        self.assertIn("请让用户打开 Smart Bar", result["content"][0]["text"])


if __name__ == "__main__":
    unittest.main()
