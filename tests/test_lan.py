# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""The engine on the network: only with a key.   test_lan.py MODEL_DIR   (ENGINE: other binary)"""
import http.client, json, os, socket, subprocess, sys, time
R = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); os.chdir(R); E = os.environ.get("ENGINE", "bin/engine"); KEY = "test-" + "k" * 40; bad = 0
s = socket.socket(); s.bind(("0.0.0.0", 0)); PORT = s.getsockname()[1]; s.close()
with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s: s.connect(("192.0.2.1", 9)); IP = s.getsockname()[0]
def ok(n, c, info=""):
    global bad; bad += not c; print(("ok    " if c else "WRONG ") + n, "" if c else str(info)[:500], flush=True)
def start(**e): return subprocess.Popen([E, "serve", "--model", sys.argv[1], "--port", str(PORT), "--ctx", "4096", "--slots", "1500", "--store-gb", "0"], stdout=open(".cache/test-lan.txt", "w"), stderr=subprocess.STDOUT, env={**{k: v for k, v in os.environ.items() if not k.startswith("ENGINE_")}, **e})
def refused(**e):
    p = start(**e)
    try: return p.wait(60) != 0 and "ENGINE_" in open(".cache/test-lan.txt").read()
    except subprocess.TimeoutExpired: p.kill(); p.wait(); return False
def ready(p, host):
    for _ in range(600):
        try: c = http.client.HTTPConnection(host, PORT, timeout=2); c.request("GET", "/health"); c.getresponse().read(); return
        except OSError: time.sleep(.1); assert p.poll() is None, "server stopped"
def req(host, path, body=None, **h):
    c = http.client.HTTPConnection(host, PORT, timeout=60); c.request("POST" if body is not None else "GET", path, body, {"Content-Type": "application/json", **{k.replace("_", "-"): v for k, v in h.items()}}); r = c.getresponse(); return r.status, r.read()
Q = json.dumps({"messages": [{"role": "user", "content": "What is 2 plus 3? Only the number."}], "max_tokens": 8, "temperature": 0, "chat_template_kwargs": {"enable_thinking": False}}); A = {"Authorization": "Bearer " + KEY}
ok("no key: does not start on the network", refused(ENGINE_LISTEN="0.0.0.0")); ok("short key: does not start", refused(ENGINE_LISTEN="0.0.0.0", ENGINE_KEY="short"))
p = start(ENGINE_LISTEN="0.0.0.0", ENGINE_KEY=KEY)
try:
    ready(p, "127.0.0.1"); st, b = req(IP, "/v1/chat/completions", Q, **A); ok("with the key, through the network address", st == 200 and "5" in json.loads(b)["choices"][0]["message"]["content"], b); ok("a name instead of a number", req("127.0.0.1", "/v1/models", Host="imac.local:1", **A)[0] == 200)
    ok("no key", req(IP, "/v1/chat/completions", Q)[0] == 401); ok("no key for the list of models", req(IP, "/v1/models")[0] == 401); W = ["", "Bearer", "Bearer ", KEY, "Bearer " + KEY[:-1], "Bearer " + KEY + "x", "bearer " + KEY, "Bearer " + KEY[:-1] + "x"]; ok("wrong keys", all(req(IP, "/v1/chat/completions", Q, Authorization=w)[0] == 401 for w in W))
    ok("large text without a key: refused at once", req(IP, "/v1/chat/completions", "x" * 3_000_000)[0] == 401); ok("no key from this Mac either", req("127.0.0.1", "/v1/chat/completions", Q)[0] == 401); ok("web pages refused, even with the key", req(IP, "/v1/models", Origin="http://example.com", **A)[0] == 403)
    ok("unknown addresses without a key", req(IP, "/x")[0] == 401 and req(IP, "/stats/data")[0] in (401, 404)); st, b = req(IP, "/health"); ok("health tells nothing else", st == 200 and set(json.loads(b)) == {"status", "instance"}, b)
    drip = [socket.create_connection((IP, PORT)) for _ in range(100)]; t0 = time.time(); live = set(drip); [x.settimeout(.001) for x in drip]; near = req("127.0.0.1", "/v1/chat/completions", Q, **A)[0]
    while live and time.time() - t0 < 14:
        for x in list(live):
            try: x.sendall(b"G"); live.discard(x) if x.recv(1) == b"" else None
            except TimeoutError: pass
            except OSError: live.discard(x)
        time.sleep(.3)
    took = time.time() - t0; ok("100 slow strangers: this Mac still gets in", near == 200, near); ok("slow strangers are cut off after 10 s", not live and 8 < took < 13, (len(live), took)); ok("and then the network works again", req(IP, "/v1/chat/completions", Q, **A)[0] == 200); [x.close() for x in drip]; ok("the key is not in the log", KEY not in open(".cache/test-lan.txt").read())
finally: p.terminate(); p.wait()
p = start()
try:
    ready(p, "127.0.0.1")
    try: socket.create_connection((IP, PORT), timeout=2).close(); shut = False
    except OSError: shut = True
    ok("without ENGINE_LISTEN: this Mac only", shut)
finally: p.terminate(); p.wait()
print("WRONG" if bad else "OK"); sys.exit(bool(bad))
