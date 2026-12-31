# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""How much does our rounding to 4 bits change Qwen4? The same calculation (Apple's layers from mlx-lm, 32-bit floats) with two sets of weights: the 16-bit original of nokeep, and our files.
The original (113.7 GB) is never stored: it is read from Hugging Face one layer at a time, and the n-gram table is read once, keeping only the rows that these texts use.
  python tools/loss_qwen4.py sets          choose the texts and questions (fixed seed) -> .cache/loss/sets.json
  ... tools/loss_qwen4.py rows                                which rows of the n-gram table do they use? and those rows from our files
  ... tools/loss_qwen4.py run ours [--bf16|--half] [--texts N] our files. --bf16 (the precision the model was published in) and --half: yardsticks, what does a harmless change do?
  ... tools/loss_qwen4.py ngram                               the same rows from the original (41 GB to download, can be stopped and started again)
  ... tools/loss_qwen4.py run orig [--layers N]               the original (73 GB to download; goes on from the last saved layer, if there was room to save it)
  ... tools/loss_qwen4.py score ours orig                     the comparison -> .cache/loss/score-ours-orig.json; the yardstick: score ours-bf16 ours
What to download first, and the results: bench/rounding/README.md. `run` and `score` use the GPU: let no other model run at the same time."""
import json, os, random, shutil, sys, threading, time
from concurrent.futures import ThreadPoolExecutor
import numpy as np
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); W = os.environ.get("LOSS_WORK", ROOT + "/.cache/loss"); M = ROOT + "/models/own/qwen4-unbound"; REPO = ("nokeepai/Qwen4-35B-A3B-Unbound", "3aaa02a2a26c3e6947b9dfb32b15f5d08ade9e87")
P = "model.language_model."; L, E, D, EW, STRIDE = 40, 256, 2048, 512, 1769472; CHUNK, EOS, TOKENS = 1024, 248044, 8192      # TOKENS: most tokens in one batch
opt = lambda n, d=None: sys.argv[sys.argv.index(n) + 1] if n in sys.argv else d

# ---- the texts: 20 pieces of 1,024 tokens of each kind, and questions with four options
def sets():
    import glob, pyarrow.parquet as pq
    from tokenizers import Tokenizer
    from transformers.utils.chat_template_utils import render_jinja_template
    R = ROOT + "/models/ref-qwen4/"; tk = Tokenizer.from_file(R + "tokenizer.json"); tpl = open(R + "chat_template.jinja").read(); rnd = random.Random(2026); enc = lambda s: tk.encode(s, add_special_tokens=False).ids; S = W + "/sets/"; items = []
    def pieces(kind, docs, n=20):      # one long row of tokens, cut in pieces; n of them at random
        ids = [i for d in docs for i in enc(d)]; all_ = [ids[a:a + CHUNK] for a in range(0, len(ids) - CHUNK + 1, CHUNK)]; pick = sorted(rnd.sample(range(len(all_)), n)); print(f"{kind}: {len(ids)} tokens, {n} of {len(all_)} pieces"); items.extend({"kind": kind, "ids": all_[i], "first": CHUNK // 2} for i in pick)
    def long_(kind, docs): ids = [i for d in docs for i in enc(d)]; a = rnd.randrange(len(ids) - 8192); items.append({"kind": "long texts", "what": kind, "ids": ids[a:a + 8192], "first": 4096})      # above 2,048 tokens Qwen4 picks which blocks of the text it looks at
    pieces("english", [open(ROOT + "/bench/data/wikitext-2-raw/wiki.test.raw").read()])
    nl = [x["row"] for o in (0, 100, 200, 300) for x in json.load(open(f"{S}wiki_nl_{o}.json"))["rows"]]; nl = [x["title"] + "\n\n" + x["text"][:4000] + "\n\n" for x in nl if len(x["text"]) > 1200]; rnd.shuffle(nl); pieces("dutch", nl); long_("english", [open(ROOT + "/bench/data/wikitext-2-raw/wiki.test.raw").read()]); long_("dutch", nl)
    code = [ROOT + "/third_party/" + f for f in ("mlx-lm/mlx_lm/generate.py", "mlx-lm/mlx_lm/server.py", "mlx-lm/mlx_lm/utils.py", "llama.cpp/src/llama-sampler.cpp", "llama.cpp/src/llama-vocab.cpp", "llama.cpp/common/common.cpp", "llama.cpp/ggml/src/gguf.cpp") if os.path.exists(ROOT + "/third_party/" + f)]; assert len(code) >= 5, code; pieces("code", [open(f).read() + "\n" for f in code]); long_("code", [open(f).read() + "\n" for f in code])
    import re
    gs = pq.read_table(S + "gsm8k.parquet").to_pylist(); rnd.shuffle(gs); pieces("math", ["Question: " + r["question"] + "\nAnswer: " + re.sub(r"<<.*?>>", "", r["answer"]).replace("#### ", "The answer is ") + "\n\n" for r in gs[:400]]); long_("math", ["Question: " + r["question"] + "\nAnswer: " + re.sub(r"<<.*?>>", "", r["answer"]).replace("#### ", "The answer is ") + "\n\n" for r in gs[400:800]])
    # Qwen4's own thinking and answers (written by our rounded version, temperature 1), as the engine would read them back
    own = []
    q = {}
    for f in glob.glob(ROOT + "/.cache/evals/mmlu_*.json"):
        for x in json.load(open(f)).get("rows", []): q[f"mmlu{x['row']['question_id']}"] = x["row"]
    kept = ROOT + "/baseline/raw/evals/mmlu100-qwen4-unbound.jsonl"      # not published; without it this kind is left out, and the draw of the questions after it differs
    for r in map(json.loads, open(kept) if os.path.exists(kept) else []):
        if r["end"] == "stop" and r["id"] in q:
            x = q[r["id"]]; ask = x["question"] + "\n\n" + "\n".join(f"{chr(65 + i)}. {o}" for i, o in enumerate(x["options"])) + '\n\nThe last line of your response should be of the form "Answer: X" where X is one letter.'
            ids = enc(render_jinja_template([[{"role": "user", "content": ask}]], chat_template=tpl, add_generation_prompt=True)[0][0]); n = len(ids); ids += enc(r["thought"] + "</think>" + r["text"] + "<|im_end|>\n")
            if len(ids) >= CHUNK and n < CHUNK // 2: own.append({"kind": "own answers", "ids": ids[:CHUNK], "first": CHUNK // 2})
    print("own answers:", len(own), "long enough"); items.extend(rnd.sample(own, min(20, len(own))))
    en, dutch = ({r["sample_id"]: r for r in pq.read_table(f"{S}{l}.parquet").to_pylist()} for l in ("en", "nl")); names = sorted({en[k]["question"] + en[k]["option_a"]: k for k in sorted(set(en) & set(dutch))}.values()); pick = rnd.sample(names, 1000)
    def ask(kind, r, text): ids = enc(render_jinja_template([[{"role": "user", "content": r["question"] + "\n\n" + "\n".join(f"{c.upper()}. {r['option_' + c]}" for c in "abcd") + "\n\n" + text}]], chat_template=tpl, add_generation_prompt=True, enable_thinking=False)[0][0]); items.append({"kind": kind, "ids": ids, "first": len(ids) - 1, "id": r["sample_id"], "answer": "ABCD".index(r["answer"])})
    for k in pick: ask("mmlu english", en[k], "Answer with the letter only.")
    for k in pick[:300]: ask("mmlu dutch", dutch[k], "Antwoord met alleen de letter.")
    assert max(len(i["ids"]) for i in items if "mmlu" in i["kind"]) < 2000
    letters = [enc(c) for c in "ABCD"]; assert all(len(x) == 1 for x in letters); items.sort(key=lambda i: (group(i), len(i["ids"])))      # the texts first; batches of about the same length
    json.dump({"letters": [x[0] for x in letters], "items": items}, open(W + "/sets.json", "w")); k = {}
    for i in items: a = k.setdefault(i["kind"], [0, 0, 0]); a[0] += 1; a[1] += len(i["ids"]); a[2] += len(i["ids"]) - i["first"]
    print(k, "tokens in all", sum(a[1] for a in k.values()))
group = lambda i: 2 if "mmlu" in i["kind"] else 0 if "long" not in i["kind"] else 1 if len(i["ids"]) > 2048 else 3      # above 2,048 tokens Qwen4 reads in another way: never such a text and a shorter one in one batch
def batches(items):      # rows of about the same length; shorter ones get end marks behind them, which cannot change what comes before
    out, cur = [], []
    for n, i in enumerate(items):
        if cur and ((len(cur) + 1) * len(i["ids"]) > TOKENS or group(i) != group(items[cur[0]])): out.append(cur); cur = []
        cur.append(n)
    return out + [cur]
def table(items, b):
    t = max(len(items[n]["ids"]) for n in b); x = np.full((len(b), t), EOS, np.int64)
    for r, n in enumerate(b): x[r, :len(items[n]["ids"])] = items[n]["ids"]
    return x

# ---- the two sources of weights; both give the numbers of parts.json by name
def deq(w, s, r, c, bits):
    w = np.asarray(w)
    if bits == 4: q = np.empty((r, c), np.float32); w = w.reshape(r, c // 2); q[:, 0::2] = w & 15; q[:, 1::2] = w >> 4; q -= 8
    else: q = w.view(np.int8).reshape(r, c).astype(np.float32)
    return q * np.repeat(np.asarray(s).view(np.float16).reshape(r, c // 32).astype(np.float32), 32, axis=1)
wide = lambda b: (np.frombuffer(b, np.uint16).astype(np.uint32) << 16).view(np.float32)
off = lambda a, b: float(np.linalg.norm(a - b) / np.linalg.norm(b))
class Ours:
    def __init__(self): self.T = json.load(open(M + "/parts.json"))["tensors"]; self.fixed, self.exp, self.ng = (np.memmap(f"{M}/{f}.bin", np.uint8, "r") for f in ("fixed", "experts", "ngram"))
    def rows(self, n, a, k): t = self.T[n]; c, b = t["shape"][1], t["bits"]; return deq(self.fixed[t["off"] + a * c * b // 8:t["off"] + (a + k) * c * b // 8], self.fixed[t["scales"] + a * c // 16:t["scales"] + (a + k) * c // 16], k, c, b)
    def tensor(self, n):
        t = self.T[n]
        if t["bits"] != 16: return self.rows(n, 0, t["shape"][0])
        k = int(np.prod(t["shape"])); return wide(self.fixed[t["off"]:t["off"] + 2 * k].tobytes()).reshape(t["shape"]).copy()
    def take(self, n, ids): return np.concatenate([self.rows(n, int(i), 1) for i in ids])
    def ngrams(self, r):
        if not hasattr(self, "nr"): self.nr, self.nx = np.load(W + "/ngram-rows.npy"), np.fromfile(W + "/ngram-ours.bin", np.uint8).reshape(-1, 72)
        i = np.searchsorted(self.nr, r); assert (self.nr[i] == r).all(); x = self.nx[i]; return deq(x[:, :64].copy(), x[:, 64:].copy(), len(x), 128, 4)
    def expert(self, l, e): b = self.exp[(l * E + e) * STRIDE:][:STRIDE]; m, s = EW * D // 2, EW * D // 16; return [deq(b[k * m:(k + 1) * m], b[3 * m + k * s:3 * m + (k + 1) * s], *((EW, D) if k < 2 else (D, EW)), 4) for k in range(3)]
    def layer(self, l):      # codes and scales on the GPU; every expert is unpacked when it is used
        import mlx.core as mx
        a = np.asarray(self.exp[l * E * STRIDE:(l + 1) * E * STRIDE]); G = [mx.array(a[k:k + 32 * STRIDE]) for k in range(0, len(a), 32 * STRIDE)]; m, s = EW * D // 2, EW * D // 16
        def get(e):
            b = G[e // 32][e % 32 * STRIDE:(e % 32 + 1) * STRIDE]; out = []
            for k in range(3): r, c = (EW, D) if k < 2 else (D, EW); w = b[k * m:(k + 1) * m]; q = mx.stack([w & 15, w >> 4], -1).reshape(r, c // 32, 32).astype(mx.float32) - 8; out.append((q * b[3 * m + k * s:3 * m + (k + 1) * s].view(mx.float16).astype(mx.float32).reshape(r, c // 32, 1)).reshape(r, c))
            return out
        return get
class Orig:
    def __init__(self):
        argv, sys.argv = sys.argv, ["x"]; sys.path.insert(0, ROOT + "/tools"); from convert26 import Repo; sys.argv = argv
        self.o = Ours(); self.T = self.o.T; self.r = Repo(REPO); self.ex = ThreadPoolExecutor(10); self.next = {}; self.report = []; self.last = L
    def raw(self, name, a=0, k=None):      # rows a..a+k of a tensor, in parts of 16 MB at the same time
        f, at, size, shape, dt = self.r.t[name]; assert dt == "BF16"; row = size // shape[0]; at += a * row; size = row * (shape[0] - a if k is None else k); buf = np.empty(size, np.uint8); view = memoryview(buf); step = 16 << 20
        def part(i):
            n = min(step, size - i)
            for go in range(120):      # an hour of patience: after a break in the network the download goes on
                try: view[i:i + n] = self.r.read(f, at + i, n); return
                except OSError as e: print("network:", e, "- again in 30 s", flush=True); time.sleep(30)
            raise IOError("no network for an hour")
        list(self.ex.map(part, range(0, size, step))); return buf.view(np.uint16)
    def tensor(self, n):
        x = wide(self.raw(n if n in self.r.t else P + n)).reshape(self.T[n]["shape"]); y = self.o.tensor(n) if n not in ("lm_head.weight", "embed_tokens.weight") else None
        if y is not None: d = off(y, x); assert d < (.2 if self.T[n]["bits"] == 4 else .03 if self.T[n]["bits"] == 8 else 1e-9), (n, d); self.report.append((n, d))
        return x
    def take(self, n, ids): x = self.raw(P + n).reshape(-1, D)[ids]; x = wide(x.tobytes()).reshape(-1, D); d = off(self.o.take(n, ids), x); assert d < .2, d; self.report.append((n, d)); return x
    def ngrams(self, r): R, x = np.load(W + "/ngram-rows.npy", mmap_mode="r"), np.memmap(W + "/ngram-orig.bin", np.uint16, "r"); i = np.searchsorted(R, r); assert (R[i] == r).all(); return wide(x.reshape(-1, 128)[i].tobytes()).reshape(-1, 128)
    def fetch(self, l): return tuple(self.raw(f"{P}layers.{l}.mlp.experts.{n}") for n in ("gate_up_proj", "down_proj"))
    def ahead(self, l):
        if l < self.last and l not in self.next: t = self.next[l] = {}; t["t"] = threading.Thread(target=lambda: t.update(x=self.fetch(l)), daemon=True); t["t"].start()
    def layer(self, l):
        import mlx.core as mx
        self.ahead(l); t = self.next.pop(l); t["t"].join(); gu, dn = t.pop("x") if "x" in t else self.fetch(l)
        for e in range(l % 7, E, 37):      # are these the experts that our file was made of?
            a = [wide(x.tobytes()).reshape(s) for x, s in ((gu.reshape(E, -1)[e][:EW * D], (EW, D)), (gu.reshape(E, -1)[e][EW * D:], (EW, D)), (dn.reshape(E, -1)[e], (D, EW)))]; d = [off(y, x) for x, y in zip(a, self.o.expert(l, e))]; assert max(d) < .2, (l, e, d); self.report += [(f"layers.{l}.expert.{e}", max(d))]
        A, B = ([mx.array(x.reshape(E, -1)[k:k + 32]).view(mx.bfloat16) for k in range(0, E, 32)] for x in (gu, dn)); mx.eval(A, B); del gu, dn, a; self.ahead(l + 1)      # first out of the memory, then the next one
        def get(e): g = A[e // 32][e % 32].astype(mx.float32).reshape(2 * EW, D); return [g[:EW], g[EW:], B[e // 32][e % 32].astype(mx.float32).reshape(D, EW)]
        return get

# ---- the calculation
def model():
    import types; sys.path.insert(0, ROOT + "/third_party/mlx-lm"); v = types.ModuleType("mlx_lm._version"); v.__version__ = "0"; sys.modules["mlx_lm._version"] = v
    from mlx_lm.models.qwen4_exp import layers as Q; from mlx_lm.models.qwen4_exp.config import TextArgs; from mlx_lm.models.qwen4_exp.checkpoint import _FOLD_ONE
    return Q, TextArgs.from_dict(json.load(open(M + "/parts.json"))["config"]["text_config"]), _FOLD_ONE
def load(m, src, prefix, fold, dt):
    import mlx.core as mx, mlx.nn as nn
    st = {k[len(prefix):]: src.tensor(k) + (1 if k.endswith(fold) else 0) for k in src.T if k.startswith(prefix) and "ple_embedding" not in k}
    for k in [k for k in st if k.endswith("block_inject_weight.weight")]: n = k.replace("block_inject_weight", "input_mix_weight_down"); st[n] = np.concatenate([st[n], st.pop(k)])
    for k in st:
        if "conv1d" in k: st[k] = st[k][:, :, None]
    want = {k for k, _ in nn.utils.tree_flatten(m.parameters()) if "ngram_embedding" not in k and "switch_mlp" not in k}; assert want == set(st), want ^ set(st); m.load_weights([(k, mx.array(x).astype(dt)) for k, x in st.items()], strict=False)
def ngram_rows(items):      # which rows of the big table do these texts need?
    import mlx.core as mx
    Q, args, _ = model(); g = Q.NGramEmbedding(args, ple_layer_index=0); need = []; got = []
    class Note:
        def __init__(s, at): s.at = at
        def __call__(s, r): got.append(np.array(r).reshape(-1) + s.at); return mx.zeros((*r.shape, 1))
    g.ngram_embedding = [Note(a) for a in g._offsets.tolist()]
    for b in batches(items): got.clear(); g(mx.array(table(items, b))); need.append(np.unique(np.concatenate(got)))
    return np.unique(np.concatenate(need))
def rows():
    x = ngram_rows(json.load(open(W + "/sets.json"))["items"]); np.save(W + "/ngram-rows.npy", x); ng = np.memmap(M + "/ngram.bin", np.uint8, "r").reshape(-1, 72); B = 1 << 21
    with open(W + "/ngram-ours.bin", "wb") as f:
        for a in range(0, len(ng), B): i = x[np.searchsorted(x, a):np.searchsorted(x, a + B)]; f.write(np.array(ng[a:a + B])[i - a].tobytes() if len(i) else b"")
    assert os.path.getsize(W + "/ngram-ours.bin") == len(x) * 72; print(len(x), "rows")
def ngram():
    NR, NS = 1250028, 128; rows = np.load(W + "/ngram-rows.npy")
    print(f"{len(rows)} rows, {len(rows) * 256 / 1e9:.2f} GB to keep", flush=True); s = Orig(); D_ = W + "/ngram-done.txt"; done = set(open(D_).read().split()) if os.path.exists(D_) else set(); fd = os.open(W + "/ngram-orig.bin", os.O_RDWR | os.O_CREAT, 0o644); log = open(D_, "a"); t0 = time.time(); worst = 0
    for n in range(NS):
        if str(n) in done: continue
        a, b = np.searchsorted(rows, [n * NR, (n + 1) * NR]); x = s.raw(f"{P}layers.1.ple.ple_embedding.ngram_embedding.shard_{n}.weight").reshape(NR, 128)[rows[a:b] - n * NR]; d = off(s.o.ngrams(rows[a:b]), wide(x.tobytes()).reshape(-1, 128)); worst = max(worst, d); assert d < .2, (n, d)
        assert os.pwrite(fd, x.tobytes(), int(a) * 256) == (b - a) * 256; log.write(f"{n}\n"); log.flush()
        if n % 8 == 7: print(f"part {n + 1} of {NS}, {time.time() - t0:.0f} s, our rounding differs by at most {worst:.3f}", flush=True)
    os.fsync(fd); assert os.fstat(fd).st_size == len(rows) * 256; print("complete")
def run(kind):
    import mlx.core as mx, mlx.nn as nn
    items = json.load(open(W + "/sets.json"))["items"]; cut = int(opt("--texts", "0")); items = [i for i in items if "mmlu" not in i["kind"]][:cut] if cut else items; low = "--bf16" in sys.argv; dt = mx.bfloat16 if low else mx.float32; name = kind + ("-bf16" if low else "") + (f"-{cut}" if cut else ""); half = "--half" in sys.argv
    Q, args, fold = model(); src = Ours() if kind == "ours" else Orig(); B = batches(items); X = [table(items, b) for b in B]; nl = int(opt("--layers", str(args.num_hidden_layers))); keep = f"{W}/state-{name}.npz"; first = 0; t0 = time.time(); name += "-half" if half else ""; ho = [np.float16 if half or group(items[b[0]]) else np.float32 for b in B]      # between the layers: 32 bits for the texts (the most exact), 16 for the long texts and the questions, to fit in memory. --half: 16 for all, to see what that does
    print(f"{name}: {len(items)} rows, {sum(x.size for x in X)} tokens, {len(B)} batches", flush=True)
    if os.path.exists(keep) and kind == "orig": z = np.load(keep); first = int(z["next"]); H = [z[f"h{i}"] for i in range(len(B))]; R = list(z["routes"]); print("goes on at layer", first, flush=True); del z
    else:
        ids = np.unique(np.concatenate([x.reshape(-1) for x in X])); em = mx.array(src.take("embed_tokens.weight", ids)); H = []; R = []
        for x, o in zip(X, ho): H.append(np.array(mx.tile(em[mx.array(np.searchsorted(ids, x))], (1, 1, args.hc_count))).astype(o))
        del em
    top = 0
    if kind == "orig":
        src.last = nl
        if not os.path.exists(W + "/head-orig.npy"): np.save(W + "/head-new.npy", src.raw("lm_head.weight").reshape(-1, D)); os.rename(W + "/head-new.npy", W + "/head-orig.npy")
    def moe(self, x):      # as in the reference: 8 of 256 by score, weighed by the softmax of those 8
        s = self.gate(x.astype(mx.float32)); i = mx.argpartition(-s, self.top_k - 1, axis=-1)[..., :self.top_k]; w = mx.softmax(mx.take_along_axis(s, i, axis=-1), axis=-1); j = np.array(i).astype(np.uint8).reshape(-1, self.top_k); picks.append(j); flat = j.reshape(-1); order = np.argsort(flat, kind="stable"); at = np.searchsorted(flat[order], np.arange(E + 1)); xs = x.reshape(-1, D).astype(mx.float32); out = []
        for e in range(E):
            if at[e] < at[e + 1]: g, u, d = get(e); y = xs[mx.array(order[at[e]:at[e + 1]] // self.top_k)]; out.append((nn.silu(y @ g.T) * (y @ u.T)) @ d.T)
            if e % 16 == 15: mx.eval(out[-16:])      # not all 256 unpacked at the same time
        mx.eval(out); back = np.empty(len(order), np.int64); back[order] = np.arange(len(order)); y = mx.concatenate(out); mx.eval(y); out.clear(); y = y[mx.array(back)]; mx.eval(y); y = (y.reshape(*x.shape[:-1], self.top_k, D) * w[..., None]).sum(axis=-2).astype(x.dtype); return y + mx.sigmoid(self.shared_expert_gate(x)) * self.shared_expert(x)
    first_call = Q.GatedResidual.__call__
    def mix(self, h): mx.eval(h); y = first_call(self, h); mx.eval(y); return y      # small steps, for the same reason
    Q.GatedResidual.__call__ = mix; Q.SparseMoeBlock.__call__ = moe; mx.set_cache_limit(1 << 29); mx.set_memory_limit(5 << 30)      # above 5 GB it waits until the GPU has finished something, instead of preparing everything at once
    for l in range(first, nl):
        if kind == "orig": src.ahead(l)
        m = Q.DecoderLayer(args, layer_idx=l); m.eval(); load(m, src, f"layers.{l}.", fold, dt); get = src.layer(l); picks = []      # m.eval(): the fast kernels; those for training take 2.6 GB for 1,024 tokens
        t1 = time.time()
        if m.ple is not None:
            g = m.ple.ple_embedding; T = json.load(open(M + "/parts.json"))["tensors"]
            for k, a in (("layer_multipliers", g._mults), ("ngram_heads_vocab_sizes", g._sizes), ("ngram_heads_offsets", g._offsets)): assert T[f"layers.{l}.ple.ple_embedding.{k}"]["values"] == a.tolist(), k
            class Rows:
                def __init__(s, at): s.at = at
                def __call__(s, r): r = np.array(r); return mx.array(src.ngrams(r.reshape(-1) + s.at).reshape(*r.shape, 128)).astype(dt)
            g.ngram_embedding = [Rows(a) for a in g._offsets.tolist()]
        for i, x in enumerate(X):
            h = m(mx.array(H[i]).astype(dt), mask="causal", conv_mask=None, cache=None, ids=mx.array(x)); h = h.astype(mx.float32); mx.eval(h); a = np.array(h); top = max(top, float(np.abs(a).max())); H[i] = a.astype(ho[i])
        if "--dump" in sys.argv: np.save(f"{W}/dump-{name}-{l}.npy", H[0][0])
        R.append(np.concatenate(picks)); del m, get, h; mx.clear_cache(); assert top < 65000, "too large for 16 bits"
        print(f"layer {l}, {time.time() - t0:.0f} s (calculating {time.time() - t1:.0f}), largest state {top:.0f}, most GPU memory {mx.get_peak_memory() / 1e9:.1f} GB", flush=True)
        if kind == "orig":
            json.dump(src.report, open(W + f"/report-orig-from-{first}.json", "w")); need = sum(h.nbytes for h in H)
            if l % 8 == 7 and l < nl - 1:
                have = shutil.disk_usage(W).free + (os.path.getsize(keep) if os.path.exists(keep) else 0)
                if have < need + 5e9: print(f"state not saved: {have / 1e9:.1f} GB free, {need / 1e9 + 5:.1f} wanted", flush=True)
                else:
                    if os.path.exists(keep): os.remove(keep)
                    np.savez(keep + ".tmp.npz", next=l + 1, routes=np.stack(R), **{f"h{i}": h for i, h in enumerate(H)}); os.rename(keep + ".tmp.npz", keep)
    m = Q.GatedResidual(args, use_combine=False); load(m, src, "hyper_connection_mixer.", fold, dt); Y = [None] * len(items); S = [None] * len(items); at = 0
    for b, x, h in zip(B, X, H):
        y = np.array(m(mx.array(h).astype(dt)).astype(mx.float32))
        for r, n in enumerate(b): k = len(items[n]["ids"]); f = items[n]["first"]; Y[n] = y[r, f:k]; S[n] = np.stack([q[at + r * x.shape[1] + f:at + r * x.shape[1] + k] for q in R], 1)
        at += x.size
    np.savez(f"{W}/y-{name}.npz", y=np.concatenate(Y), picks=np.concatenate(S))
    if kind == "orig" and os.path.exists(keep): os.remove(keep)
    print(f"ready, {time.time() - t0:.0f} s", flush=True)

# ---- the comparison: p = the first model (the original; or our files in 32 bits, for the yardstick), q = the other one
def score(which="ours", base="orig"):
    import mlx.core as mx, math
    J = json.load(open(W + "/sets.json")); items = J["items"]; cut = int(opt("--texts", "0")); items = items[:cut] if cut else items; n = sum(len(i["ids"]) - i["first"] for i in items); A, C = ({k: z[k][:n] for k in ("y", "picks")} for z in (np.load(f"{W}/y-{f}.npz") for f in (base, which))); assert len(A["y"]) == len(C["y"]) == n; rng = np.random.default_rng(1)
    src = Ours(); ours = mx.array(np.concatenate([src.rows("lm_head.weight", a, min(16384, 248320 - a)) for a in range(0, 248320, 16384)])); orig = mx.array(np.load(W + "/head-orig.npy")).view(mx.bfloat16).astype(mx.float32) if base.startswith("orig") else None; mx.eval(ours, orig) if orig is not None else mx.eval(ours)
    ha, hb = orig if base.startswith("orig") else ours, orig if which.startswith("orig") else ours; nxt = np.concatenate([i["ids"][i["first"] + 1:] + [0] for i in items]); let = mx.array(J["letters"]); N = ("kl", "same", "pa", "pb", "five", "la", "lb", "both", "sure", "head"); V = {k: [] for k in N}; soft = lambda z: z - mx.logsumexp(z, axis=-1, keepdims=True)
    for a in range(0, n, 256):
        y = mx.array(A["y"][a:a + 256]); p, q = soft(y @ ha.T), soft(mx.array(C["y"][a:a + 256]) @ hb.T); t = mx.array(nxt[a:a + 256])[:, None]; P_ = mx.exp(p); first = p.argmax(-1)
        v = [(P_ * (p - q)).sum(-1), first == q.argmax(-1), mx.take_along_axis(p, t, -1)[:, 0], mx.take_along_axis(q, t, -1)[:, 0], (mx.argpartition(-q, 4, axis=-1)[:, :5] == first[:, None]).any(-1), p[:, let], q[:, let], mx.minimum(P_, mx.exp(q)).sum(-1), P_.max(-1), (P_ * (p - soft(y @ ours.T))).sum(-1) if orig is not None else mx.zeros(len(y))]; mx.eval(v)
        for k, x in zip(N, v): V[k].append(np.array(x))
    V = {k: np.concatenate(v) for k, v in V.items()}; name = f"{which}-{base}" + (f"-{cut}" if cut else ""); np.savez(f"{W}/score-{name}.npz", **V); at = 0; G, Mq, out = {}, {}, {}
    def agree(s): x, y = A["picks"][s], C["picks"][s]; return float((x[:, :, :, None] == y[:, :, None, :]).any(-1).mean())      # share of the experts that both choose
    def range95(x): x = np.asarray(x, float); b = x[rng.integers(0, len(x), (10000, len(x)))].mean(1); return [float(v) for v in np.percentile(b, (2.5, 97.5))]      # by drawing whole texts or questions again
    for i in items:
        k = len(i["ids"]) - i["first"]; mm = "mmlu" in i["kind"]; s = slice(at, at + k - (not mm)); at += k; (Mq if mm else G).setdefault(i["kind"], []).append((s, i))      # the last place of a text has no next word
    print(f"\n{which} against {base}" + (f", first {cut} texts" if cut else "") + "; between brackets the 95% range\n")
    def show(k, v):
        ix = np.concatenate([np.arange(s.start, s.stop) for s, _ in v]); per = lambda f: [f(s) for s, _ in v]; d = per(lambda s: (V["pa"][s] - V["pb"][s]).mean()); kl = per(lambda s: V["kl"][s].mean()); sm = per(lambda s: V["same"][s].mean()); sure = V["sure"][ix]; o = out[k] = {"texts": len(v), "places": len(ix), "kl": float(np.mean(kl)), "kl95": range95(kl), "kl_percentiles_50_90_99_99.9_max": [float(x) for x in (*np.percentile(V["kl"][ix], (50, 90, 99, 99.9)), V["kl"][ix].max())], "same_first": float(np.mean(sm)), "same_first95": range95(sm), "in_top5": float(V["five"][ix].mean()), "overlap": float(V["both"][ix].mean()), "same_first_when_over_90%_sure": float(V["same"][ix][sure > .9].mean()), "share_over_90%_sure": float((sure > .9).mean()), "ppl": [float(np.exp(-V[x][ix].mean())) for x in ("pa", "pb")], "ppl_change": float(np.expm1(np.mean(d))), "ppl_change95": [float(np.expm1(x)) for x in range95(d)], "kl_of_the_rounded_head_alone": float(V["head"][ix].mean()), "same_experts": float(np.mean(per(agree)))}
        print(f"{k:<16}{len(ix):>7} places  KL {o['kl']:.4f} [{o['kl95'][0]:.4f}-{o['kl95'][1]:.4f}], median {o['kl_percentiles_50_90_99_99.9_max'][0]:.4f}, 99% {o['kl_percentiles_50_90_99_99.9_max'][2]:.3f} | same first word {o['same_first']:.1%} (when over 90% sure {o['same_first_when_over_90%_sure']:.2%}), in top 5 {o['in_top5']:.2%}, overlap {o['overlap']:.1%} | perplexity {o['ppl'][0]:.3f} -> {o['ppl'][1]:.3f}, {o['ppl_change']:+.2%} [{o['ppl_change95'][0]:+.2%} {o['ppl_change95'][1]:+.2%}] | same experts {o['same_experts']:.1%}, KL of the head alone {o['kl_of_the_rounded_head_alone']:.4f}")
    show("neutral texts", [x for k in ("english", "dutch", "code", "math") for x in G.get(k, [])])      # not the own answers: our rounded model wrote those, so their perplexity is on its side
    for k, v in G.items(): show(k, v)
    for k, v in Mq.items():
        la, lb = (np.stack([V[x][s][0] for s, _ in v]) for x in ("la", "lb")); w = np.array([i["answer"] for _, i in v]); ra, rb = la.argmax(1) == w, lb.argmax(1) == w; good = lambda l: l[np.arange(len(w)), w] - np.log(np.exp(l).sum(1)); d = good(lb) - good(la); x, y = int((ra & ~rb).sum()), int((rb & ~ra).sum()); m = x + y; pv = min(1, 2 * sum(math.comb(m, j) for j in range(min(x, y) + 1)) / 2 ** m) if m else 1; o = out[k] = {"questions": len(v), "right": [float(ra.mean()), float(rb.mean())], "change95": range95(rb * 1. - ra), "same_letter": float((la.argmax(1) == lb.argmax(1)).mean()), "only_first_right": x, "only_second_right": y, "mcnemar_p": pv, "change_logp_right_letter": float(d.mean()), "change_logp95": range95(d), "chance_on_letters": [float(np.exp(l).sum(1).mean()) for l in (la, lb)]}
        print(f"{k:<16}{len(v)} questions  right {o['right'][0]:.1%} -> {o['right'][1]:.1%}, change [{o['change95'][0]:+.1%} {o['change95'][1]:+.1%}] | same letter {o['same_letter']:.1%}, only the first right {x}, only the second {y} (p = {pv:.2f}) | log chance of the right letter {o['change_logp_right_letter']:+.4f} [{o['change_logp95'][0]:+.4f} {o['change_logp95'][1]:+.4f}] | chance on the four letters {o['chance_on_letters'][0]:.1%} / {o['chance_on_letters'][1]:.1%}")
    json.dump(out, open(f"{W}/score-{name}.json", "w"), indent=1)
if __name__ == "__main__":
    c = sys.argv[1]; sets() if c == "sets" else rows() if c == "rows" else ngram() if c == "ngram" else run(sys.argv[2]) if c == "run" else score(*[a for a in sys.argv[2:4] if not a.startswith("--") and not a.isdigit()])
