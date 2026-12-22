#!/usr/bin/env python3
"""Checks that the Claude connector lists tools without opening the app.

  swift build --product cuescreens-mcp
  python3 Tools/dev/connector_test.py "$(swift build --show-bin-path)/cuescreens-mcp"

Runs the connector against a test bridge (CUESCREENS_BRIDGE) in a throwaway folder, so it never
opens or talks to the operator's copy of the app:
  1. Nothing running and nothing saved: the packaged list is served, and a tool call says the app is not running.
  2. Bridge running: the list and instructions come from it and are saved; a tool call goes through, with the AI app's name.
  3. Bridge stopped: the saved list and instructions are served, and nothing tries to open the app.
"""
import json, os, shutil, socket, subprocess, sys, tempfile, threading

if len(sys.argv) != 2:
    sys.exit(__doc__)
BIN = sys.argv[1]
CATALOG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../Connector/catalog.json")
TOOLS = [{"name": "get_show", "description": "test", "inputSchema": {"type": "object"}}]
INSTRUCTIONS = "test instructions"
TOKEN = "test-token"


class FakeApp:
    """Answers the bridge's two requests the way the app does."""

    def __init__(self, bridge_file):
        self.sock = socket.socket()
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen()
        self.calls = []
        self.clients = []
        with open(bridge_file, "w") as f:
            json.dump({"port": self.sock.getsockname()[1], "token": TOKEN, "pid": os.getpid()}, f)
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        while True:
            try:
                c, _ = self.sock.accept()
            except OSError:
                return
            data = b""
            while not data.endswith(b"\n"):
                chunk = c.recv(65536)
                if not chunk:
                    break
                data += chunk
            req = json.loads(data)
            if req.get("token") != TOKEN:
                out = {"error": "bad token"}
            elif req["op"] == "list":
                out = {"tools": TOOLS, "instructions": INSTRUCTIONS}
            else:
                self.calls.append(req["name"])
                self.clients.append(req.get("client"))
                out = {"text": "called " + req["name"], "isError": False}
            c.sendall((json.dumps(out) + "\n").encode())
            c.close()

    def stop(self):
        self.sock.close()


def run(bridge_file):
    msgs = [
        {"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "clientInfo": {"name": "test-client", "version": "1"}}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        {"jsonrpc": "2.0", "id": 1, "method": "tools/list"},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "get_show", "arguments": {}}},
    ]
    env = dict(os.environ, CUESCREENS_BRIDGE=bridge_file)
    p = subprocess.run([BIN], input="".join(json.dumps(m) + "\n" for m in msgs),
                       capture_output=True, text=True, env=env, timeout=60)
    replies = {r["id"]: r.get("result") for r in map(json.loads, p.stdout.splitlines())}
    return replies, p.stderr


failures = []
def check(label, ok):
    print(("ok    " if ok else "FAIL  ") + label)
    if not ok:
        failures.append(label)


with tempfile.TemporaryDirectory() as d:
    # Laid out as in the .mcpb: the server with catalog.json beside it.
    os.mkdir(os.path.join(d, "server"))
    BIN = shutil.copy(BIN, os.path.join(d, "server", "cuescreens-mcp"))
    shutil.copy(CATALOG, os.path.join(d, "server", "catalog.json"))
    packaged = json.load(open(CATALOG))
    bridge_file = os.path.join(d, "bridge.json")
    cache = os.path.join(d, "connector-cache.json")

    r, err = run(bridge_file)
    check("1. nothing running: packaged instructions", r[0].get("instructions") == packaged["instructions"])
    check("1. nothing running: packaged tools", len(r[1]["tools"]) > 0 and r[1]["tools"] == packaged["tools"])
    check("1. nothing running: tool call says so", r[2]["isError"] and "not running" in r[2]["content"][0]["text"])
    # Each attempt to open logs once in test mode; only the tool call may make one, never the listing.
    check("1. nothing running: listing never tried to open the app", err.count("not opening the app") == 1)

    app = FakeApp(bridge_file)
    r, err = run(bridge_file)
    check("2. running: instructions from the app", r[0].get("instructions") == INSTRUCTIONS)
    check("2. running: tools from the app", r[1]["tools"] == TOOLS)
    check("2. running: tool call goes through", r[2]["content"][0]["text"] == "called get_show" and app.calls == ["get_show"])
    check("2. running: tool call names the AI app", app.clients == ["test-client"])
    saved = json.load(open(cache)) if os.path.exists(cache) else {}
    check("2. running: list saved", saved.get("tools") == TOOLS and saved.get("instructions") == INSTRUCTIONS)
    check("2. running: no token saved", TOKEN not in open(cache).read() if os.path.exists(cache) else False)
    app.stop()

    r, err = run(bridge_file)
    check("3. stopped: instructions from the saved list", r[0].get("instructions") == INSTRUCTIONS)
    check("3. stopped: tools from the saved list", r[1]["tools"] == TOOLS)
    check("3. stopped: tool call says the app is not running", r[2]["isError"])
    check("3. stopped: listing never tried to open the app", err.count("not opening the app") == 1)

print("passed" if not failures else f"{len(failures)} failed")
sys.exit(1 if failures else 0)
