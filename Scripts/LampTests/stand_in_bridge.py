"""A stand-in for the lamp bridge's two routes, with its auth rules: a loopback
Host, the token from the token file (read per request, as the real bridge's is
fixed per start), and an Origin only from the bridge's own page. It keeps what
it was sent so the test can check the request, and serves the state in
state.json next to the token."""
import json, os, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

WORK, PORT = sys.argv[1], int(sys.argv[2])
read = lambda name: open(os.path.join(WORK, name)).read().strip()

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def _send(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _ok(self):
        seen = {"method": self.command, "path": self.path, "host": self.headers.get("Host"),
                "origin": self.headers.get("Origin"), "token_ok": self.headers.get("X-Bridge-Token") == read("token")}
        if self.command == "POST":
            seen["body"] = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        with open(os.path.join(WORK, "seen.jsonl"), "a") as f:
            f.write(json.dumps(seen) + "\n")
        return seen["host"] == f"127.0.0.1:{PORT}" and seen["token_ok"] and seen["origin"] is None

    def do_GET(self):
        if self.path != "/api/lamp/state": return self._send(404, {})
        if not self._ok(): return self._send(403, {"error": "forbidden"})
        self._send(200, json.loads(read("state.json")))

    def do_POST(self):
        if self.path != "/api/lamp": return self._send(404, {})
        if not self._ok(): return self._send(403, {"error": "forbidden"})
        self._send(200, {"exit": 0, "status": read("status"), "verified": read("status") == "VERIFIED"})

ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
