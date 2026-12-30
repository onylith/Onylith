# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Our own weight files for Qwen4-35B-A3B straight from Hugging Face, without storing the 114 GB original.
  convert_qwen4.py test             a few pieces: speed and rounding error
  convert_qwen4.py run OUT_DIR      can be stopped and started again (finished pieces are listed in OUT_DIR/done.txt)
experts.bin: 40 layers x 256 experts, 4 bits (gate, up, down, then one half scale per 32 weights; the layout of Gemma's file). ngram.bin: 160 million rows of 128 numbers: 64 bytes of 4-bit codes, then 4 half scales. fixed.bin: everything else.
Left out: vision and the built-in draft layer (mtp)."""
import itertools, json, os, re, sys, threading, time
from concurrent.futures import ThreadPoolExecutor, as_completed
import numpy as np
from convert26 import Repo, Stats, q4, q8
REPO = ("nokeepai/Qwen4-35B-A3B-Unbound", "3aaa02a2a26c3e6947b9dfb32b15f5d08ade9e87")      # uncensored, Apache-2.0
P = "model.language_model."; L, E, DIM, EW, K, STRIDE = 40, 256, 2048, 512, 8, 1769472; NG = "layers.1.ple.ple_embedding.ngram_embedding.shard_%d.weight"; NS, NR, NP = 128, 1250028, 5
def experts(r, l, e):       # K experts in one read
    gu, dn, st, out = r.tensor(f"layers.{l}.mlp.experts.gate_up_proj", e, K), r.tensor(f"layers.{l}.mlp.experts.down_proj", e, K), Stats(), []
    for i in range(K):
        a, b, c = q4(gu[i][:EW], st), q4(gu[i][EW:], st), q4(dn[i], st); x = a[0] + b[0] + c[0] + a[1] + b[1] + c[1]; assert len(x) == STRIDE; out.append(x)
    return b"".join(out), st
def ngrams(r, s, p):        # part p of shard s
    a, b = NR * p // NP, NR * (p + 1) // NP; st = Stats(); c, sc = q4(r.tensor(NG % s, a, b - a), st); return np.concatenate([np.frombuffer(c, np.uint8).reshape(-1, 64), np.frombuffer(sc, np.uint8).reshape(-1, 8)], 1).tobytes(), st
def fixed(r, out):
    names = sorted(n for n in r.t if n == "lm_head.weight" or (n.startswith(P) and ".experts." not in n and "ngram_embedding" not in n)); f = open(out + "/fixed.tmp", "wb"); off, idx, rep = 0, {}, {}
    def put(b):
        nonlocal off
        pad = -off % 256; f.write(bytes(pad)); f.write(b); off += pad + len(b); return off - len(b)
    def get(n):
        file, at, size, shape, dt = r.t[n]
        if dt != "BF16": return n, 0, shape, r.read(file, at, size), b"", dt
        small = len(shape) != 2 or re.search(r"in_proj_[ab]\.|block_inject|mlp\.gate\.|shared_expert_gate", n); bits = 16 if small else 8 if re.search(r"hyper_connection|shared_expert|ple\.", n) else 4; st = Stats(); C, S = [], []; row = size // shape[0]; step = max(1, (1 << 26) // (row // 2))
        for a in range(0, shape[0], step):
            k = min(step, shape[0] - a); w = np.frombuffer(r.read(file, at + a * row, k * row), np.uint16).reshape([k] + shape[1:])
            if small: C.append(w.tobytes())
            else: x, y = (q4 if bits == 4 else q8)(w, st); C.append(x); S.append(y)
        return n, bits, shape, b"".join(C), b"".join(S), st.show() if not small else ""
    with ThreadPoolExecutor(4) as ex:
        for i in range(0, len(names), 16):
            for n, bits, shape, C, S, note in ex.map(get, names[i:i + 16]):
                k = n.removeprefix(P)
                if not bits: idx[k] = {"dtype": note, "shape": shape, "values": np.frombuffer(C, {"I64": np.int64, "I32": np.int32}[note]).tolist()} if len(C) < 4096 else {"dtype": note, "bits": 0, "shape": shape, "off": put(C)}
                elif bits == 16: idx[k] = {"bits": 16, "shape": [shape[0], shape[-1]] if len(shape) == 3 else shape, "off": put(C)}
                else: idx[k] = {"bits": bits, "shape": shape, "off": put(C), "scales": put(S)}; rep[k] = note
    f.close(); os.rename(out + "/fixed.tmp", out + "/fixed.bin"); json.dump(rep, open(out + "/report-fixed.json", "w"), indent=1); json.dump({"base": REPO, "size": off, "tensors": idx, "config": json.loads(r.small("config.json"))}, open(out + "/parts.json", "w"))
def main():
    r = Repo(REPO); t0 = time.time()
    if sys.argv[1] == "test":
        for l, e in ((0, 0), (20, 128), (39, 248)): t = time.time(); b, st = experts(r, l, e); print(f"layer {l} experts {e}+{K}: {st.show()}, {time.time() - t:.1f} s")
        for s, p in ((0, 0), (127, 4)): t = time.time(); b, st = ngrams(r, s, p); print(f"n-gram shard {s} part {p}: {st.show()}, {len(b) / 1e6:.0f} MB, {time.time() - t:.1f} s")
        return
    out = sys.argv[2]; os.makedirs(out, exist_ok=True); done = set(open(out + "/done.txt").read().split()) if os.path.exists(out + "/done.txt") else set(); log = open(out + "/done.txt", "a"); fe, fn = (os.open(out + n, os.O_RDWR | os.O_CREAT, 0o644) for n in ("/experts.bin", "/ngram.bin")); lock = threading.Lock()
    if not os.path.exists(out + "/parts.json"): fixed(r, out); print(f"fixed part ready, {time.time() - t0:.0f} s", flush=True)
    jobs = [f"e{l}.{e}" for l in range(L) for e in range(0, E, K)] + [f"n{s}.{p}" for s in range(NS) for p in range(NP)]; todo = [j for j in jobs if j not in done]
    def work(j):
        x, y = map(int, j[1:].split(".")); b, st = experts(r, x, y) if j[0] == "e" else ngrams(r, x, y); at = (x * E + y) * STRIDE if j[0] == "e" else (x * NR + NR * y // NP) * 72
        fd = fe if j[0] == "e" else fn; n = 0
        while n < len(b): n += os.pwrite(fd, b[n:], at + n)
        return j, st.err2, st.sum2
    err = {"e": [0, 0], "n": [0, 0]}
    with ThreadPoolExecutor(6) as ex:
        it = iter(todo); run = {ex.submit(work, j) for j in itertools.islice(it, 12)}; k = 0      # not zip(it, range(12)): that swallows a 13th piece
        while run:
            f = next(as_completed(run)); run.discard(f); j, a, b = f.result(); err[j[0]][0] += a; err[j[0]][1] += b; k += 1; log.write(j + "\n"); log.flush(); n = next(it, None)
            if n: run.add(ex.submit(work, n))
            if k % 100 == 0: print(f"{k}/{len(todo)} pieces, {time.time() - t0:.0f} s", flush=True)
    os.fsync(fe); os.fsync(fn); log.close(); assert set(open(out + "/done.txt").read().split()) == set(jobs), "pieces are missing"; assert os.fstat(fe).st_size == L * E * STRIDE and os.fstat(fn).st_size == NS * NR * 72; print("relative error", {k: round((a / b) ** .5, 4) for k, (a, b) in err.items() if b}); print("complete")
main()
