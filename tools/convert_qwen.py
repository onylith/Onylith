# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Our own weight file for a dense Qwen3.5-family model straight from Hugging Face, without storing the original.  convert_qwen.py OUT_DIR [--stock]
4 bits, one half scale per 32 weights (the same format as Gemma's); vectors, the convolution and the two tiny gates of the delta net stay 16 bits. Vision is left out."""
import json, os, re, sys, time
from concurrent.futures import ThreadPoolExecutor
import numpy as np
from convert26 import Repo, Stats, q4
REPO = ("ornith-ai/Ornith-1.5-9B", "489cb97981b8654bcfcf30ce1f94ed1b62e07b53") if "--stock" in sys.argv else ("OBLITERATUS/Ornith-1.5-9B-OBLITERATED", "82df4702cc5e716cf7573a8942fee28ae8f65088")
P = "model.language_model."; PART = 1 << 26      # weights per download
def main(out):
    r = Repo(REPO); c = json.loads(r.small("config.json"))["text_config"]; t0 = time.time(); os.makedirs(out, exist_ok=True); assert c["model_type"] == "qwen3_5_text"
    arch = {"name": "ornith-1.5-9b", "dim": c["hidden_size"], "vocab": c["vocab_size"], "layers": c["num_hidden_layers"], "heads": c["num_attention_heads"], "pattern": ["delta", "delta", "delta", "full"],
            "mix": {"full": {"hd": c["head_dim"], "kv": c["num_key_value_heads"], "rotate": int(c["head_dim"] * c["partial_rotary_factor"]) // 2, "window": 0, "theta": c["rope_parameters"]["rope_theta"], "own_v": 1, "gate": 1, "v_norm": 0},
                    "delta": {"key_heads": c["linear_num_key_heads"], "value_heads": c["linear_num_value_heads"], "hd": c["linear_key_head_dim"], "conv": c["linear_conv_kernel_dim"]}},
            "dense": c["intermediate_size"], "norms": "pre", "act": "silu", "softcap": 0, "head": "lm_head.weight", "stop": [248046, 248044], "text": "chatml"}
    assert [("full" if x == "full_attention" else "delta") for x in c["layer_types"]] == [arch["pattern"][l % 4] for l in range(arch["layers"])]
    names = sorted(n for n in r.t if n.startswith(P) or n == "lm_head.weight"); idx, rep, off = {}, {}, 0; f = open(out + "/fixed.tmp", "wb")
    def get(n):      # rows in parts; the whole output matrix would be 2 GB at once
        file, at, size, shape, dt = r.t[n]; assert dt == "BF16", (n, dt); wide = len(shape) == 2 and not re.search(r"in_proj_[ab]\.", n); st = Stats(); C, S = [], []; row = size // shape[0]; step = max(1, PART // (row // 2))
        for a in range(0, shape[0], step):
            k = min(step, shape[0] - a); w = np.frombuffer(r.read(file, at + a * row, k * row), np.uint16).reshape([k] + shape[1:])
            if wide: x, y = q4(w, st); C.append(x); S.append(y)
            else: C.append(w.tobytes())
        return n, wide, shape, b"".join(C), b"".join(S), st
    def put(b):
        nonlocal off
        pad = -off % 256; f.write(bytes(pad)); f.write(b); off += pad + len(b); return off - len(b)
    with ThreadPoolExecutor(4) as ex:
        for i in range(0, len(names), 8):      # a few at a time, so memory stays small
            for n, wide, shape, C, S, st in ex.map(get, names[i:i + 8]):
                k = n.removeprefix(P)
                if wide: idx[k] = {"bits": 4, "shape": shape, "off": put(C), "scales": put(S)}; rep[k] = st.show()
                else: idx[k] = {"bits": 16, "shape": [shape[0], shape[-1]] if len(shape) == 3 else shape, "off": put(C)}
            print(f"{min(i + 8, len(names))}/{len(names)} tensors, {off / 1e9:.2f} GB, {time.time() - t0:.0f} s", flush=True)
    f.close(); os.rename(out + "/fixed.tmp", out + "/fixed.bin"); json.dump(rep, open(out + "/report-fixed.json", "w"), indent=1)
    json.dump({"model": arch["name"], "arch": arch, "base": REPO, "size": off, "tensors": idx}, open(out + "/index.tmp", "w")); os.rename(out + "/index.tmp", out + "/index.json"); print("complete")
main(sys.argv[1])
