# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""A small server that behaves like Hugging Face, and badly on request; for the tests of the app (app/Checks.swift). Prints its port and then the list of files.
/set?cut=2&error=1...: how it misbehaves; /asked: what was asked for since the last /set."""
import hashlib, http.server, json, random, sys, time, urllib.parse
rnd = random.Random(7); data = {f: rnd.getrandbits(8 * n).to_bytes(n, "big") for f, n in {"big-unbound/experts.bin": 9000000, "big-unbound/fixed.bin": 300000, "big-unbound/index.json": 200, "big-flash/fixed.bin": 100000, "big-flash/index.json": 100}.items()}
mode = {}; asked = []
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def take(self, k):
        if mode.get(k, 0) > 0: mode[k] -= 1; return True
        return False
    def text(self, s): b = json.dumps(s).encode(); self.send_response(200); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        if u.path == "/set": mode.clear(); mode.update({k: float(v[0]) for k, v in urllib.parse.parse_qs(u.query).items()}); asked.clear(); return self.text("ok")
        if u.path == "/asked": return self.text(asked)
        if u.path.startswith("/x/y/resolve/abc/") and mode.get("move"): self.send_response(302); self.send_header("Location", "/elsewhere/" + u.path.split("/resolve/abc/")[-1]); self.send_header("Content-Length", "0"); self.end_headers(); return
        f = u.path.split("/resolve/abc/")[-1].replace("/elsewhere/", ""); b = data.get(f); at = int((self.headers.get("Range") or "bytes=0-")[6:-1]); asked.append([f, at, self.headers.get("User-Agent")])
        if b is None or mode.get("gone"): return self.send_error(404)
        if self.take("error"): return self.send_error(503)
        if self.take("garbage"): self.wfile.write(b"garbage\r\n\r\n"); self.close_connection = True; return
        if mode.get("norange"): at = 0
        out = b[at:]
        if f.endswith("experts.bin") and self.take("damage"): out = out[:1000] + bytes([out[1000] ^ 1]) + out[1001:]
        self.send_response(206 if at else 200); self.send_header("Content-Length", str(len(out)))
        if at: self.send_header("Content-Range", f"bytes {at + (1 if self.take('shifted') else 0)}-{len(b) - 1}/{len(b)}")
        self.end_headers(); n = len(out)
        if n > 5000000 and self.take("cut"): n = 4500000
        try:
            for i in range(0, n, 500000): self.wfile.write(out[i:min(n, i + 500000)]); time.sleep(mode.get("slow", 0))
        except OSError: return
        if n < len(out): self.close_connection = True; self.wfile.flush(); self.connection.shutdown(1)
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); print(s.server_port, flush=True)
print(json.dumps({"big": {"main": "big-unbound", "about": "A test", "repo": "x/y", "revision": "abc", "license": "none", "files": {f: [len(b), hashlib.sha256(b).hexdigest()] for f, b in data.items()}}}), flush=True); s.serve_forever()
