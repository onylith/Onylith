# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Faults found by reading all code (27 Dec 2026), so that they stay away. No model needed; one check more with Ornith.   test_reviewed.py"""
import glob, json, os, random, re, signal, subprocess, sys, time
R = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); os.chdir(R); bad = 0
def ok(n, c, info=""):
    global bad; bad += not c; print(("ok    " if c else "WRONG ") + n, "" if c else str(info)[:400], flush=True)
def tool(cmd, *x): t = time.time(); o = subprocess.run(cmd, input="\n".join(json.dumps(y, ensure_ascii=False) for y in x) + "\n", capture_output=True, text=True).stdout.splitlines(); return [json.loads(l) for l in o], time.time() - t
# values of calls: what the tool says about them, also through anyOf
P = {"content": {"anyOf": [{"type": "string"}, {"type": "null"}]}, "limit": {"anyOf": [{"type": "integer"}, {"type": "null"}]}, "on": {"oneOf": [{"type": "boolean"}, {"type": "null"}]}, "plain": {"type": "string"}, "either": {"type": ["string", "integer"]}, "list": {"type": "array"}, "off": {"anyOf": [{"type": "boolean"}, {"type": "null"}]}}
V = {"content": '{"a": 1}', "limit": "5", "on": "True", "plain": "123", "either": "7", "list": "[1, 2]", "off": "None"}; want = {"content": '{"a": 1}', "limit": 5, "on": True, "plain": "123", "either": "7", "list": [1, 2], "off": None}
T = [{"type": "function", "function": {"name": "write", "parameters": {"type": "object", "properties": P}}}]; X = "<function=write>\n" + "".join(f"<parameter={k}>\n{v}\n</parameter>\n" for k, v in V.items()) + "</function>"; M = ' name="write">' + "".join(f'<param name="{k}">{v}</param>' for k, v in V.items())
A = {"Ornith": (["bin/texttool", "xmlcall", "models/own/tokenizer-qwen.bin"], {"text": X, "tools": T}), "Qwen4": (["bin/texttool4"], {"cmd": "call", "text": X, "tools": T}), "MiniCPM5": (["bin/texttool5", "call", "models/own/tokenizer-minicpm5.bin"], {"text": M, "tools": T})}
for n, (c, q) in A.items(): r = tool(c, q)[0][0]; ok(f"types of values, {n}", r and r["args"] == want, r); r = tool(c, dict(q, tools=[T[0]["function"]]))[0][0]; ok(f"the same with tools without a wrapper, {n}", r and r["args"] == want, r)
for n, w in (("Ornith", "5"), ("Qwen4", 5), ("MiniCPM5", "5")): c, q = A[n]; r = tool(c, dict(q, tools=[]))[0][0]; ok(f"nothing known about the tool, {n}: as before", r and r["args"]["limit"] == w, r)
# the options of the server: a sentence, not a page of code
import importlib.machinery, importlib.util; o = importlib.util.spec_from_loader("ony", importlib.machinery.SourceFileLoader("ony", "onylith")); ony = importlib.util.module_from_spec(o); sys.dont_write_bytecode = True; o.loader.exec_module(ony)
# the screen of the server with every option (31 Dec 2026: --network stopped with a page of code right after loading, from 1.1.0 to 1.3.0)
import contextlib, io, pathlib, tempfile, types
def screen(**k):
    d = pathlib.Path(tempfile.mkdtemp()); (d / "log").write_text(""); left = [1]; out = io.StringIO()
    def poll(): left[0] -= 1; return None if left[0] >= 0 else 0
    was = {n: getattr(ony, n) for n in ("Server", "pick", "secret", "context", "LOGS", "time")}; ony.time = types.SimpleNamespace(**{**vars(time), "sleep": lambda s: None}); ony.LOGS = d / "logs"; ony.LOGS.mkdir(); ony.pick = lambda n: d; ony.context = lambda d: 4096; ony.secret = lambda: "sk-own-test"
    ony.Server = lambda *a, **b: types.SimpleNamespace(d=d, log=d / "log", slow="", p=types.SimpleNamespace(poll=poll, pid=os.getpid(), returncode=0), memory=lambda: 1.0, stop=lambda: None)
    try:
        with contextlib.redirect_stdout(out): ony.serve(None, 8099, **k)
    except SystemExit: pass
    except Exception as e: return f"{type(e).__name__}: {e}"
    finally: [setattr(ony, n, f) for n, f in was.items()]
    return out.getvalue()
for k, w in (({}, ":8099/v1"), ({"stats": True}, "/stats"), ({"agents": True}, "host.docker.internal:8099"), ({"net": True}, "network-key"), ({"net": True, "stats": True, "book": False}, "network-key")): o = screen(**k); ok(f"the screen of the server {k or ''}", w in o and "Error" not in o and "sk-own-test" not in o, o)
def words(*a):
    try: return ony.where(a)
    except SystemExit as e: return str(e.code)
for a, w in {("qwen4",): ("qwen4", 8080), (): (None, 8080), ("qwen4", "8124"): ("qwen4", 8124), ("8124",): (None, 8124), ("26",): ("26", 8080), ("26", "8081"): ("26", 8081), ("qwen4", "--port", "8124"): ("qwen4", 8124), ("--port=8124", "qwen4"): ("qwen4", 8124)}.items(): ok(f"server {' '.join(a)}", words(*a) == w, words(*a))
for a in (("qwen4", "--prot", "8124"), ("qwen4", "--port"), ("qwen4", "--port", "x"), ("qwen4", "70000"), ("qwen4", "0"), ("qwen4", "80x"), ("--ctx", "9")): w = words(*a); ok(f"server {' '.join(a)}: refused in words", isinstance(w, str) and "Use: ./onylith server" in w, w)
# long runs must not take quadratic time, and digits still go in threes from the right
for n, c in {"Mistral 5": ["bin/texttool6", "tok", "models/own/tokenizer-mistral5.bin"], "Gemma": ["bin/texttool", "tok", "models/own/tokenizer.bin"], "Ornith": ["bin/texttool", "tok", "models/own/tokenizer-qwen.bin"], "MiniCPM5": ["bin/texttool5", "tok", "models/own/tokenizer-minicpm5.bin"]}.items():
    for name, s in (("digits", "7"), ("blanks", " "), ("letters", "a"), ("new lines", "\n"), ("dots", ".")): i, t = tool(c, s * 300_000); ok(f"300 KB of {name}, {n}", len(i[0]) > 0 and t < 5, f"{t:.1f} s")
c = ["bin/texttool6", "tok", "models/own/tokenizer-mistral5.bin"]; r = random.Random(5); D = ["".join(r.choice("0123456789٣४") for _ in range(r.randrange(1, 40))) for _ in range(300)]; both = tool(c, *D)[0]
def threes(s): h = (len(s) - 1) % 3 + 1; return [s[:h]] + [s[i:i + 3] for i in range(h, len(s), 3)]
parts = tool(c, *[p for d in D for p in threes(d)])[0]; k = 0; good = True
for d, i in zip(D, both): n = len(threes(d)); good &= sum(parts[k:k + n], []) == i; k += n
ok("digits in threes from the right", good)
# the launcher: a stop while the engine loads leaves nothing behind
if glob.glob("models/own/ornith*/*.bin"):
    p = subprocess.Popen([sys.executable, "onylith", "server", "ornith", "18911"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL); kids = lambda: subprocess.run(["pgrep", "-f", "serve.*--port 18911"], capture_output=True, text=True).stdout.split()
    for _ in range(100):
        if kids(): break
        time.sleep(.02)
    had = kids(); p.send_signal(signal.SIGKILL); p.wait(); time.sleep(1.5); ok("launcher killed while loading: the engine goes too", had and not kids(), (had, kids())); [os.kill(int(x), 9) for x in kids()]
else: print("--    launcher killed while loading: skipped, needs the model ornith")
print("WRONG" if bad else "OK"); sys.exit(bool(bad))
