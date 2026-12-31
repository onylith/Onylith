# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""System prompts stay in the store when one-off prompts fill it; the answers stay the same.  test_keep.py [ENGINE FOLDER]"""
import json, os, shutil, struct, subprocess, sys, time, urllib.request
E = sys.argv[1] if len(sys.argv) > 1 else "."; PORT = 8391; M = os.environ.get("MODEL", "models/own/qwen4-unbound"); BAD = 0
WORDS = "the cat sat on windowsills and gazed outside where drizzle fell across this old hamlet while nobody there spoke".split()
def text(n, seed): return " ".join(WORDS[(i * 7 + seed * (i % 5 + 1) + i // 9) % len(WORDS)] + (f" {seed * 31 + i}." if i % 9 == 8 else "") for i in range(n))
def ok(name, good, info=""):
    global BAD; BAD += not good; print(("ok    " if good else "WRONG ") + name, info, flush=True)
class Run:
    def __init__(s, st, starts="1", log=None):
        s.p = subprocess.Popen([E + "/bin/engine", "serve", "--model", M, "--port", str(PORT), "--ctx", "8192", "--store", st, "--store-gb", "1"], cwd=E, stdout=open("keep-server.log", "a"), stderr=subprocess.STDOUT, env={**os.environ, "ENGINE_LEAN": "0", "ENGINE_STARTS": starts, **({"ENGINE_LOG": log} if log else {})})
        for _ in range(600):
            try: urllib.request.urlopen(f"http://127.0.0.1:{PORT}/health", timeout=1); return
            except OSError:
                if s.p.poll() is not None: sys.exit("the engine stopped")
                time.sleep(.1)
        sys.exit("the engine does not answer")
    def ask(s, user, system=None, n=24, more=[]):
        q = {"messages": ([{"role": "system", "content": system}] if system else []) + [{"role": "user", "content": user}] + more, "max_tokens": n, "temperature": 0}
        a = json.load(urllib.request.urlopen(urllib.request.Request(f"http://127.0.0.1:{PORT}/v1/chat/completions", json.dumps(q).encode(), {"Content-Type": "application/json"}), timeout=300)); return a["choices"][0]["message"].get("content"), a["timings"]
    def stop(s): s.p.terminate(); s.p.wait()
def size(st): return sum(os.path.getsize(os.path.join(st, f)) for f in os.listdir(st))
def starts_(st):      # file -> mark, for every saved prompt: 0 an ordinary one, 1 a system prompt, 2 one that came back
    o = {}
    for f in os.listdir(st):
        if f.endswith(".kv"):
            with open(os.path.join(st, f), "rb") as h: o[os.path.join(st, f)] = struct.unpack_from("<I", h.read(24), 20)[0]
    return o
SYS = "You are a concise assistant. Background: " + text(700, 3); out = {}
for starts in ("0", "1"):
    st = os.path.abspath("keep-store"); shutil.rmtree(st, ignore_errors=True); lg = os.path.abspath("keep-log"); shutil.rmtree(lg, ignore_errors=True); r = Run(st, starts, lg)
    try:
        a = [r.ask("What is the capital of Peru?", SYS)[0]]
        for i in range(10): a.append(r.ask(text(420, 11 + i) + " Summarize in one sentence.", n=4)[0])
        ok(f"rule {starts}: the store stays within its limit", size(st) <= 1e9, f"{size(st) / 1e6:.0f} MB, {len(os.listdir(st)) - 1} prompts")
        x, t = r.ask("What is the capital of Chile?", SYS); a.append(x); print("      again:", t["from_disk"], "from the SSD,", t["prompt_n"], "read,", t["prompt_ms"], "ms")
        ok("rule 0: pushed out, as before" if starts == "0" else "rule 1: the system prompt is still there", (t["from_disk"] > 700) == (starts == "1"))
        if starts == "1":
            r.stop(); r = Run(st, starts, lg)
            for i in range(9): r.ask(text(420, 41 + i) + " Summarize in one sentence.", n=1)
            x, t = r.ask("What is the capital of Chile?", SYS); ok("after a restart the mark is still known", t["from_disk"] > 700, t["from_disk"]); ok("the same answer from the SSD", x == a[-1])
            big = [r.ask("Name a color.", "Role %d. " % k + text(900, 60 + k), n=1)[1] for k in range(7)]; y = r.ask(text(900, 90) + " Summarize.", n=1); z = r.ask(text(900, 91) + " Summarize.", n=1); w = r.ask(text(900, 90) + " Summarize.", n=1)[1]
            ok("many system prompts leave room for a conversation", w["from_disk"] > 700, w["from_disk"]); ok("and stay within the limit", size(st) <= 1e9, f"{size(st) / 1e6:.0f} MB")
            r.ask("Name an animal.", SYS, n=1); r.stop(); two = [f for f, k in starts_(st).items() if k == 2]; ok("one system prompt is marked as come back", len(two) == 1, list(starts_(st).values()))
            with open(two[0], "r+b") as h: h.seek(20); h.write(b"\0\0\0\0")      # as saved by an engine from before
            r = Run(st, starts, lg); r.ask("Name a tree.", SYS, n=1); r.stop(); ok("a file from before gets its mark when it is used", starts_(st).get(two[0]) == 2, starts_(st).get(two[0]))
            os.utime(two[0], (time.time() - 7200,) * 2); r = Run(st, starts, lg)
            for i in range(9): r.ask(text(420, 71 + i) + " Summarize in one sentence.", n=1)
            ok("after two hours without use it makes room", not os.path.exists(two[0]))
            q = [json.loads(l) for f in os.listdir(lg) for l in open(os.path.join(lg, f))]; ok("the logbook has the common part", any(j.get("common", 0) > 700 for j in q if j.get("kind") == "request"))
        out[starts] = a
    finally: r.stop()
ok("both rules give the same answers", out["0"] == out["1"][:len(out["0"])]); shutil.rmtree("keep-store"); shutil.rmtree("keep-log"); print("ALL OK" if not BAD else f"{BAD} WRONG"); sys.exit(BAD > 0)
