# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Mistral's tekken.json into our binary form (TOK5; layout: see make_tokenizer_bytes.py; no merges, a piece joins when the joined bytes are a token).  make_tokenizer_tekken.py TEKKEN.json OUT.bin
Added are the control tokens that have a name; the engine hides all 1,000 numbers below the words from the reader."""
import base64, json, struct, sys
import numpy as np, regex
j = json.load(open(sys.argv[1])); c = j["config"]; B = c["default_num_special_tokens"]; n = c["default_vocab_size"]
assert c["pattern"] == r"[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]*[\p{Ll}\p{Lm}\p{Lo}\p{M}]+|[^\r\n\p{L}\p{N}]?[\p{Lu}\p{Lt}\p{Lm}\p{Lo}\p{M}]+[\p{Ll}\p{Lm}\p{Lo}\p{M}]*|\p{N}{1,3}(?=(?:\p{N}{3})*(?!\p{N}))|\p{N}{1,2}| ?[^\s\p{L}\p{N}]+[\r\n/]*|\s*[\r\n]+|\s+(?!\S)|\s+", "the engine knows only this way of splitting"
s = [b""] * B + [base64.b64decode(v["token_bytes"]) for v in j["vocab"][:n - B]]; assert len(s) == n and len(set(s[B:])) == n - B and all(bytes([i]) in set(s[B:B + 256]) for i in range(256)) and all(v["rank"] == i for i, v in enumerate(j["vocab"]))
names = {t["rank"]: t["token_str"] for t in j["special_tokens"]}; add = [i for i, t in names.items() if not t.startswith("<SPECIAL")]; assert all(names[i][0] in "<[" for i in add)
for i, t in names.items(): s[i] = t.encode()
sp = add; off = np.cumsum([0] + [len(x) for x in s], dtype=np.uint32); R = [(k, regex.compile(p)) for k, p in ((1, r"\p{Ll}"), (2, r"[\p{Lm}\p{Lo}]"), (5, r"[\p{Lu}\p{Lt}]"), (6, r"\p{M}"), (3, r"\p{N}"), (4, r"\s"))]; ranges, last = [], -1
for x in range(0x110000):
    k = 0 if 0xD800 <= x < 0xE000 else next((k for k, r in R if r.match(chr(x))), 0)
    if k != last: ranges.append((x, k)); last = k
with open(sys.argv[2], "wb") as f: f.write(struct.pack("<6I", 0x354B4F54, n, 0, len(sp), len(ranges), 0)); f.write(off.tobytes()); f.write(np.array(sp, np.uint32).tobytes()); f.write(np.ones(len(sp), np.uint32).tobytes()); f.write(np.array(ranges, np.uint32).tobytes()); f.write(b"".join(s))
print(n, "tokens", len(add), "with a name", len(ranges), "ranges")
