# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Reads the logbook of the engine (src/journal.h) and tells where time went and what went wrong.   logs.py [FOLDER] [--days N] [--show ID | --json]
Texts on the screen are for the user. Standard library only; it changes nothing."""
import collections, json, pathlib, re, statistics, sys, time
def calls(x):
    """The calls in a message; programs can send anything, also things that are not a message."""
    c = x.get("tool_calls") if isinstance(x, dict) else None; return [k["function"] for k in c if isinstance(k, dict) and isinstance(k.get("function"), dict)] if isinstance(c, list) else []
def load(folder, days=None):
    since = time.time() - days * 86400 if days else 0; reqs, texts, other = [], {}, collections.Counter(); bad = 0; starts = set(); ready = []; begun = {}; known = set(); early = {}
    for f in sorted(pathlib.Path(folder).glob("agent-*.jsonl")):
        if f.stat().st_mtime < since: continue
        run = f.name.split("-")[-2]
        for l in open(f, encoding="utf-8", errors="replace"):
            try: j = json.loads(l)
            except ValueError: bad += 1; continue      # the last line, when the Mac or the engine stopped in the middle of it
            k = j.get("kind")
            if k in ("message", "tools"): texts[k + j["n"]] = j["v"]
            elif k == "request" and j["at"] < since and "saved_gb" in j: early[run] = (j["saved_gb"], j.get("shared_gb", 0))      # what this start of the engine had written before the chosen days
            elif k == "request" and j["at"] >= since: j["run"] = run; reqs.append(j); known.add(j.get("id"))
            elif k == "refused" and j["at"] >= since: other[(j["code"], j["from"])] += int(j.get("times", 1))
            elif k == "start": starts.add((run, f.name[6:14]))
            elif k == "begun" and j["at"] >= since: begun[j["id"]] = j
            elif k == "prepared": ready.append(j)
    reqs.sort(key=lambda r: r["at"]); [r.__setitem__("before_gb", early.get(r["run"], (0, 0))) for r in reqs]; return reqs, texts, other, bad, len({r for r, _ in starts}), ready, [j for i, j in begun.items() if i not in known]
def conversations(reqs):
    """Gives each request the conversation it belongs to: it goes on where an earlier request of the same list of messages stopped."""
    known = {}; n = 0
    for r in reqs:
        m = tuple(r.get("messages", [])); r["conv"] = None; r["last"] = None
        for k in range(len(m), 0, -1):
            if (r["run"], m[:k]) in known: r["last"] = known[r["run"], m[:k]]; r["conv"] = r["last"]["conv"]; break
        if r["conv"] is None: n += 1; r["conv"] = n
        if m and "out" in r: known[r["run"], m] = r
    return n
def num(x, n=1): return f"{x:,.{n}f}"
def mid(v): return statistics.median(v) if v else 0
def high(v): v = sorted(v); return v[min(len(v) - 1, int(len(v) * .95))] if v else 0
def report(folder, days=None):
    R, T, refused, bad, starts, ready, lost_ = load(folder, days); out = {}; P = print; tips = []; add = lambda key, text: (tips.append(text), out.__setitem__(key, text))
    def visitors():
        for (c, who), n in refused.most_common(5): add(f"refused{c}{who}", f"refused {n}x with code {c}, from {who}" + (" (no key or a wrong one)" if c == 401 else ""))
        if bad: add("bad", f"{bad} unreadable lines in the log")
        for j in lost_[:5]: add("stopped" + j["id"], f"Request {j['id']} ({j['prompt']} tokens) was never finished: the engine stopped or is still working on it")
    if not R: visitors(); P(f"There are no requests in {folder} yet."); [P("  - " + x) for x in tips]; return out
    N = conversations(R); done = [r for r in R if "out" in r]; ends = collections.Counter(r.get("end", "?") for r in R); S = lambda k, L=done: sum(r.get(k, 0) for r in L); names = {"stop": "simply done", "tool_calls": "asked for a tool", "length": "cut off at the length", "left": "program hung up", "error": "refused or error"}
    t = lambda x: time.strftime("%d %b %H:%M", time.localtime(x)); P(f"LOG  {t(R[0]['at'])} to {t(R[-1]['at'])}   {len(R)} requests in {N} chats, started {starts}x\n"); P("How they ended:  " + ", ".join(f"{names.get(k, k)} {v}" for k, v in ends.most_common()))
    if done:
        w, rd, wr = S("waited_s"), S("read_s"), S("write_s"); busy = rd + wr or 1; new = S("prompt") - S("kept"); P(f"\nWhere the time goes   ({num(busy / 60)} minutes of computing in all)\n  reading    {num(100 * rd / busy, 0):>4}%   {num(new, 0)} new tokens, {num(new / rd if rd else 0, 0)} per second\n  writing    {num(100 * wr / busy, 0):>4}%   {num(S('out'), 0)} tokens, {num(S('out') / wr if wr else 0)} per second; {num(100 * S('accepted') / max(1, S('drafted')), 0)}% of the guesses right")
        P(f"  remembered {num(100 * S('kept') / max(1, S('prompt')), 0):>4}%   of all question text did not have to be read again")
        idle = S("read_s", [r for r in R if "out" not in r]); prep = sum(j.get("seconds", 0) for j in ready)
        if idle: P(f"  read for nothing: {num(idle)} s, for programs that hung up")
        if prep: P(f"  preparation between the questions: {num(prep)} s (stops as soon as someone is waiting)")
        top = {}
        for r in R:
            if "saved_gb" in r: top[r["run"]] = max(top.get(r["run"], (0, 0)), (r["saved_gb"] - r["before_gb"][0], r["shared_gb"] - r["before_gb"][1]))      # each start of the engine counts from zero
        if top: a, b = (sum(x[i] for x in top.values()) for i in (0, 1)); P(f"  written to the SSD to remember text: {num(a)} GB ({num(b)} GB more was already there)")
        if S("experts"): P(f"  from the SSD {num(100 * (S('missed') + S('early')) / S('experts'))}% of the experts, {num(S('ssd_s'))} s of reading from it while writing")
        P(f"\n{'':<24}{'median':>9}{'95%':>9}{'highest':>9}")
        for k, n in (("waited_s", "waiting for a turn (s)"), ("read_s", "reading (s)"), ("write_s", "writing (s)"), ("prompt", "question (tokens)"), ("out", "answer (tokens)"), ("before_me", "waiting ahead of it")): v = [r.get(k, 0) for r in done]; d = 1 if k.endswith("_s") else 0; P(f"{n:<24}{num(mid(v), d):>9}{num(high(v), d):>9}{num(max(v), d):>9}")
        P(f"{'memory (GB)':<24}{num(mid([r['memory_gb'] for r in done])):>9}{'':>9}{num(max(r['memory_gb'] for r in done)):>9}   highest swap {num(max(r['swap_gb'] for r in done))} GB" + ("   THE MAC GOT TOO HOT" if max(r["thermal"] for r in done) > 1 else ""))
    waste = [(max(0, r["last"]["prompt"] - r["kept"]), r) for r in done if r["last"] and r["last"]["prompt"] - r["kept"] > 256]; lost = sum(x for x, _ in waste)
    if waste: add("reread", f"{num(lost, 0)} tokens were read again that had already been read before ({len(waste)}x in all). Examples: " + ", ".join(r["id"] for _, r in sorted(waste, key=lambda x: -x[0])[:3]))
    first = [r["messages"][0] for r in done if r.get("messages") and (lambda x: isinstance(x, dict) and x.get("role") in ("system", "developer"))(T.get("message" + r["messages"][0]))]; one = collections.Counter(first)
    if len(first) >= 10 and len(one) > len(first) / 2: add("head", f"The first message is different almost every time ({len(one)} kinds in {len(first)} requests). Then there is little to remember; check whether it contains a time or a number.")
    broken = [r for r in done if r.get("broken_calls")]; cut = [r for r in done if r.get("cut_in_call")]
    if broken: add("broken", f"{len(broken)} answers with a call that the engine could not parse: " + ", ".join(r["id"] for r in broken[:5]))
    if cut: add("cut", f"{len(cut)}x a call was cut off because the maximum number of tokens was used up: " + ", ".join(r["id"] for r in cut[:5]))
    seen = collections.defaultdict(collections.Counter)
    for r in {r["conv"]: r for r in R if r.get("messages")}.values():
        for m in r["messages"]:
            for c in calls(T.get("message" + m)): seen[r["conv"]][str(c.get("name")) + " " + json.dumps(c.get("arguments"), sort_keys=True, ensure_ascii=False)] += 1
    loops = sorted(((n, k, c) for c, x in seen.items() for k, n in x.items() if n >= 3), key=lambda x: -x[0])
    if loops: add("loops", f"{len(loops)}x an agent made exactly the same call three times or more. Most often: {loops[0][0]}x {loops[0][1][:120]}")
    err = collections.defaultdict(list); [err[r.get("code"), re.sub(r"\d+", "N", r.get("error", ""))].append(r) for r in R if r.get("end") == "error"]
    for (c, m), L in sorted(err.items(), key=lambda x: -len(x[1]))[:6]: add(f"error{c}{m[:20]}", f"{len(L)}x error {c}, for example: {L[-1].get('error', '')[:140]}")
    left = collections.Counter(r.get("stage") for r in R if r.get("end") == "left")
    if left: add("left", "Hung up during: " + ", ".join(f"{k} {v}" for k, v in left.items()))
    visitors(); P("\nWhat stands out"); [P("  - " + x) for x in tips or ["nothing special"]]
    if done:
        P(f"\nSlowest requests\n{'':2}{'time':<13}{'wait':>8}{'read':>8}{'write':>8}{'question':>9}{'new':>8}{'out':>6}  number")
        for r in sorted(done, key=lambda r: -(r["waited_s"] + r["read_s"] + r["write_s"]))[:8]: P(f"  {t(r['at']):<13}{num(r['waited_s']):>8}{num(r['read_s']):>8}{num(r['write_s']):>8}{r['prompt']:>9}{r['prompt'] - r['kept']:>8}{r['out']:>6}  {r['id']}")
        P("\nTo see a whole request: ./onylith logs --show NUMBER")
    return out
def show(folder, which):
    R, T, *_ = load(folder)
    for r in R:
        if r.get("id") == which:
            print(json.dumps({k: v for k, v in r.items() if k not in ("messages", "tools", "said", "run")}, ensure_ascii=False, indent=1))
            for m in r.get("messages", []): x = T.get("message" + m, {}); print(f"\n=== not a valid message\n{json.dumps(x, ensure_ascii=False)}") if not isinstance(x, dict) else print(f"\n=== {x.get('role', '?')}\n{x.get('content') if isinstance(x.get('content'), str) else json.dumps(x.get('content'), ensure_ascii=False)}" + (f"\n{json.dumps(x['tool_calls'], ensure_ascii=False)}" if x.get("tool_calls") else ""))
            return print(f"\n=== ANSWER, exactly as the model wrote it\n{r.get('said', '')}")
    sys.exit("This number is not in the log.")
def main(a, folder):
    days = None; which = None; js = False
    while a:
        x = a.pop(0)
        if x == "--days": days = float(a.pop(0))
        elif x == "--show": which = a.pop(0)
        elif x == "--json": js = True
        else: folder = x
    if which: show(folder, which)
    elif js: R, *_ = load(folder, days); conversations(R); [print(json.dumps({k: v for k, v in r.items() if k not in ("last", "said", "messages")}, ensure_ascii=False)) for r in R]
    else: report(folder, days)
if __name__ == "__main__": main(sys.argv[1:], pathlib.Path(__file__).resolve().parent.parent / ".cache/logs")
