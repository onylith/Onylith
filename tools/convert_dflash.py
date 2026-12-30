# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Our own weight file for a DFlash draft model (z-lab's structure) from a local copy of the original.  convert_dflash.py IN_DIR OUT_DIR [--embed-scale S]"""
import json, os, sys
import numpy as np, torch
from safetensors import safe_open
from convert26 import Stats, q4
src, out = sys.argv[1:3]; c = json.load(open(src + "/config.json")); d = c["dflash_config"]; os.makedirs(out, exist_ok=True); idx, off = {}, 0; f = open(out + "/fixed.tmp", "wb")
theta = c.get("rope_theta") or c["rope_parameters"]["rope_theta"]; two = "selector_rank" in d; assert c["head_dim"] == 128 and (c["num_key_value_heads"], c["num_attention_heads"]) == ((2, 16) if two else (8, 32)) and c["hidden_act"] == "silu" and not c["attention_bias"]
def put(b):
    global off
    pad = -off % 256; f.write(bytes(pad)); f.write(b); off += pad + len(b); return off - len(b)
with safe_open(src + "/model.safetensors", "pt") as t:
    for k in sorted(t.keys()):
        w = t.get_tensor(k); assert w.dtype == torch.bfloat16; w = w.view(torch.uint16).numpy(); st = Stats()
        if "codebook" in k:      # version 2: only a few rows per guess are read, so they live in their own file (codes, then scales, of the predecessors, then of the successors)
            C, S = q4(w, st); books = globals().setdefault("books", {}); books[k.split(".")[1][:3]] = (w.shape, bytes(C), bytes(S)); continue
        if w.ndim == 3: w = w.reshape(-1)      # convolutions: side, tap, channel
        if w.ndim == 2: C, S = q4(w, st); idx[k] = {"bits": 4, "shape": list(w.shape), "off": put(C), "scales": put(S)}
        else: idx[k] = {"bits": 16, "shape": list(w.shape), "off": put(w.tobytes())}
f.close(); os.rename(out + "/fixed.tmp", out + "/fixed.bin")
flash = {"dim": c["hidden_size"], "layers": c["num_hidden_layers"], "dense": c["intermediate_size"], "taps": d["target_layer_ids"], "mask": d["mask_token_id"], "window": c["sliding_window"], "full": [x == "full_attention" for x in c["layer_types"]], "theta": theta, "embed_scale": float(sys.argv[sys.argv.index("--embed-scale") + 1]) if "--embed-scale" in sys.argv else 1.0}
if two:
    assert d["conv_kernel_size"] == 2 and d["conv_group_size"] == 16 and d["block_size"] == 8 and c["is_causal"] and d["selector_rank"] == 256 and not d.get("final_logit_softcapping") and all(x == "sliding_attention" for x in c["layer_types"]); flash |= {"version": 2, "kv": 2, "rank": 256, "top": d["selector_top_k"]}
    assert books["pre"][0] == books["suc"][0] == (c["vocab_size"], 256); open(out + "/books.bin", "wb").write(b"".join(books[n][i] for n in ("pre", "suc") for i in (1, 2)))
json.dump({"model": os.path.basename(src), "flash": flash, "size": off, "tensors": idx}, open(out + "/index.json", "w")); print(f"{off / 1e9:.2f} GB", flash)
