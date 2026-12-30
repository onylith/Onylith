# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Turns Google's tokenizer.json into one small binary file the engine can load quickly.  make_tokenizer.py TOKENIZER.json OUT.bin
Layout (u32 little endian): magic, tokens, merges, specials | tokens+1 offsets | merges x (left, right, new) in rank order | special ids | the token texts."""
import json, struct, sys
import numpy as np
t = json.load(open(sys.argv[1])); m = t["model"]; assert m["type"] == "BPE" and m["byte_fallback"] and t["normalizer"] == {"type": "Replace", "pattern": {"String": " "}, "content": "\u2581"}
v = m["vocab"]; n = max(max(v.values()), max(a["id"] for a in t["added_tokens"])) + 1; s = [b""] * n
for k, i in v.items(): s[i] = k.encode()
for a in t["added_tokens"]: assert a["special"] and not (a["single_word"] or a["lstrip"] or a["rstrip"] or a["normalized"]); s[a["id"]] = a["content"].encode()
M = np.array([(v[a], v[b], v[a + b]) for a, b in m["merges"]], np.uint32); off = np.cumsum([0] + [len(x) for x in s], dtype=np.uint32); sp = [a["id"] for a in t["added_tokens"]]
with open(sys.argv[2], "wb") as f: f.write(struct.pack("<4I", 0x314B4F54, n, len(M), len(sp))); f.write(off.tobytes()); f.write(M.tobytes()); f.write(np.array(sp, np.uint32).tobytes()); f.write(b"".join(s))
print(n, "tokens", len(M), "merges", len(sp), "specials")
