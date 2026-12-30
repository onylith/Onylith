# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Make our own weight file for Gemma 4 26B-A4B straight from Hugging Face, without storing the 51.6 GB original.

  convert26.py test                 one expert of three layers: are the weights really on a 4-bit grid?
  convert26.py run OUT_DIR          the whole file; can be stopped and started again
Base weights: Google's 4-bit-trained release. The uncensored edit (OS-Software heretic v2) only changes a few
o_proj and mlp.down_proj tensors; those are taken from its own release and kept at 8 bits.
"""
import ctypes, json, os, struct, sys, threading, time, urllib.request, urllib.error
from concurrent.futures import ThreadPoolExecutor
import numpy as np
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASE = ("google/gemma-4-26B-A4B-it-qat-q4_0-unquantized", "f1e06dc520982d9b9edd76859fdb7ab209449949")
EDIT = ("OS-Software/gemma-4-26B-A4B-it-qat-q4_0-unquantized-uncensored-heretic-v2", "06f527f90639289af523175dd69493207e55ebcf")
EDITED = [f"layers.{l}.{t}.weight" for l in range(12, 20) for t in ("self_attn.o_proj", "mlp.down_proj")]
EIGHT = EDITED
# --source NAME picks another set of weights; --fixed-only leaves the experts out
if "--source" in sys.argv:
    kind = sys.argv[sys.argv.index("--source") + 1]
    if kind == "qat": EDIT, EDITED, EIGHT = BASE, [], []                    # Google's release without the uncensored edit
    elif kind == "heretic":     # not trained for 4 bits: the dense branch is kept at 8 bits
        BASE = EDIT = ("coder3101/gemma-4-26B-A4B-it-heretic", "d096af50addd344cb60b9cbf7cf32d1228f9d536"); EDITED = []
        EIGHT = [f"layers.{l}.mlp.{t}_proj.weight" for l in range(30) for t in ("gate", "up", "down")]
    else: sys.exit("unknown source")
L, E, STRIDE = 30, 128, 3358720
P = "model.language_model."

class Stats(ctypes.Structure):
    _fields_ = [("groups", ctypes.c_uint64), ("onGrid", ctypes.c_uint64), ("zero", ctypes.c_uint64), ("small", ctypes.c_uint64),
                ("err2", ctypes.c_double), ("sum2", ctypes.c_double), ("hist", ctypes.c_uint64 * 16)]
    def show(self):
        h = np.array(self.hist, float); p = h[h > 0] / max(h.sum(), 1)
        return (f"on grid {self.onGrid / max(self.groups, 1):.4%}  relative error {np.sqrt(self.err2 / max(self.sum2, 1e-30)):.5f}  "
                f"tiny scales {self.small}  entropy {-(p * np.log2(p)).sum():.2f} bits")
lib = ctypes.CDLL(os.path.join(ROOT, "bin/librequant.dylib"))

class Repo:
    """Range reads from one pinned Hugging Face repository."""
    def __init__(self, repo):
        self.url = f"https://huggingface.co/{repo[0]}/resolve/{repo[1]}/"; self.real, self.lock = {}, threading.Lock()
        idx = json.loads(self.small("model.safetensors.index.json"))["weight_map"]
        self.t = {}
        for f in sorted(set(idx.values())):
            n = struct.unpack("<Q", self.read(f, 0, 8))[0]; assert n < 50_000_000
            for k, v in json.loads(self.read(f, 8, n)).items():
                if k != "__metadata__": self.t[k] = (f, 8 + n + v["data_offsets"][0], v["data_offsets"][1] - v["data_offsets"][0], v["shape"], v["dtype"])
    def small(self, f):
        with urllib.request.urlopen(self.url + f, timeout=60) as r: return r.read()
    def read(self, f, off, size):
        for attempt in range(8):
            try:
                u = self.real.get(f) or self.url + f
                q = urllib.request.Request(u, headers={"Range": f"bytes={off}-{off + size - 1}"})
                with urllib.request.urlopen(q, timeout=60) as r:
                    if r.status != 206: raise IOError(f"status {r.status}, the server ignored the range")
                    b = r.read(size)
                    if len(b) != size: raise IOError("short read")
                    self.real[f] = r.geturl(); return b
            except (urllib.error.URLError, OSError) as e:
                self.real.pop(f, None); err = e; time.sleep(min(30, 1.5 ** attempt))
        raise err
    def tensor(self, name, first=0, count=None):
        """Rows (or experts) first..first+count of a tensor as raw bf16."""
        f, off, size, shape, dt = self.t[P + name]; assert dt == "BF16", (name, dt)
        one = size // shape[0]; count = shape[0] - first if count is None else count
        return np.frombuffer(self.read(f, off + first * one, count * one), np.uint16).reshape([count] + shape[1:])

def q4(w, st):
    r, c = w.shape; assert c % 32 == 0; w = np.ascontiguousarray(w)
    o, s = np.empty(r * c // 2, np.uint8), np.empty(r * c // 32, np.uint16)
    lib.requant4(w.ctypes.data_as(ctypes.c_void_p), ctypes.c_int64(r), ctypes.c_int64(c), o.ctypes.data_as(ctypes.c_void_p), s.ctypes.data_as(ctypes.c_void_p), ctypes.byref(st))
    return o.tobytes(), s.tobytes()
def q8(w, st):
    r, c = w.shape; w = np.ascontiguousarray(w); o, s = np.empty(r * c, np.int8), np.empty(r * c // 32, np.uint16)
    lib.requant8(w.ctypes.data_as(ctypes.c_void_p), ctypes.c_int64(r), ctypes.c_int64(c), o.ctypes.data_as(ctypes.c_void_p), s.ctypes.data_as(ctypes.c_void_p), ctypes.byref(st))
    return o.tobytes(), s.tobytes()
def expert(repo, l, e, st):
    gu = repo.tensor(f"layers.{l}.experts.gate_up_proj", e, 1)[0]; dn = repo.tensor(f"layers.{l}.experts.down_proj", e, 1)[0]
    a, b, c = q4(gu[:704], st), q4(gu[704:], st), q4(dn, st)
    blob = a[0] + b[0] + c[0] + a[1] + b[1] + c[1]; assert len(blob) == 3345408
    return blob + bytes(STRIDE - len(blob))

def test():
    r = Repo(BASE); print(len(r.t), "tensors")
    for l, e in ((0, 0), (14, 77), (29, 127)):
        st = Stats(); expert(r, l, e, st); print(f"layer {l} expert {e}: {st.show()}")
    for n in ("layers.3.self_attn.q_proj.weight", "layers.5.self_attn.o_proj.weight", "layers.3.mlp.up_proj.weight", "layers.13.mlp.down_proj.weight"):
        st = Stats(); q4(r.tensor(n), st); print(f"{n}: {st.show()}")
    st = Stats(); q4(r.tensor("embed_tokens.weight", 1000, 4000), st); print("embedding:", st.show())
    h = Repo(EDIT)
    for n in ("layers.11.mlp.down_proj.weight", "layers.12.mlp.down_proj.weight", "layers.19.self_attn.o_proj.weight", "layers.20.self_attn.o_proj.weight", "layers.12.mlp.up_proj.weight"):
        a, b = r.tensor(n), h.tensor(n); st = Stats(); q4(b, st); print(f"uncensored {n}: equal to Google's: {np.array_equal(a, b)}; {st.show()}")

ARCH = {"name": "gemma4-26b-a4b", "dim": 2816, "vocab": 262144, "layers": 30, "heads": 16, "pattern": ["local"] * 5 + ["full"],
        "mix": {"local": {"hd": 256, "kv": 8, "rotate": 128, "window": 1024, "theta": 1e4, "own_v": 1}, "full": {"hd": 512, "kv": 2, "rotate": 64, "window": 0, "theta": 1e6, "own_v": 0}},
        "dense": 2112, "experts": {"n": 128, "width": 704, "stride": 3358720}, "softcap": 30, "stop": [1, 106, 50]}      # read by src/arch.h

def run(out):
    os.makedirs(out, exist_ok=True); r = Repo(BASE); h = Repo(EDIT); t0 = time.time()
    # 1. everything except the experts
    if not os.path.exists(out + "/index.json") and not os.path.exists(out + "/index-fixed.json"):
        idx, blobs, off, rep = {}, [], 0, {}
        def put(b):
            nonlocal off
            pad = -off % 256; blobs.append(bytes(pad) + b); off += pad; at = off; off += len(b); return at
        names = [n[len(P):] for n in r.t if n.startswith(P) and ".experts." not in n]
        with ThreadPoolExecutor(6) as ex:
            got = ex.map(lambda n: (n, n in EDITED, (h if n in EDITED else r).tensor(n)), sorted(names))
            for n, ed, w in got:
                st = Stats()
                if w.ndim == 2 and "router" not in n:
                    eight = n in EIGHT; a, s = (q8 if eight else q4)(w, st); rep[n] = st.show()
                    idx[n] = {"bits": 8 if eight else 4, "shape": list(w.shape), "off": put(a), "scales": put(s)}
                else: idx[n] = {"bits": 16, "shape": list(w.shape), "off": put(w.tobytes())}
        with open(out + "/fixed.bin", "wb") as f:
            for b in blobs: f.write(b)
        json.dump(rep, open(out + "/report-fixed.json", "w"), indent=1)
        json.dump({"model": "gemma4-26b-a4b", "arch": ARCH, "base": BASE, "edit": EDIT, "edited": EDITED, "layers": L, "experts": E, "stride": STRIDE, "size": off, "tensors": idx}, open(out + "/index.tmp", "w"))
        os.rename(out + "/index.tmp", out + "/index-fixed.json"); print(f"fixed part: {off / 1e9:.3f} GB, {len(idx)} tensors, {time.time() - t0:.0f} s", flush=True)
    def finish():      # index.json makes it a model, so it comes last
        if os.path.exists(out + "/index-fixed.json"): os.rename(out + "/index-fixed.json", out + "/index.json")
    if "--fixed-only" in sys.argv: return finish()
    # 2. the experts, one read per expert, in place
    done_file = out + "/done.bin"
    done = bytearray(open(done_file, "rb").read()) if os.path.exists(done_file) else bytearray(L * E)
    fd = os.open(out + "/experts.bin", os.O_RDWR | os.O_CREAT, 0o644); os.ftruncate(fd, L * E * STRIDE)
    tot = {l: Stats() for l in range(L)}; lock = threading.Lock(); count = 0
    def job(i):
        nonlocal count
        l, e = divmod(i, E); st = Stats(); b = expert(r, l, e, st); assert os.pwrite(fd, b, i * STRIDE) == STRIDE
        with lock:
            t = tot[l]
            for k in ("groups", "onGrid", "zero", "small", "err2", "sum2"): setattr(t, k, getattr(t, k) + getattr(st, k))
            for k in range(16): t.hist[k] += st.hist[k]
            done[i] = 1; count += 1
            if count % 128 == 0:
                os.fsync(fd); open(done_file, "wb").write(done); print(f"{sum(done)}/{L * E} experts, {time.time() - t0:.0f} s; layer {l}: {t.show()}", flush=True)
    with ThreadPoolExecutor(int(os.environ.get("JOBS", "10"))) as ex: list(ex.map(job, [i for i in range(L * E) if not done[i]]))
    os.fsync(fd); open(done_file, "wb").write(done); assert all(done)
    json.dump({l: t.show() for l, t in tot.items()}, open(out + "/report-experts.json", "w"), indent=1); finish(); print(f"complete in {time.time() - t0:.0f} s")

if __name__ == "__main__": test() if sys.argv[1] == "test" else run(os.path.abspath(sys.argv[2]))
