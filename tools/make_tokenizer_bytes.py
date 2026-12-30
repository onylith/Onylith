# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Turns a byte-level tokenizer.json (Qwen family, MiniCPM5) into our binary form.  make_tokenizer_bytes.py TOKENIZER.json OUT.bin
Layout (u32 little endian): magic TOK2, tokens, merges, added tokens, ranges, joined characters | tokens+1 offsets | merges x (left, right, new) | added ids | added: hidden or not | ranges x (first character, class + 256 * joining order) | joined x (character, first part, second part + 2^31 when the parts join back) | texts as raw bytes.
The magic says how text is cut and joined: TOK2 composed first (NFC); TOK3 not composed, words that are a token taken whole; TOK4 not composed, digits in threes, a mark is no letter, control tokens may start with something else than <.
The class of every character comes from the reference library itself, so both sides split text alike whatever Unicode version they know."""
import json, struct, sys, unicodedata
import numpy as np
from tokenizers import Regex, normalizers
t = json.load(open(sys.argv[1])); m = t["model"]; pre = t["pre_tokenizer"]["pretokenizers"]
SPLIT = r"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?[\p{L}\p{M}]+|\p{N}| ?[^\s\p{L}\p{M}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+"
THREES = r"\p{N}{1,3}"; SPLIT4 = r"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}+| ?[^\s\p{L}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+"
raw = t["normalizer"] is None and m["ignore_merges"]      # TOK3: text is not composed, and a word that is a token is taken whole
four = pre[0]["pattern"].get("Regex") == THREES      # TOK4: digits are cut out in threes before anything else
if four: assert t["normalizer"] is None and not m["ignore_merges"] and len(pre) == 3 and all(p["type"] == "Split" and p["behavior"] == "Isolated" and not p["invert"] for p in pre[:2]) and pre[1]["pattern"]["Regex"] == SPLIT4 and pre[2]["type"] == "ByteLevel" and not pre[2]["add_prefix_space"] and not pre[2]["use_regex"] and m["type"] == "BPE" and not m["byte_fallback"], "the engine knows only this way of splitting"
assert raw or not m["ignore_merges"]; assert four or m["type"] == "BPE" and not m["byte_fallback"] and (raw or t["normalizer"] == {"type": "NFC"}) and pre[0]["pattern"]["Regex"] == SPLIT and pre[1]["type"] == "ByteLevel" and not pre[1]["add_prefix_space"], "the engine knows only this way of splitting"
vis = [*range(33, 127), *range(161, 173), *range(174, 256)]; back = {chr(c): c for c in vis}; back.update({chr(256 + i): c for i, c in enumerate(c for c in range(256) if c not in vis)})
v = m["vocab"]; add = t["added_tokens"]; n = max(max(v.values()), max(a["id"] for a in add)) + 1; s = [b""] * n
for k, i in v.items(): s[i] = bytes(back[c] for c in k)
for a in add: assert not (a["single_word"] or a["lstrip"] or a["rstrip"] or (a["normalized"] and not four)) and (four or a["content"][0] == "<"); s[a["id"]] = a["content"].encode()
# The reference looks for the added tokens marked "normalized" after the others; without a normalizer that is the same as one search as long as no text can hold parts of both.
one, two = ([a["content"] for a in add if a["normalized"] == k] for k in (False, True)); assert not any(x in y or y in x or any(x.endswith(y[:k]) or y.endswith(x[:k]) for k in range(1, min(len(x), len(y)))) for x in one for y in two)
# TOK4 hides only control tokens from the reader: this family also marks ordinary markup (<param, </function>, /think) as special, and hiding that would make holes in a text about it.
hide = [int(a["special"] and (a["content"].startswith("<|") or a["content"] in ("<s>", "</s>", "<unk>"))) if four else a["special"] for a in add]
pairs = [x.split(" ") if isinstance(x, str) else x for x in m["merges"]]; M = np.array([(v[a], v[b], v[a + b]) for a, b in pairs], np.uint32); off = np.cumsum([0] + [len(x) for x in s], dtype=np.uint32)
R = [(k, normalizers.Replace(Regex(p), "")) for k, p in ((1, r"\p{L}"), (2, r"\p{M}"), (3, r"\p{N}"), (4, r"\s"))]; ranges, last = [], -1
N, F = normalizers.NFC(), normalizers.NFD(); order = [0] * 0x110000; joined = []      # how accents join; checked with the reference per character, as it may know an older Unicode than Python
for c in range(0 if four else 0x110000):
    if 0xD800 <= c < 0xE000 or 0xAC00 <= c < 0xD7A4: continue
    x = chr(c); k = unicodedata.combining(x); d = unicodedata.decomposition(x)
    if k and (N.normalize_str(x + "\u0334") == "\u0334" + x if k > 1 else N.normalize_str("\u0301" + x) == x + "\u0301"): order[c] = k
    if d and d[0] != "<" and F.normalize_str(x) != x: q = [int(y, 16) for y in d.split()] + [0]; joined.append((c, q[0], q[1] | (1 << 31 if N.normalize_str(chr(q[0]) + chr(q[1])) == x else 0)))
for c in range(0x110000):
    k = 0 if 0xD800 <= c < 0xE000 else next((k for k, r in R if r.normalize_str(chr(c)) == ""), 0) + 256 * order[c]
    if k != last: ranges.append((c, k)); last = k
with open(sys.argv[2], "wb") as f:
    f.write(struct.pack("<6I", 0x344B4F54 if four else 0x334B4F54 if raw else 0x324B4F54, n, len(M), len(add), len(ranges), len(joined))); f.write(off.tobytes()); f.write(M.tobytes()); f.write(np.array([a["id"] for a in add], np.uint32).tobytes()); f.write(np.array(hide, np.uint32).tobytes()); f.write(np.array(ranges, np.uint32).tobytes()); f.write(np.array(joined, np.uint32).tobytes()); f.write(b"".join(s))
print(n, "tokens", len(M), "merges", len(add), "added", len(ranges), "ranges", len(joined), "joined")
