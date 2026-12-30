# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""./onylith get against a small server of our own that breaks off, damages, refuses and ignores ranges. Needs no model and no internet."""
import hashlib, http.server, json, os, pathlib, random, shutil, subprocess, sys, tempfile, threading, time
R = pathlib.Path(__file__).resolve().parent.parent; T = pathlib.Path(tempfile.mkdtemp()); bad = 0; rnd = random.Random(5); data = {f: rnd.randbytes(n) if hasattr(rnd, "randbytes") else os.urandom(n) for f, n in {"big-unbound/experts.bin": 9000000, "big-unbound/fixed.bin": 3000000, "big-unbound/index.json": 900, "big-flash/index.json": 500, "big-flash/fixed.bin": 700000}.items()}; mode = {"cut": 0, "damage": 0, "error": 0, "norange": False, "slow": 0, "garbage": 0, "chunked": 0}; asked = []
def ok(name, good, info=""):
    global bad; bad += not good; print(("ok    " if good else "WRONG ") + name, "" if good else info, flush=True)
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        f = self.path.split("/resolve/abc/")[-1]; b = data.get(f); at = int((self.headers.get("Range") or "bytes=0-")[6:-1]); asked.append((f, at))
        if b is None: self.send_error(404); return
        if mode["error"]: mode["error"] -= 1; self.send_error(503); return
        if mode["norange"]: at = 0
        if mode["garbage"]: mode["garbage"] -= 1; self.wfile.write(b"garbage\r\n\r\n"); self.close_connection = True; return
        if mode["chunked"]: mode["chunked"] -= 1; self.protocol_version = "HTTP/1.1"; self.send_response(200); self.send_header("Transfer-Encoding", "chunked"); self.end_headers(); self.wfile.write(b"ffff\r\nabc"); self.wfile.flush(); self.close_connection = True; self.connection.close(); return
        if mode["slow"]: time.sleep(mode["slow"])
        out = b[at:]
        if mode["damage"] and f.endswith("experts.bin"): mode["damage"] -= 1; out = out[:1000] + bytes([out[1000] ^ 1]) + out[1001:]
        self.send_response(206 if at else 200); self.send_header("Content-Length", str(len(out)))
        if at: self.send_header("Content-Range", f"bytes {at}-{len(b) - 1}/{len(b)}")
        self.end_headers(); n = len(out)
        if mode["cut"] and n > 5000000: mode["cut"] -= 1; n = 4500000
        try: self.wfile.write(out[:n])
        except OSError: pass
        if n < len(out): self.close_connection = True; self.connection.close()
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); threading.Thread(target=s.serve_forever, daemon=True).start()
(T / "tools").mkdir(); shutil.copy(R / "tools/get_model.py", T / "tools"); shutil.copy(R / "tools/place.py", T / "tools"); own = T / "models/own"
def manifest(**more): (T / "tools/models.json").write_text(json.dumps({"big": {"main": "big-unbound", "about": "A test", "repo": "x/y", "revision": "abc", "license": "none", "files": {f: [len(b), hashlib.sha256(b).hexdigest()] for f, b in data.items()}, **more}}))
def run(name="big", code=0, py=sys.executable): r = subprocess.run([py, str(T / "tools/get_model.py"), *([name] if name else [])], capture_output=True, text=True, env={**os.environ, "ONYLITH_HUB": f"http://127.0.0.1:{s.server_port}"}); return r.returncode == code, r.stdout + r.stderr
def whole(): return all((own / f).exists() and (own / f).read_bytes() == b for f, b in data.items()) and not list(own.glob(".get*"))
def fresh(): shutil.rmtree(own, ignore_errors=True); own.mkdir(parents=True); asked.clear()
manifest(); fresh(); g, o = run(); ok("a plain fetch", g and whole(), o); g, o = run(); ok("a second time: nothing to do", g and "already" in o, o)
fresh(); mode["cut"] = 2; g, o = run(); ok("a broken connection goes on halfway", g and whole() and any(a > 0 for _, a in asked), (o, asked))
fresh(); mode["error"] = 3; g, o = run(); ok("errors of the server are tried again", g and whole(), o)
fresh(); mode["damage"] = 1; g, o = run(); ok("a damaged file is fetched again", g and whole() and "damaged" in o, o)
fresh(); mode["damage"] = 9; g, o = run(code=1); ok("damaged twice: no model appears", g and not (own / "big-unbound").exists() and "damaged twice" in o, o); mode["damage"] = 0; g, o = run(); ok("  and afterwards it works", g and whole(), o)
fresh(); w = own / ".get-big-unbound/big-unbound"; w.mkdir(parents=True); (w / "experts.bin.part").write_bytes(data["big-unbound/experts.bin"][:5000000]); g, o = run(); ok("goes on after being stopped", g and whole() and ("big-unbound/experts.bin", 5000000) in asked, (o, asked))
fresh(); w.mkdir(parents=True); (w / "experts.bin.part").write_bytes(b"x" * 5000000); g, o = run(); ok("a wrong half file does not survive", g and whole(), o)
fresh(); w.mkdir(parents=True); (w / "experts.bin.part").write_bytes(data["big-unbound/experts.bin"][:5000000]); mode["norange"] = True; g, o = run(); ok("a server that cannot go on halfway", g and whole(), o); mode["norange"] = False
fresh(); (own / "big-flash").mkdir(); (own / "big-flash/index.json").write_text("mine"); g, o = run(); ok("what is there stays as it is", g and (own / "big-flash/index.json").read_text() == "mine" and (own / "big-unbound/index.json").exists(), o)
fresh(); (own / "big-unbound").mkdir(); (own / "big-unbound/fixed.bin").write_text("half"); g, o = run(code=1); ok("an incomplete folder is not overwritten", g and (own / "big-unbound/fixed.bin").read_text() == "half" and "not complete" in o, o)
fresh(); manifest(files={**{f: [len(b), hashlib.sha256(b).hexdigest()] for f, b in data.items()}, "big-unbound/huge.bin": [10 ** 15, "0" * 64]}); g, o = run(code=1); ok("too little room: nothing is fetched", g and "Not enough room" in o and not asked, (o, asked))
manifest(); fresh(); w.mkdir(parents=True); (w / "fixed.bin").write_bytes(b"x" * len(data["big-unbound/fixed.bin"])); (w.parent / "revision").write_text("older"); g, o = run(); ok("a finished file of another version is not trusted", g and whole(), o)
fresh(); w.mkdir(parents=True); (w / "fixed.bin").write_bytes(data["big-unbound/fixed.bin"]); g, o = run(); ok("a good one is kept", g and whole() and not any(f == "big-unbound/fixed.bin" for f, _ in asked), (o, asked))
fresh(); mode["garbage"] = 2; g, o = run(); ok("something that is not HTTP", g and whole(), o); fresh(); mode["chunked"] = 1; g, o = run(); ok("an answer in pieces that breaks off", g and whole() and "Traceback" not in o, o)
fresh(); mode["slow"] = 0.3; both = []; t = [threading.Thread(target=lambda: both.append(run(code=0))) for _ in range(2)]; t[0].start(); time.sleep(0.4); t[1].start(); [x.join() for x in t]; mode["slow"] = 0; ok("two at the same time: one refuses, the model is right", whole() and sorted(x[0] for x in both) == [False, True] and any("Another window" in x[1] for x in both), both)
fresh(); w.mkdir(parents=True); w.chmod(0o500); g, o = run(code=1); w.chmod(0o700); ok("a folder that cannot be written: said at once", g and "cannot be written" in o, o); fresh()
for f in ("../x/y", "a/../../y", "/etc/x", "a/b/c"): manifest(files={f: [5, "0" * 64]}); g, o = run(code=1); ok(f"a path outside the folder is refused: {f}", g and "damaged" in o and not asked, o)
manifest(revision="abc", files={"big-unbound/none.bin": [5, "0" * 64]}); g, o = run(code=1); ok("a file that is gone", g and "404" in o, o); manifest(); g, o = run(None); ok("without a name: the list", g and "./onylith get big" in o, o)
if os.path.exists("/usr/bin/python3"): fresh(); g, o = run(py="/usr/bin/python3"); ok("with the Python of Apple", g and whole(), o)
s.shutdown(); shutil.rmtree(T); print("ALL OK" if not bad else f"{bad} WRONG"); sys.exit(bad > 0)
