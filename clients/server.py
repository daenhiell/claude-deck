"""Client Finder website: the Agent Bay client finder (leads.py + the Clients tab) as its own local site.

Run: python server.py   then open http://127.0.0.1:8800
Reads public job posts only. It never applies, messages or signs in anywhere.
"""
import json
import os
import sys
import traceback
import urllib.parse
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import leads

HERE = os.path.dirname(os.path.abspath(__file__))
PORT = 8800
BOOK = leads.LeadBook(os.path.join(HERE, "leads.json"))


class Router:
    def __init__(self):
        self.routes = {}

    def add(self, method, paths, fn):
        for p in paths:
            self.routes[(method, p)] = fn


ROUTER = Router()
leads.register_routes(ROUTER, BOOK)  # the exact routes the bay uses


class Handler(BaseHTTPRequestHandler):
    def js(self, obj, code=200):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        try:
            return json.loads(self.rfile.read(n) or b"{}")
        except ValueError:
            return {}

    def allowed(self):
        """Only this page may talk to the server. Blocks other websites in the user's browser (they could otherwise
        POST here and approve auto-apply messages) and DNS rebinding. Tools with no Origin header (curl, Claude) pass."""
        hosts = {f"127.0.0.1:{PORT}", f"localhost:{PORT}"}
        origin = self.headers.get("Origin")
        return self.headers.get("Host") in hosts and (origin is None or origin in {f"http://{h}" for h in hosts})

    def handle_route(self, method):
        if not self.allowed():
            return self.js({"error": "forbidden"}, 403)
        u = urllib.parse.urlparse(self.path)
        if method == "GET" and u.path == "/":
            with open(os.path.join(HERE, "index.html"), "rb") as f:
                data = f.read()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        fn = ROUTER.routes.get((method, u.path))
        if not fn:
            return self.js({"error": "not found"}, 404)
        try:
            fn(self, u, urllib.parse.parse_qs(u.query))
        except KeyError as ex:
            self.js({"error": f"missing {ex}"}, 400)
        except ValueError as ex:  # leads.py raises ValueError with a readable message
            self.js({"error": str(ex)}, 400)
        except Exception:
            traceback.print_exc()
            self.js({"error": "server error, see the console"}, 500)

    def do_GET(self):
        self.handle_route("GET")

    def do_POST(self):
        self.handle_route("POST")

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    if sys.stderr is None:  # started hidden with pythonw: write to a log file instead of a console
        sys.stdout = sys.stderr = open(os.path.join(HERE, "server.log"), "a", buffering=1)
    url = f"http://127.0.0.1:{PORT}"
    try:
        srv = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)  # localhost only
    except OSError:
        print(f"Port {PORT} is busy: Client Finder is probably already running. Opening {url}")
        webbrowser.open(url)
        sys.exit(0)
    print(f"Client Finder on {url}  (Ctrl+C to stop)")
    if "--no-open" not in sys.argv:
        webbrowser.open(url)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
