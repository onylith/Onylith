# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""A strict little reader of the Prometheus text format 0.0.4.  parse(text) -> {name{labels}: value}; raises on anything the format forbids."""
import re
def parse(t):
    assert t.endswith("\n") and "\r" not in t, "line ends"; out, types, helps, cur, done = {}, {}, set(), None, set()
    for l in t[:-1].split("\n"):
        if l.startswith("# HELP "): n = l.split(" ", 3)[2]; assert n not in helps, "HELP twice " + n; helps.add(n); continue
        if l.startswith("# TYPE "):
            _, _, n, k = l.split(" "); assert n not in types and n in helps and k in ("counter", "gauge", "histogram"), l; types[n] = k; cur = n; continue
        m = re.fullmatch(r'([a-zA-Z_:][a-zA-Z0-9_:]*)(\{(?:[a-zA-Z_][a-zA-Z0-9_]*="(?:[^"\\\n]|\\[\\"n])*",?)*\})? (-?[0-9.e+-]+|\+Inf|NaN)', l); assert m, "not a sample: " + l
        base = re.sub(r"_(bucket|sum|count)$", "", m[1]) if types.get(cur) == "histogram" else m[1]; assert base == cur, "outside its group: " + l; key = m[1] + (m[2] or ""); assert key not in out, "twice: " + key; out[key] = float(m[3]); assert types[cur] != "counter" or (cur.endswith("_total") and out[key] >= 0), l
    for n, k in types.items():
        if k == "histogram": b = [v for x, v in out.items() if x.startswith(n + "_bucket")]; assert b == sorted(b) and b[-1] == out[n + "_count"] and n + '_bucket{le="+Inf"}' in out, "histogram " + n
    return out
if __name__ == "__main__":
    import json, sys; p = parse(open(sys.argv[1]).read()); d = json.load(open(sys.argv[2])); name = "\"><img src=x onerror=alert(1)>\n\\end"; assert d["model"]["name"] == name and "<" not in open(sys.argv[2]).read(); k = [x for x in p if x.startswith("onylith_model_info")][0]; assert '\\"><img' in k and "\\n\\\\end" in k
    assert [a["id"] for a in d["answers"]] == sorted((a["id"] for a in d["answers"]), reverse=True) and len(d["answers"]) == 20; assert d["total"]["out"] == p["onylith_written_tokens_total"]; print(len(p), "samples; both texts OK")
