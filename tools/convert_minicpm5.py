# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Our own weight files for MiniCPM5 15B-A2.5B straight from Hugging Face, without storing the 30 GB original.
  convert_minicpm5.py OUT_DIR [--layers N] [--stock]      can be stopped and started again (finished pieces are listed in OUT_DIR/done.txt); --layers: only the first N, for a check
experts.bin: 27 layers x 160 experts, 4 bits (gate, up, down, then one half scale per 32 weights; the layout of Qwen4's file). fixed.bin: everything else; layer 0's dense block and the shared experts at 8 bits, the router at 16, its bias at 32."""
import json, os, re, sys, threading, time
from concurrent.futures import ThreadPoolExecutor
import numpy as np
from convert26 import Repo, Stats, q4, q8
REPO = ("openbmb/MiniCPM5-15B-A2.5B", None) if "--stock" in sys.argv else ("nokeepai/MiniCPM5-15B-A2.5B-Unbound", "c50fb7da01ac3a67392298dff89098eb23c1566a")      # Apache-2.0
A8 = "--attn4" not in sys.argv      # attention at 8 bits: at 4 bits this model chose another word in 11-29% of places, at 8 in 2-6% (tools/quant_study_minicpm5.py); --fixed-only: experts.bin is there already (a link)
P, E, DIM, EW, STRIDE, K = "model.", 160, 2048, 512, 1769472, 8
def raw(r, n): file, at, size, shape, dt = r.t[P + n if P + n in r.t else n]; return r.read(file, at, size), shape, dt
def expert(r, l, e, st):
    m = [r.t[f"{P}layers.{l}.mlp.experts.{e}.{x}_proj.weight"] for x in ("gate", "up", "down")]; assert all(x[4] == "BF16" for x in m) and m[0][3] == m[1][3] == [EW, DIM] and m[2][3] == [DIM, EW]
    if m[0][0] == m[1][0] and m[1][1] == m[0][1] + m[0][2]: b = r.read(m[0][0], m[0][1], 2 * m[0][2]); g, u = b[:m[0][2]], b[m[0][2]:]
    else: g, u = (r.read(*x[:3]) for x in m[:2])
    f = lambda b, s: q4(np.frombuffer(b, np.uint16).reshape(s), st); a, b, c = f(g, m[0][3]), f(u, m[1][3]), f(r.read(*m[2][:3]), m[2][3]); x = a[0] + b[0] + c[0] + a[1] + b[1] + c[1]; assert len(x) == STRIDE; return x
def main(out):
    r = Repo(REPO); c = json.loads(r.small("config.json")); t0 = time.time(); os.makedirs(out, exist_ok=True); L = c["num_hidden_layers"]; nl = int(sys.argv[sys.argv.index("--layers") + 1]) if "--layers" in sys.argv else L
    assert (c["model_type"], c["hidden_size"], c["n_routed_experts"], c["moe_intermediate_size"], c["num_experts_per_tok"], c["n_shared_experts"], c["first_k_dense_replace"], c["num_attention_heads"], c["num_key_value_heads"], c["head_dim"], c["hidden_act"]) == ("minicpm5_moe", DIM, E, EW, 16, 1, 1, 32, 2, 128, "silu"), c
    rope = c.get("rope_parameters") or c; assert (c.get("rope_scaling") or rope).get("rope_type", "default") == "default" and c.get("n_group", 1) == 1 and c.get("norm_topk_prob", True) and not c.get("tie_word_embeddings") and abs(c["rms_norm_eps"] - 1e-6) < 1e-12
    eos = c["eos_token_id"]; arch = {"name": "minicpm5-15b-a2.5b", "dim": DIM, "vocab": c["vocab_size"], "layers": L, "heads": 32, "pattern": ["full"], "mix": {"full": {"hd": 128, "kv": 2, "rotate": 64, "window": 0, "theta": rope["rope_theta"], "own_v": 1, "gate": 1, "v_norm": 0, "qk_norm": 0}},
            "dense": c["intermediate_size"], "experts": {"n": E, "width": EW, "stride": STRIDE, "top": 16, "first": 1, "score": "sigmoid", "scale": c["routed_scaling_factor"]}, "shared": EW, "norms": "pre", "act": "silu", "softcap": 0, "head": "lm_head.weight", "stop": eos if isinstance(eos, list) else [eos], "text": "minicpm5"}
    names = sorted(n for n in r.t if ".experts." not in n); idx, rep, off = {}, {}, 0; f = open(out + "/fixed.tmp", "wb")
    def put(b):
        nonlocal off
        pad = -off % 256; f.write(bytes(pad)); f.write(b); off += pad + len(b); return off - len(b)
    def get(n):
        m = re.match(r"model\.layers\.(\d+)\.", n)
        file, at, size, shape, dt = r.t[n]; bits = 32 if dt == "F32" else 16 if len(shape) == 1 or n.endswith("mlp.gate.weight") else 8 if ".mlp." in n or (A8 and ".self_attn." in n) else 4; assert dt == ("F32" if n.endswith("e_score_correction_bias") else "BF16"), (n, dt); st = Stats()
        if m and int(m[1]) >= nl: return n, bits, shape, bytes(size if bits > 8 else shape[0] * shape[1] * bits // 8), bytes(0 if bits > 8 else shape[0] * shape[1] // 16), ""      # a layer left out of a check: zeros
        if bits > 8: return n, bits, shape, r.read(file, at, size), b"", ""
        C, S, row = [], [], size // shape[0]; step = max(1, (1 << 26) // (row // 2))
        for a in range(0, shape[0], step): k = min(step, shape[0] - a); x, y = (q4 if bits == 4 else q8)(np.frombuffer(r.read(file, at + a * row, k * row), np.uint16).reshape(k, shape[1]), st); C.append(x); S.append(y)
        return n, bits, shape, b"".join(C), b"".join(S), st.show()
    with ThreadPoolExecutor(6) as ex:
        for i in range(0, len(names), 12):
            for n, bits, shape, C, S, note in ex.map(get, names[i:i + 12]):
                k = n.removeprefix(P).replace("mlp.gate.e_score_correction_bias", "mlp.gate.bias"); idx[k] = {"bits": bits, "shape": shape, "off": put(C)}
                if bits <= 8: idx[k]["scales"] = put(S); rep[k] = note
    f.close(); print(f"fixed part {off / 1e9:.2f} GB, {time.time() - t0:.0f} s", flush=True)
    if "--fixed-only" in sys.argv: assert os.path.getsize(out + "/experts.bin") == (L - 1) * E * STRIDE; os.rename(out + "/fixed.tmp", out + "/fixed.bin"); json.dump({"model": arch["name"], "arch": arch, "base": REPO, "size": off, "converted": nl, "tensors": idx}, open(out + "/index.json", "w")); return print("fixed part only")
    fd = os.open(out + "/experts.bin", os.O_RDWR | os.O_CREAT, 0o644); os.ftruncate(fd, (L - 1) * E * STRIDE); done = set(open(out + "/done.txt").read().split()) if os.path.exists(out + "/done.txt") else set(); log, lock = open(out + "/done.txt", "a"), threading.Lock(); err = [0, 0]; todo = [(l, e) for l in range(1, nl) for e in range(0, E, K) if f"{l}.{e}" not in done]; k = 0
    def work(j):
        l, e = j; st = Stats(); b = b"".join(expert(r, l, e + i, st) for i in range(K)); n = 0
        while n < len(b): n += os.pwrite(fd, b[n:], ((l - 1) * E + e) * STRIDE + n)
        return j, st.err2, st.sum2
    with ThreadPoolExecutor(12) as ex:
        for (l, e), a, b in ex.map(work, todo):
            log.write(f"{l}.{e}\n"); log.flush(); err[0] += a; err[1] += b; k += 1
            if k % 20 == 0: print(f"{k}/{len(todo)} pieces, {time.time() - t0:.0f} s", flush=True)
    os.fsync(fd); log.close(); assert {f"{l}.{e}" for l in range(1, nl) for e in range(0, E, K)} <= set(open(out + "/done.txt").read().split()), "pieces are missing"
    os.rename(out + "/fixed.tmp", out + "/fixed.bin"); json.dump(rep, open(out + "/report-fixed.json", "w"), indent=1); json.dump({"model": arch["name"], "arch": arch, "base": REPO, "size": off, "converted": nl, "tensors": idx}, open(out + "/index.tmp", "w")); os.rename(out + "/index.tmp", out + "/index.json")
    if err[1]: print("experts: relative error", round((err[0] / err[1]) ** .5, 4))
    print("complete" if nl == L else f"complete for {nl} layers")
if __name__ == "__main__": main(sys.argv[1])
