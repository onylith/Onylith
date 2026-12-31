# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""What agent harnesses (ARTEX, OpenCode and the like) need from the server: several requests at once, signs of life, clear errors, forced tool calls.   test_agents.py MODEL_DIR"""
import http.client, json, os, shutil, socket, subprocess, sys, threading, time
R = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); os.chdir(R); s = socket.socket(); s.bind(("127.0.0.1", 0)); PORT = s.getsockname()[1]; s.close(); ST = ".cache/test-agents"; shutil.rmtree(ST, ignore_errors=True); bad = 0
def ok(n, c, info=""):
    global bad; bad += not c; print(("ok    " if c else "WRONG ") + n, "" if c else str(info)[:600], flush=True)
p = subprocess.Popen(["bin/engine", "serve", "--model", sys.argv[1], "--port", str(PORT), "--ctx", "8192", "--store", ST, "--store-gb", "1"], stdout=open(".cache/test-agents.txt", "w"), stderr=subprocess.STDOUT, env=dict(os.environ, ENGINE_LEAN="0", ENGINE_HOSTS="host.docker.internal", ENGINE_BEAT="0.5"))
for _ in range(600):
    try: c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=2); c.request("GET", "/health"); c.getresponse().read(); break
    except OSError: time.sleep(.1); assert p.poll() is None, "server stopped"
def req(body, hdr={}, path="/v1/chat/completions"):
    c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=300); c.request("POST" if body else "GET", path, json.dumps(body) if body else None, dict({"Content-Type": "application/json"}, **hdr)); r = c.getresponse(); return r.status, dict(r.getheaders()), r.read().decode()
U = lambda t, **k: dict({"messages": [{"role": "user", "content": t}], "temperature": 0, "max_tokens": 24, "chat_template_kwargs": {"enable_thinking": False}}, **k); text = lambda b: json.loads(b)["choices"][0]["message"]["content"]
T = [{"type": "function", "function": {"name": n, "description": d, "parameters": {"type": "object", "properties": {k: {"type": "string"}}, "required": [k]}}} for n, d, k in (("read_file", "Read a file", "path"), ("search", "Search the web", "query"))]
try:
    st, _, b = req(None, path="/v1/models"); ok("the list of models tells the context", json.loads(b)["data"][0].get("context_length") == 8192, b)
    ok("name for containers allowed", req(None, {"Host": f"host.docker.internal:{PORT}"}, "/v1/models")[0] == 200); ok("other names still refused", req(None, {"Host": "evil.example"}, "/v1/models")[0] == 403); ok("web pages under that name refused", req(None, {"Host": f"host.docker.internal:{PORT}", "Origin": "http://host.docker.internal"}, "/v1/models")[0] == 403)
    st, _, b = req(U("word " * 9000)); e = json.loads(b)["error"]; ok("too long: words and code that agents know", st == 400 and e["code"] == "context_length_exceeded" and "maximum context length is 8192" in e["message"], b)
    Q = [f"What is {a} plus {a + 3}? Answer with the number only." for a in range(11, 17)]; alone = [text(req(U(q))[2]) for q in Q]; done, got = [], {}
    def one(i): got[i] = req(U(Q[i])); done.append(i)
    slow = threading.Thread(target=req, args=(U("Write a long story about a lighthouse.", max_tokens=150),)); slow.start(); time.sleep(.5); W = [threading.Thread(target=one, args=(i,)) for i in range(6)]
    for w in W: w.start(); time.sleep(.08)
    for w in W: w.join()
    slow.join(); ok("six at once: the same answers as alone", [text(got[i][2]) for i in range(6)] == alone and [str(2 * a + 3) in x for a, x in zip(range(11, 17), alone)] == [True] * 6, (alone, got)); ok("answered in order of arrival", done == list(range(6)), done)
    # signs of life while waiting
    slow = threading.Thread(target=req, args=(U("Write a long story about a mountain.", max_tokens=400),)); slow.start(); time.sleep(.5); t0 = time.time(); r1, r2 = {}, {}
    def raw(body, r):
        c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=300); c.request("POST", "/v1/chat/completions", json.dumps(body), {"Content-Type": "application/json"}); x = c.getresponse(); r["head"] = time.time() - t0; r["body"] = x.read().decode(); r["end"] = time.time() - t0
    A = [threading.Thread(target=raw, args=(U(Q[0], stream=True), r1)), threading.Thread(target=raw, args=(U(Q[1]), r2))]; [x.start() for x in A]
    gone = socket.create_connection(("127.0.0.1", PORT)); g = json.dumps(U("Write a book.", max_tokens=2000)).encode(); gone.sendall(b"POST /v1/chat/completions HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: %d\r\n\r\n" % len(g) + g); time.sleep(.6); gone.close(); [x.join() for x in A]; slow.join()
    ok("a waiting stream gets comments", r1["head"] < 2 and r1["body"].count(": still busy") >= 2 and "[DONE]" in r1["body"], r1); ok("a waiting plain answer stays valid JSON", r2["head"] < 5 and r2["body"][0] == " " and text(r2["body"]) == alone[1], r2)
    t1 = time.time(); a = text(req(U(Q[2]))[2]); ok("who leaves the line does not hold it up", a == alone[2] and time.time() - t1 < 8, time.time() - t1)
    # a full line
    slow = threading.Thread(target=req, args=(U("Write a long story about the sea.", max_tokens=300),)); slow.start(); time.sleep(.5); res = []; F = [threading.Thread(target=lambda: res.append(req(U("Say yes.", max_tokens=2)))) for _ in range(40)]
    for x in F: x.start(); time.sleep(.01)
    for x in F: x.join()
    slow.join(); n = [x[0] for x in res]; full = [x for x in res if x[0] == 503]; ok("a full line: clear refusal, the rest answered", n.count(200) == 32 and len(full) == 8 and all(x[1].get("Retry-After") for x in full), n)
    # tool_choice
    f = lambda b: json.loads(b)["choices"][0]; st, _, b = req(U("Good morning!", tools=T, tool_choice="required", max_tokens=120)); ok("tool_choice required", st == 200 and f(b)["finish_reason"] == "tool_calls" and f(b)["message"]["tool_calls"][0]["function"]["name"] in ("read_file", "search"), b)
    st, _, b = req(U("What does notes.txt say?", tools=T, tool_choice={"type": "function", "function": {"name": "search"}}, max_tokens=120)); m = f(b)["message"].get("tool_calls") or [{}]; ok("tool_choice with a name", st == 200 and m[0].get("function", {}).get("name") == "search" and "query" in json.loads(m[0]["function"]["arguments"]), b)
    H = {"temperature": 0, "max_tokens": 150, "chat_template_kwargs": {"enable_thinking": True}, "messages": [{"role": "system", "content": "You are careful. " + " ".join(f"Rule {i}: check item {i} twice." for i in range(150))}, {"role": "user", "content": "What does notes.txt say?"}], "tools": T}; req(H); st, _, b = req(dict(H, tool_choice="required")); j = json.loads(b); ok("forced call while thinking is on: a call, and the prompt is not read again", st == 200 and f(b)["finish_reason"] == "tool_calls" and j["usage"]["prompt_tokens_details"]["cached_tokens"] > 1000, b)
    M = H["messages"] + [{"role": "assistant", "content": "", "tool_calls": [{"id": "a1", "type": "function", "function": {"name": "read_file", "arguments": "{\"path\": \"notes.txt\"}"}}]}, {"role": "tool", "tool_call_id": "a1", "content": "See also plan.txt."}]; st, _, b = req(dict(H, messages=M, tool_choice={"type": "function", "function": {"name": "read_file"}})); c = (f(b)["message"].get("tool_calls") or [{}])[0].get("function", {}); ok("forced call after a tool result, thinking on", c.get("name") == "read_file" and "path" in json.loads(c.get("arguments", "{}")), b)
    ok("tool_choice with an unknown name", req(U("Hi", tools=T, tool_choice={"type": "function", "function": {"name": "nope"}}))[0] == 400); ok("tool_choice required without tools", req(U("Hi", tool_choice="required"))[0] == 400)
    ok("after all this: still the same answer", text(req(U(Q[0]))[2]) == alone[0])
finally: p.terminate(); p.wait(); shutil.rmtree(ST, ignore_errors=True)
print("WRONG" if bad else "OK"); sys.exit(bool(bad))
