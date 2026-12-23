#!/usr/bin/env python3
"""Local dev server for the OpenFL html5 build.

Serves the static build *and* proxies `/api/*` to the live PR2 server. Because
the proxied requests come back through this same origin, the browser sees
same-origin responses and the missing CORS headers on pr2hub.com stop being a
problem.

Usage:

    python3 tools/dev_proxy.py            # serves export/html5/bin on :8000
    python3 tools/dev_proxy.py --port 9000 --dir export/html5/bin

Then open, for example:

    http://localhost:8000/?screen=campaign&apiHost=/api

The client builds level URLs on `apiHost`, so `/api/files/lists/campaign/1`
is forwarded to `https://pr2hub.com/files/lists/campaign/1`.
"""

import argparse
import http.server
import glob
import os
import re
import ssl
import time
import urllib.error
import urllib.request

UPSTREAM = "https://pr2hub.com"
API_PREFIX = "/api"
# Recorded runs: ghosts.local/<level id>/v<version>_<when>_<seconds>s_<player>.txt
GHOST_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "ghosts.local")
GHOST_PATH = re.compile(r"/ghosts/(\d+)/(\d+)")
GHOST_COUNT = 11
GHOST_MAX_BYTES = 5_000_000
# pr2hub.com may reject requests without a browser-ish User-Agent.
USER_AGENT = "Mozilla/5.0 (pr2-haxe-dev-proxy)"


def build_ssl_context():
    """Prefer certifi's CA bundle. The python.org macOS builds often ship with
    no usable system CA store, which otherwise fails cert verification."""
    try:
        import certifi

        return ssl.create_default_context(cafile=certifi.where())
    except ImportError:
        return ssl.create_default_context()


SSL_CONTEXT = build_ssl_context()


class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path == API_PREFIX or self.path.startswith(API_PREFIX + "/"):
            self.proxy("GET")
        elif GHOST_PATH.fullmatch(self.path):
            self.load_ghosts(*GHOST_PATH.fullmatch(self.path).groups())
        else:
            super().do_GET()

    def do_POST(self):
        if self.path == API_PREFIX or self.path.startswith(API_PREFIX + "/"):
            self.proxy("POST")
        elif GHOST_PATH.fullmatch(self.path):
            self.save_ghost(*GHOST_PATH.fullmatch(self.path).groups())
        else:
            self.send_error(404)

    def load_ghosts(self, level_id, version):
        """Send the newest runs of this exact level version, newest first."""
        paths = sorted(glob.glob(os.path.join(GHOST_DIR, level_id, f"v{version}_*.txt")), reverse=True)
        runs = []
        for path in paths[:GHOST_COUNT]:
            with open(path, encoding="utf-8") as file:
                runs.append(file.read())
        self.send_text(200, "".join(runs))

    def save_ghost(self, level_id, version):
        length = int(self.headers.get("Content-Length", "0"))
        if length > GHOST_MAX_BYTES:
            self.send_error(413)
            return
        text = self.rfile.read(length).decode("utf-8")
        fields = dict(line.split("=", 1) for line in text.splitlines() if "=" in line)
        if "pr2ghost" not in fields or not fields.get("frames", "").isdigit():
            self.send_error(400, "not a ghost run")
            return
        player = re.sub(r"[^A-Za-z0-9-]", "-", fields.get("player", "Guest"))[:30]
        seconds = int(fields["frames"]) / 30
        when = time.strftime("%Y%m%d-%H%M%S")
        folder = os.path.join(GHOST_DIR, level_id)
        os.makedirs(folder, exist_ok=True)
        path = os.path.join(folder, f"v{version}_{when}_{seconds:.2f}s_{player}.txt")
        with open(path, "w", encoding="utf-8") as file:
            file.write(text)
        self.log_message("saved ghost run %s", path)
        self.delete_old_ghosts(level_id, version)
        self.send_text(200, "saved")

    def delete_old_ghosts(self, level_id, version):
        """Keep the newest runs of this level version. Delete all its other runs."""
        folder = os.path.join(GHOST_DIR, level_id)
        newest_first = sorted(glob.glob(os.path.join(folder, f"v{version}_*.txt")), reverse=True)
        keep = newest_first[:GHOST_COUNT]
        for path in glob.glob(os.path.join(folder, "v*.txt")):
            if path not in keep:
                os.remove(path)
                self.log_message("deleted old ghost run %s", path)

    def send_text(self, status, text):
        body = text.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def proxy(self, method):
        upstream_url = UPSTREAM + self.path[len(API_PREFIX):]
        body = None
        headers = {"User-Agent": USER_AGENT}
        if method == "POST":
            length = int(self.headers.get("Content-Length", "0"))
            body = self.rfile.read(length)
            content_type = self.headers.get("Content-Type")
            if content_type:
                headers["Content-Type"] = content_type
        request = urllib.request.Request(upstream_url, data=body, headers=headers, method=method)
        try:
            with urllib.request.urlopen(request, timeout=20, context=SSL_CONTEXT) as response:
                body = response.read()
                status = response.status
                content_type = response.headers.get("Content-Type", "text/plain")
        except urllib.error.HTTPError as error:
            body = error.read()
            status = error.code
            content_type = error.headers.get("Content-Type", "text/plain")
        except Exception as error:  # noqa: BLE001 - surface any proxy failure to the client
            body = f"dev proxy error fetching {upstream_url}: {error}".encode("utf-8")
            status = 502
            content_type = "text/plain"

        self.log_message("proxy %s %s -> %s [%s]", method, self.path, upstream_url, status)
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(body)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port", type=int, default=8000)
    parser.add_argument("--dir", default="export/html5/bin", help="static build directory to serve")
    args = parser.parse_args()

    directory = os.path.abspath(args.dir)
    if not os.path.isdir(directory):
        parser.error(f"build directory not found: {directory} (run `haxelib run openfl build html5` first)")

    handler = lambda *handler_args, **handler_kwargs: Handler(*handler_args, directory=directory, **handler_kwargs)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", args.port), handler)
    print(f"serving {directory} on http://localhost:{args.port}")
    print(f"proxying {API_PREFIX}/* -> {UPSTREAM}/*")
    print(f"open http://localhost:{args.port}/?screen=campaign&apiHost={API_PREFIX}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nshutting down")
        server.shutdown()


if __name__ == "__main__":
    main()
