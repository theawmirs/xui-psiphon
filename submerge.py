#!/usr/bin/env python3
"""Merge several 3x-ui client subscriptions into ONE subscription URL.

Serves on SUB_MERGE_PORT; everything except /healthz returns the merged list
(base64 for clients, plain text for browsers).
"""
import base64
import os
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("SUB_MERGE_PORT", "8077"))
BASE_PATH = os.environ.get("SUB_BASE_PATH", "/sub/").strip("/")
IDS = [x for x in os.environ.get("SUB_IDS", "").split(",") if x]
LABELS = [x.strip() for x in os.environ.get("MERGE_LABELS", "").split(",")]


def fetch(sub_id):
    url = f"http://127.0.0.1:2096/{BASE_PATH}/{sub_id}"
    req = urllib.request.Request(url, headers={"User-Agent": "v2rayNG/1.8.5"})
    with urllib.request.urlopen(req, timeout=15) as r:
        return r.read().decode("utf-8", "replace").strip()


def collect():
    links = []
    for i, sid in enumerate(IDS):
        raw = fetch(sid)
        try:
            text = base64.b64decode(raw + "=" * (-len(raw) % 4)).decode("utf-8", "replace")
        except Exception:
            text = raw
        label = LABELS[i] if i < len(LABELS) else ""
        for line in text.splitlines():
            line = line.strip()
            if not line:
                continue
            if "#" in line:
                base, frag = line.split("#", 1)
                pretty = urllib.parse.unquote(frag)
                if label:
                    pretty = label
                elif "-" in pretty and " " not in pretty.rsplit("-", 1)[1]:
                    pretty = pretty.rsplit("-", 1)[0]  # drop the -<email> suffix
                line = base + "#" + urllib.parse.quote(pretty)
            links.append(line)
    return links


class H(BaseHTTPRequestHandler):
    def do_GET(self):  # noqa: N802
        if self.path.split("?")[0] == "/healthz":
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.end_headers()
            self.wfile.write(b"ok")
            return
        try:
            links = collect()
        except Exception as e:  # noqa: BLE001
            self.send_response(502)
            self.end_headers()
            self.wfile.write(f"merge failed: {e}".encode())
            return
        body = "\n".join(links) + "\n"
        accept = self.headers.get("Accept", "")
        if "text/html" in accept:
            out = body.encode()
            ctype = "text/plain; charset=utf-8"
        else:
            out = base64.b64encode(body.encode())
            ctype = "text/plain; charset=utf-8"
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(out)))
        self.send_header("Profile-Update-Interval", "12")
        self.end_headers()
        self.wfile.write(out)

    def log_message(self, *a):  # keep Railway logs quiet
        pass


if __name__ == "__main__":
    print(f"submerge listening on {PORT} ids={len(IDS)}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()
