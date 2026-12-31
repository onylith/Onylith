# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""A new conversation with the same system prompt must not read it again, and must get the same answer as without the saved copy: test_head.py MODEL_DIR"""
import http.client, json, os, shutil, subprocess, sys, time
from pathlib import Path
R = Path(__file__).parent.parent; port = 18378; D = R / ".cache/test-head"
SYS = "You are the assistant of a hardware shop. Price list: " + " ".join(f"Article {i} costs {i * 37 % 91 + 1} euros." for i in range(120)); Q = ["What does article 17 cost? Answer in one sentence.", "Which article number comes after article 80, and what does it cost?", "Write one line of advice about article 5."]
def run(questions, fresh):
    if fresh: shutil.rmtree(D, ignore_errors=True)
    p = subprocess.Popen([R / "bin/engine", "serve", "--model", sys.argv[1], "--port", str(port), "--ctx", "8192", "--store", D, "--store-gb", "2"], cwd=R, env=dict(os.environ, ENGINE_LEAN="0"), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True); out = []
    try:
        for l in p.stdout:
            if "ready on" in l: break
        for q in questions:
            c = http.client.HTTPConnection("127.0.0.1", port, timeout=120); t = time.time(); c.request("POST", "/v1/chat/completions", json.dumps({"messages": [{"role": "system", "content": SYS}, {"role": "user", "content": q}], "max_tokens": 40, "temperature": 0, "chat_template_kwargs": {"enable_thinking": False}}), {"Content-Type": "application/json"})
            a = json.loads(c.getresponse().read()); u = a["usage"]; out.append((a["choices"][0]["message"]["content"], u["prompt_tokens"], u["prompt_tokens_details"]["cached_tokens"], time.time() - t)); time.sleep(0.5)
    finally: p.terminate(); p.wait()
    return out
bad = 0; alone = [run([q], True)[0] for q in Q[1:]]; both = run(Q, True); again = run(Q[:1], False)      # again: after a restart
for name, a, b in (("second question", alone[0], both[1]), ("third question", alone[1], both[2]), ("after a restart", both[0], again[0])):
    ok = a[0] == b[0] and b[2] > 0.9 * b[1] - 40; bad += not ok; print(f"{'ok   ' if ok else 'WRONG'} {name}: {b[2]} of {b[1]} tokens reused, {a[3]:.2f} -> {b[3]:.2f} s, {'same answer' if a[0] == b[0] else 'OTHER ANSWER'}")
shutil.rmtree(D, ignore_errors=True); print("WRONG" if bad else "OK"); sys.exit(bad)
