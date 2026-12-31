# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""A client that leaves while its prompt is read must not leave the engine busy: test_cancel.py MODEL_DIR   (found by reading, 2026-12-25: the CPU share's threads kept spinning)"""
import http.client, json, os, subprocess, sys, time
from pathlib import Path
R = Path(__file__).parent.parent; port = 18377
p = subprocess.Popen([R / "bin/engine", "serve", "--model", sys.argv[1], "--port", str(port), "--ctx", "8192", "--store", R / ".cache/test-cancel", "--store-gb", "1"], cwd=R, env=dict(os.environ, ENGINE_LEAN="0"), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
def used():
    s = subprocess.run(["ps", "-o", "time=", "-p", str(p.pid)], capture_output=True, text=True).stdout.strip().replace(",", ".").split(":"); return float(s[-1]) + 60 * float(s[-2])
def ask(text, n=8, leave=None):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=60); c.request("POST", "/v1/chat/completions", json.dumps({"messages": [{"role": "user", "content": text}], "max_tokens": n, "temperature": 0, "chat_template_kwargs": {"enable_thinking": False}}), {"Content-Type": "application/json"})
    if leave: time.sleep(leave); c.close(); return
    return json.loads(c.getresponse().read())["choices"][0]["message"]["content"]
try:
    for l in p.stdout:
        if "ready on" in l: break
    long = " ".join(f"Item {i} costs {i * 7 % 93} euros." for i in range(250)); first = ask("Name three colours.", 24); ask(long, leave=1.5); time.sleep(4); a = used(); time.sleep(3); b = used() - a; print(f"CPU time in 3 s after leaving: {b:.2f} s")
    again = ask("Name three colours.", 24); print(repr(first)); ok = b < 0.3 and first == again; print("OK" if ok else "WRONG"); sys.exit(not ok)
finally: p.terminate(); p.wait()
