# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Behaves like an agent harness: several agents with the same instructions and tools ask at the same time, each with a growing history.
harness.py [--agents 5] [--turns 4] [--tokens 120] [--model DIR] [--ctx 16384] [--out FILE] [--ref FILE] [--one]
--one: the same agents one after another (the reference). --ref: compare every reply with that file. Prints waiting, first word, reading again, total speed."""
import argparse, http.client, json, os, random, shutil, socket, statistics as S, subprocess, sys, threading, time
R = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); os.chdir(R); ap = argparse.ArgumentParser()
for n, d in dict(agents=5, turns=4, tokens=120, ctx=16384, result=900).items(): ap.add_argument("--" + n, type=int, default=d)
ap.add_argument("--model", default="models/own/qwen4-unbound"); ap.add_argument("--engine", default="bin/engine"); ap.add_argument("--out"); ap.add_argument("--ref"); ap.add_argument("--one", action="store_true"); a = ap.parse_args()
s = socket.socket(); s.bind(("127.0.0.1", 0)); PORT = s.getsockname()[1]; s.close(); ST = ".cache/harness-prompts"; shutil.rmtree(ST, ignore_errors=True)
def tool(n, d, **p): return {"type": "function", "function": {"name": n, "description": d, "parameters": {"type": "object", "properties": {k: {"type": "string", "description": v} for k, v in p.items()}, "required": list(p)}}}
TOOLS = [tool("read_file", "Read a text file of the project.", path="path of the file"), tool("search", "Search all files for a text.", text="what to look for", folder="where to look"), tool("write_note", "Write down a fact for the other agents.", title="short title", fact="the fact with its evidence"), tool("run_tests", "Run the tests of one module.", module="name of the module"), tool("finish", "End the task with a summary.", summary="what was done")]
r = random.Random(1); W = "module service request handler config value token cache layer record index worker queue result policy field client buffer window format".split()
def words(n, seed): q = random.Random(seed); return " ".join(q.choice(W) + ("." if i % 11 == 10 else "") for i in range(n))
RULES = "You are one of several agents that review a software project together. Work step by step, use one tool at a time, and write short plain sentences.\n" + "\n".join(f"Rule {i}: {words(22, i)}." for i in range(60))
TASK = ["Find out how the cache decides what to remove.", "Check how errors of the network are reported.", "Describe the format of the settings file.", "Look for functions that nobody uses.", "Explain how the queue handles two clients at once.", "Check whether the tests cover the parser.", "List what the start script does.", "Find the place where the log is written."]
p = subprocess.Popen([a.engine, "serve", "--model", a.model, "--port", str(PORT), "--ctx", str(a.ctx), "--store", ST, "--store-gb", "4"], stdout=open(".cache/harness-server.txt", "w"), stderr=subprocess.STDOUT, env={**os.environ, **({"ENGINE_LEAN": "0"} if a.ref or a.one else {})})      # comparing words: without the bonus for experts in memory; measure speed without --ref and --one
for _ in range(600):
    try: c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=2); c.request("GET", "/health"); c.getresponse().read(); break
    except OSError: time.sleep(.1); assert p.poll() is None, "server stopped"
rows, texts, errors, lock = [], {}, [], threading.Lock()
def ask(msgs):
    t0 = time.time(); c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=900); c.request("POST", "/v1/chat/completions", json.dumps({"model": "x", "messages": msgs, "tools": TOOLS, "temperature": 0, "max_tokens": a.tokens, "stream": True, "stream_options": {"include_usage": True}, "chat_template_kwargs": {"enable_thinking": False}}), {"Content-Type": "application/json"})
    x = c.getresponse(); assert x.status == 200, (x.status, x.read()[:300]); first, text, calls, use, tm = None, "", {}, None, None
    for l in x:
        if not l.startswith(b"data: ") or b"[DONE]" in l: continue
        e = json.loads(l[6:]); use = e.get("usage") or use; tm = e.get("timings") or tm
        for ch in e["choices"]:
            d = ch["delta"]
            if (d.get("content") or d.get("tool_calls")) and first is None: first = time.time() - t0
            text += d.get("content") or ""
            for q in d.get("tool_calls") or []: z = calls.setdefault(q["index"], {"id": q.get("id"), "type": "function", "function": {"name": "", "arguments": ""}}); z["function"]["name"] += q["function"].get("name") or ""; z["function"]["arguments"] += q["function"].get("arguments") or ""
    m = {"role": "assistant", "content": text or None}
    if calls: m["tool_calls"] = list(calls.values())
    return m, first, time.time() - t0, use, tm
def agent(i):
    msgs = [{"role": "system", "content": RULES}, {"role": "user", "content": f"Your task, agent {i}: {TASK[i % len(TASK)]}"}]
    for t in range(a.turns):
        try: m, first, total, use, tm = ask(msgs)
        except Exception as e:
            with lock: errors.append(f"agent {i} turn {t}: {type(e).__name__} {e}")
            return
        with lock: rows.append(dict(agent=i, turn=t, first=first, total=total, prompt=use["prompt_tokens"], again=tm["prompt_n"], disk=tm["from_disk"], read=tm["prompt_ms"], out=use["completion_tokens"], write=tm["predicted_ms"])); texts[f"{i}.{t}"] = [m["content"], [c["function"] for c in m.get("tool_calls", [])]]
        msgs.append(m); res = f"Result {i}.{t}: " + words(a.result, 1000 + i * 100 + t)
        for c in m.get("tool_calls", []): msgs.append({"role": "tool", "tool_call_id": c["id"], "content": res})
        if not m.get("tool_calls"): msgs.append({"role": "user", "content": res + "\nGo on with the next step."})
t0 = time.time(); T = [threading.Thread(target=agent, args=(i,)) for i in range(a.agents)]
for x in T:
    x.start()
    if a.one: x.join()
for x in T: x.join()
wall = time.time() - t0; p.terminate(); p.wait(); shutil.rmtree(ST, ignore_errors=True); out = sum(x["out"] for x in rows)
print(f"{len(rows)} answers in {wall:.1f} s, {out} tokens written = {out / wall:.1f} t/s overall; reading {sum(x['read'] for x in rows) / 1e3:.1f} s, writing {sum(x['write'] for x in rows) / 1e3:.1f} s, other {wall - sum(x['read'] + x['write'] for x in rows) / 1e3:.1f} s")
print(f"read again: {sum(x['again'] for x in rows)} of {sum(x['prompt'] for x in rows)} prompt tokens; from the SSD {sum(x['disk'] for x in rows)}"); L = [x["first"] or x["total"] for x in rows]
print(f"first word: median {S.median(L):.1f} s, longest {max(L):.1f}; answer: median {S.median(x['total'] for x in rows):.1f} s, longest {max(x['total'] for x in rows):.1f}; errors {len(errors)} {errors[:3]}")
if a.out: json.dump({"rows": rows, "texts": texts}, open(a.out, "w"))
if a.ref: q = json.load(open(a.ref))["texts"]; d = [k for k in q if texts.get(k) != q[k]]; print(f"replies different from the reference: {len(d)} of {len(q)} {sorted(d)[:8]}"); errors += d
sys.exit(bool(errors))
