# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Live statistics through the server: off is off, who may look, the figures against the answers' own `usage` and `timings`, looking while it works, leaving.  test_stats.py MODEL [CTX]"""
import atexit, http.client, json, os, socket, subprocess, sys, threading, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from prom import parse
M = sys.argv[1]; CTX = sys.argv[2] if len(sys.argv) > 2 else "8192"; KEY = "secret-\u00e9-123";      # not ASCII: the page sends the bytes of UTF-8
STORE = ".cache/stats-t/prompts"; bad = 0; log = open(".cache/stats-t/engine.log", "w")
def ok(what, x, more=""):
    global bad; print("ok   " if x else "WRONG", what, more, flush=True); bad += not x
def start(*more, key=None):
    with socket.socket() as s: s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
    p = subprocess.Popen(["./bin/engine", "serve", "--model", M, "--port", str(port), "--ctx", CTX, *(["--store", STORE, "--store-gb", "1"] if "STORE" in os.environ else ["--store-gb", "0"]), *more], stdout=log, stderr=log, env={**os.environ, **({"ENGINE_KEY": key} if key else {})})
    atexit.register(p.kill)      # also when a test stops halfway
    while p.poll() is None:
        try: socket.create_connection(("127.0.0.1", port), 1).close(); break
        except OSError: time.sleep(.1)
    return p, port
def stop(p): p.terminate(); p.wait(); time.sleep(3)
def get(port, path, method="GET", **h):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=60); c.request(method, path, headers={k.replace("_", "-"): v for k, v in h.items()}); r = c.getresponse(); b = r.read().decode(); c.close(); return r.status, b, r
for w in (["--stats"], ["--stats", "yes"]): r = subprocess.run(["./bin/engine", "serve", "--model", M, *w], capture_output=True, text=True, timeout=20); ok("refused: " + " ".join(w), r.returncode == 1 and "--stats takes on or off" in r.stdout + r.stderr)
P = ("/metrics", "/stats", "/stats/data")
p, port = start(); ok("off: 404", [get(port, x)[0] for x in P] == [404] * 3); stop(p)
p, port = start("--stats", "on", key=KEY); A = {"Authorization": ("Bearer " + KEY).encode()}
ok("the page needs no key", get(port, "/stats")[0] == 200); ok("the figures do", [get(port, x)[0] for x in P[::2]] == [401] * 2 and [get(port, x, **A)[0] for x in P[::2]] == [200] * 2); ok("GET only", [get(port, x, "POST", **A)[0] for x in P] == [405] * 3)
for n, h in (("foreign Host", {"Host": "evil.example"}), ("foreign Origin", {"Origin": "https://evil.example"}), ("Origin null", {"Origin": "null"}), ("another site", {"Sec-Fetch-Site": "cross-site"}), ("a neighbour site", {"Sec-Fetch-Site": "same-site"})): ok("403: " + n, [get(port, x, **{**A, **h})[0] for x in P] == [403] * 3)
s, b, r = get(port, "/metrics", **{**A, "Sec-Fetch-Site": "same-origin"}); ok("own page may; content type, no sharing", s == 200 and r.getheader("Content-Type") == "text/plain; version=0.0.4; charset=utf-8" and not r.getheader("Access-Control-Allow-Origin") and r.getheader("X-Content-Type-Options") == "nosniff")
l = subprocess.run(["lsof", "-nP", "-a", "-p", str(p.pid), "-iTCP", "-sTCP:LISTEN"], capture_output=True, text=True).stdout.splitlines()[1:]; ok("listens on 127.0.0.1 only", len(l) == 1 and f"127.0.0.1:{port} " in l[0]); stop(p)

p, port = start("--stats", "on"); look = lambda: (parse(get(port, "/metrics")[1]), json.loads(get(port, "/stats/data")[1])); seen, go, took, texts = [], True, [], []
def watch():
    while go:
        t = time.time(); a = get(port, "/stats/data")[1]; took.append(time.time() - t); t = time.time(); m = get(port, "/metrics")[1]; took.append(time.time() - t); seen.append((json.loads(a), parse(m))); texts.append(a + m); time.sleep(.1)
def ask(messages, n=120, **more):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=600); c.request("POST", "/v1/chat/completions", json.dumps({"messages": messages, "max_tokens": n, "temperature": 0, **more})); r = c.getresponse(); j = json.loads(r.read()); c.close(); return j
U = lambda x: {"role": "user", "content": x}; m0, d0 = look(); th = threading.Thread(target=watch); th.start(); L = [U("Name three colors and explain why. Chatterwaldo.")]; R = [ask(L)]; L += [R[0]["choices"][0]["message"], U("And three more?")]; time.sleep(2); R.append(ask(L))
R.append(ask([U("What is 17 * 23?")], 300, chat_template_kwargs={"enable_thinking": True})); R.append(ask([U("What is the weather in Ghent? Use the tool.")], 300, tools=[{"type": "function", "function": {"name": "chatterweather", "description": "Weather in a city", "parameters": {"type": "object", "properties": {"city": {"type": "string"}}, "required": ["city"]}}}]))
long = " ".join(f"Line {i}: the crate with number {i * 7919 % 1000} is in aisle {i % 13}." for i in range(int(os.environ.get("LINES", 160)))); R.append(ask([U(long + " Summarize.")], 200)); time.sleep(1.5); go = False; th.join(); m1, d1 = look()
S = lambda f: sum(f(x) for x in R); T = lambda k: S(lambda x: x["timings"][k]); D = lambda k: m1[k] - m0.get(k, 0); t = d1["total"]
near = lambda a, b, r=.01, z=.05: abs(a - b) <= max(z, r * abs(b)); src = [D('onylith_prompt_tokens_total{source="%s"}' % x) for x in ("computed", "memory", "ssd")]
ok("written tokens = usage", D("onylith_written_tokens_total") == S(lambda x: x["usage"]["completion_tokens"]), D("onylith_written_tokens_total")); ok("prompt tokens = usage", sum(src) == S(lambda x: x["usage"]["prompt_tokens"]) and src[1] == T("cache_n"), src); ok("steps", D("onylith_write_steps_total") == T("rounds"))
if "onylith_guessed_tokens_total" in m1: ok("guesses = timings", D("onylith_guessed_tokens_total") == T("draft_n") and D("onylith_guessed_tokens_accepted_total") == T("draft_n_accepted"))
ok("write seconds = timings", near(D("onylith_write_seconds_total"), T("predicted_ms") / 1e3), f"{D('onylith_write_seconds_total'):.3f} {T('predicted_ms') / 1e3:.3f}"); ok("read seconds = timings", near(D("onylith_read_seconds_total"), T("prompt_ms") / 1e3, .02), f"{D('onylith_read_seconds_total'):.3f} {T('prompt_ms') / 1e3:.3f}")
ends = [x["choices"][0]["finish_reason"] for x in R]; ok("outcomes", all(D('onylith_requests_total{outcome="%s"}' % e) == ends.count(e) for e in ("stop", "length", "tool_calls")) and not D('onylith_requests_total{outcome="cancelled"}') and not D('onylith_requests_total{outcome="error"}'), ends); ok("first word counted", D("onylith_time_to_first_token_seconds_count") == 5)
th_ = [bool(x["choices"][0]["message"].get("reasoning_content")) for x in R]; ok("thinking counted when there was thinking", (D("onylith_thinking_tokens_total") > 0) == any(th_), (D("onylith_thinking_tokens_total"), th_))
ok("page and Prometheus agree", t["out"] == m1["onylith_written_tokens_total"] and t["read"] == m1['onylith_prompt_tokens_total{source="computed"}'] and near(t["write_s"], m1["onylith_write_seconds_total"], 1e-6, 1e-6) and t["stop"] == m1['onylith_requests_total{outcome="stop"}'])
A5 = d1["answers"][:5][::-1]; ok("rows = answers", all(a["out"] == x["usage"]["completion_tokens"] and a["prompt"] == x["usage"]["prompt_tokens"] and a["kept"] + a["from_disk"] + a["read"] == a["prompt"] and a["end"] == e and near(a["write_s"], x["timings"]["predicted_ms"] / 1e3) for a, x, e in zip(A5, R, ends)))
if "onylith_expert_chosen_total{phase=\"write\"}" in m1: print(f"      experts: {100 * t['misses'] / max(1, t['chosen']):.1f}% on the spot, {100 * t['ahead'] / max(1, t['chosen']):.1f}% ahead, {100 * t['skipped'] / max(1, t['chosen']):.1f}% skipped"); ok("experts", 0 < t["misses"] + t["ahead"] + t["skipped"] < t["chosen"])
rest = t["write_s"] - t["guess_s"] - t["gpu_span_s"]; ok("time per word: guessing + pass + rest = all", -.02 * t["write_s"] <= rest <= .15 * t["write_s"] and t["ssd_wait_s"] <= t["gpu_span_s"], f"ms per word: guessing {1e3 * t['guess_s'] / t['out']:.2f}, SSD {1e3 * t['ssd_wait_s'] / t['out']:.2f}, GPU {1e3 * (t['gpu_span_s'] - t['ssd_wait_s']) / t['out']:.2f}, rest {1e3 * rest / t['out']:.2f}")
ok("looked while it worked", len(seen) > 20 and {"reading", "writing"} <= {d["now"]["phase"] for d, _ in seen}, f"{len(seen)} times, slowest {1e3 * max(took):.0f} ms, phases {sorted({d['now']['phase'] for d, _ in seen})}"); ok("answered within 100 ms", max(took) < .1)
ok("nothing falls", all(b[1].get(k, 0) >= v for a, b in zip(seen, seen[1:]) for k, v in a[1].items() if "_total" in k or "_bucket" in k) and all(b["now"]["done"] >= a["now"]["done"] for (a, _), (b, _) in zip(seen, seen[1:]) if a["now"]["id"] == b["now"]["id"]))
steps = sorted({d["now"]["done"] for d, _ in seen if d["now"]["id"] == A5[4]["id"]}); ok("progress in the long prompt ends at the end", steps[-1] == A5[4]["prompt"], f"{len(steps)} steps")
ok("no word of a conversation, no tool, no folder", not any(w in x for x in texts + [json.dumps(d1)] for w in ("hatterw", "Ghent", "crate", "/Users", "models/"))); print("      ", d1["machine"])
q = d1["machine"]["footprint"]; import ctypes; b = (ctypes.c_uint64 * 64)(); g = b[9] if ctypes.CDLL("/usr/lib/libproc.dylib").proc_pid_rusage(p.pid, 0, b) == 0 else 0; ok("memory as macOS says", g and abs(g - q) < .02 * g, (q, g and g))

def leave(text, wait, **more):      # goes away in the middle
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=60); c.request("POST", "/v1/chat/completions", json.dumps({"messages": [U(text)], "max_tokens": 3000, "temperature": 0, "stream": True})); time.sleep(wait) if not callable(wait) else wait(); c.sock.shutdown(socket.SHUT_RDWR); c.close()
def till(f, s=60):
    e = time.time() + s
    while time.time() < e:
        d = look()[1]
        if f(d): return d
        time.sleep(.05)
    raise SystemExit("WRONG waited in vain: " + json.dumps(d["now"]))
C = lambda d: d["total"]["cancelled"]; c0 = C(d1); leave("Write a very long story about a lighthouse.", lambda: till(lambda d: d["now"]["open"] and d["now"]["out"] > 20)); d = till(lambda d: d["now"]["phase"] in ("idle", "preparing")); ok("left while writing", C(d) == c0 + 1 and d["answers"][0]["end"] == "cancelled")
leave(long[::-1], lambda: till(lambda d: d["now"]["phase"] == "reading" and d["now"]["open"])); d = till(lambda d: d["now"]["phase"] == "idle"); ok("left while reading", C(d) == c0 + 2 and d["answers"][0]["out"] == 0)
a = threading.Thread(target=lambda: R.append(ask([U("Count to one hundred, in words.")], 150))); a.start(); till(lambda d: d["now"]["open"] and d["now"]["out"]); leave("Hello", lambda: till(lambda d: d["now"]["waiting"] == 1)); a.join(); d = till(lambda d: d["now"]["phase"] == "idle" and C(d) == c0 + 3, 30); ok("left while waiting", R[-1]["usage"]["completion_tokens"] == 150 or R[-1]["choices"][0]["finish_reason"] == "stop")
r0 = d["total"]["refused"]; e = ask([{"role": "nobody", "content": "x"}]); c = get(port, "/v1/chat/completions", "POST", Transfer_Encoding="chunked")[0]; d = look()[1]; ok("a bad request is counted apart", "error" in e and c == 400 and d["total"]["refused"] == r0 + 2 and d["total"]["answers"] == look()[1]["total"]["answers"])
cpu = lambda: sum(float(x) * k for x, k in zip(subprocess.run(["ps", "-o", "cputime=", "-p", str(p.pid)], capture_output=True, text=True).stdout.strip().replace(",", ".").split(":")[::-1], (1, 60, 3600))); time.sleep(3); seen = []
while not seen or (seen[-1] >= .1 and len(seen) < 4): x = cpu(); time.sleep(5); seen.append(cpu() - x)      # Mistral needs a few seconds more to come to rest
ok("at rest", seen[-1] < .1, f"{[round(x, 2) for x in seen]} s of processor time in 5 s"); stop(p)
print("WRONG" if bad else "OK"); sys.exit(bad > 0)
