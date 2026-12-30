# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""After a pause the next question starts at once: the engine holds its memory (macOS takes it back after a few seconds otherwise). And "progress": true tells how far reading is. test_hold.py MODEL"""
import http.client, json, pathlib, shutil, signal, subprocess, sys, time
R = pathlib.Path(__file__).resolve().parent.parent; M = sys.argv[1]; P = 8143; ST = R / ".cache/thold"; bad = 0
def ok(n, b, x=""):
    global bad; print("ok   " if b else "WRONG", n, x, flush=True); bad += not b
def ask(q, **more):
    c = http.client.HTTPConnection("127.0.0.1", P, timeout=200); t0 = time.time(); c.request("POST", "/v1/chat/completions", json.dumps({"messages": [{"role": "user", "content": q}], "stream": True, "max_tokens": 8, "temperature": 0, "chat_template_kwargs": {"enable_thinking": False}, **more}), {"Content-Type": "application/json"}); first = 0; notes = []
    for l in c.getresponse():
        if l.startswith(b": read "): notes.append([int(x) for x in l.split() if x.isdigit()])
        if l.startswith(b"data: {") and not first and json.loads(l[6:])["choices"][0]["delta"].get("content"): first = time.time() - t0
    return first, notes
shutil.rmtree(ST, ignore_errors=True); s = subprocess.Popen(["bin/engine", "serve", "--model", M, "--port", str(P), "--ctx", "16384", "--store", str(ST), "--store-gb", "1"], cwd=R, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
try:
    for _ in range(300):
        try: c = http.client.HTTPConnection("127.0.0.1", P, timeout=2); c.request("GET", "/health"); c.getresponse().read(); break
        except OSError: time.sleep(.1)
    Q = "What is the capital of Belgium? One word."; ask(Q); near = ask(Q)[0]
    for _ in range(2): time.sleep(12); f = ask(Q)[0]; ok("after a pause of 12 s the first word comes at once", 0 < f < 1, f"{f:.2f} s, without a pause {near:.2f} s")
    long = " ".join(f"Boat {i} left the harbour at {i % 24} o'clock." for i in range(300)); _, n = ask(long + " How many boats? One number.", progress=True); ok("a long text: how far reading is", n and n[0][0] < n[0][1] and all(a[0] < b[0] and a[1] == b[1] for a, b in zip(n, n[1:])), n)
    _, n = ask("Again. " + long + " How many boats? One number."); ok("nobody asked for it: no such lines", not n, n); _, n = ask(Q, progress=True); ok("a short question: no such lines", not n, n)
finally: s.send_signal(signal.SIGTERM); s.wait(60); shutil.rmtree(ST, ignore_errors=True)
print("WRONG" if bad else "ALL OK"); sys.exit(bad > 0)
