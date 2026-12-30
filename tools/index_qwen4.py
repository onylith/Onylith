# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
"""Writes index.json (what the engine reads) from parts.json (what convert_qwen4.py wrote): the sizes come from the model's own config.  index_qwen4.py MODEL_DIR [--check]
--check: compare with the index.json that is there, write nothing."""
import json, os, sys
d = sys.argv[1]; P = json.load(open(d + "/parts.json")); c = P["config"]["text_config"]; n = c["num_hidden_layers"]; k = c["full_attention_interval"]; hd = c["head_dim"]; r = c["rope_parameters"]
kinds = ["full" if t == "full_attention" else "delta" for t in c["layer_types"]]; pattern = kinds[:k]; assert kinds == [pattern[i % k] for i in range(n)], "the layers do not repeat"
assert (c["hc_count"], c["num_experts_per_tok"], c["indexer_n_heads"], c["indexer_head_dim"], c["indexer_kv_heads"], c["indexer_budget"], c["indexer_compress_ratio"], c["output_gate_type"]) == (4, 8, 4, 128, 1, 2048, 4, "sigmoid"), "the engine has these sizes built in"
W, D = c["moe_intermediate_size"], c["hidden_size"]; stride = 3 * W * D // 2 + 3 * W * D // 16; stride = (stride + 16383) // 16384 * 16384
arch = {"name": "qwen4-35b-a3b", "dim": D, "vocab": P["tensors"]["lm_head.weight"]["shape"][0], "layers": n, "heads": c["num_attention_heads"], "pattern": pattern,
        "mix": {"full": {"hd": hd, "kv": c["num_key_value_heads"], "rotate": int(hd * r["partial_rotary_factor"]) // 2, "window": 0, "theta": r["rope_theta"], "own_v": 1, "gate": 1, "v_norm": 0},
                "delta": {"key_heads": c["linear_num_key_heads"], "value_heads": c["linear_num_value_heads"], "hd": c["linear_key_head_dim"], "conv": c["linear_conv_kernel_dim"]}},
        "dense": 0, "experts": {"n": c["num_experts"], "width": W, "stride": stride}, "shared": c["shared_expert_intermediate_size"], "ngram": {"layer": c["ple_layer_ids"][0] - 1, "eos": c["eos_token_id"]},
        "norms": "hyper", "act": c["hidden_act"], "softcap": 0, "head": "lm_head.weight", "stop": [248046, c["eos_token_id"]], "text": "chatml4"}      # 248046: <|im_end|>
new = {"model": arch["name"], "base": P["base"], "size": P["size"], "arch": arch, "tensors": P["tensors"]}
if "--check" in sys.argv:
    old = json.load(open(d + "/index.json")); bad = [(k, old.get(k), new[k]) for k in new if k != "tensors" and old.get(k) != new[k]] + [k for k in set(old["tensors"]) ^ set(new["tensors"])] + [k for k in new["tensors"] if k in old["tensors"] and old["tensors"][k] != new["tensors"][k]]
    print("same as index.json" if not bad else f"{len(bad)} differences: {bad[:4]}"); sys.exit(bool(bad))
json.dump(new, open(d + "/index.tmp", "w")); os.rename(d + "/index.tmp", d + "/index.json"); print("wrote", d + "/index.json")
