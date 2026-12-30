# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Google's small draft model (Apache-2.0) into our own format, 4 bits.  convert_draft.py IN_DIR OUT_DIR"""
import json, os, struct, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__))); from convert26 import q4, Stats
src, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True); f = np.memmap(src + "/model.safetensors", np.uint8, "r"); n = struct.unpack("<Q", bytes(f[:8]))[0]; H = json.loads(bytes(f[8:8 + n])); H.pop("__metadata__", None)
idx, off = {}, 0
with open(out + "/fixed.bin", "wb") as o:
    def put(b):
        global off
        o.write(bytes(-off % 256)); off += -off % 256; at = off; o.write(b); off += len(b); return at
    for k in sorted(H):
        a, b = H[k]["data_offsets"]; w = np.array(f[8 + n + a:8 + n + b]).view(np.uint16).reshape(H[k]["shape"]); name = k.removeprefix("model.")
        if w.ndim == 2: st = Stats(); c, s = q4(w, st); idx[name] = {"bits": 4, "shape": list(w.shape), "off": put(c), "scales": put(s)}; print(name, st.show())
        else: idx[name] = {"bits": 16, "shape": list(w.shape), "off": put(w.tobytes())}
json.dump({"model": "gemma4-26b-a4b-draft", "size": off, "tensors": idx}, open(out + "/index.json", "w")); print(f"{off / 1e6:.0f} MB")
