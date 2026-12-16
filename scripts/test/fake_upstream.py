"""A stand-in for claude-server in the CI simulator run (ui-test.yml `local_server`): `/v1/usage` accepts only the run's
throwaway key, which is all productium-server asks of it before it hands out a Whiteboard session.

    python3 scripts/test/fake_upstream.py PORT
"""
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

KEY = "cs_ci-local-board"


class Usage(BaseHTTPRequestHandler):
    def do_GET(self):
        ok = self.path.split("?")[0] == "/v1/usage" and self.headers.get("x-api-key") == KEY
        self.send_response(200 if ok else 401)
        self.send_header("content-type", "application/json")
        self.end_headers()
        self.wfile.write(b"{}")

    def log_message(self, *args):
        pass


HTTPServer(("127.0.0.1", int(sys.argv[1])), Usage).serve_forever()
