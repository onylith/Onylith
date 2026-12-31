# What in this engine is not ours

Onylith's own terms (`LICENSE` and `LICENSE-INTERNAL-USE.md`) do not apply to the parts listed under "Weights", "Code and close derivations in the engine" and "In the release package": those stay under the licence named. Some files named below are only in the author's own work folder and are not published.

The engine itself (C++, Metal kernels, file format, quantizer, tokenizer, server) was written for this project. Below: what it takes from others. Licence texts are in `licences/` and next to the weights. This list was made by reading the source side by side with the projects named (2026-12-24); it is not legal advice.

## Weights
| Our file | From | Licence |
|---|---|---|
| models/own/gemma26-heretic | coder3101/gemma-4-26B-A4B-it-heretic @ d096af50, an edited google/gemma-4-26B-A4B-it; re-quantized by us | Apache-2.0 (model cards; no licence file in the repositories) |
| models/own/gemma26-heretic-draft | google/gemma-4-26B-A4B-it-assistant @ 6e5aaaf4; re-quantized | Apache-2.0 (model card) |
| models/own/ornith9-uncensored | OBLITERATUS/Ornith-1.5-9B-OBLITERATED @ 82df4702, from ornith-ai/Ornith-1.5-9B; re-quantized | MIT (model cards; no copyright line found) |
| models/own/ornith9-flash | ornith-ai/Ornith-1.5-9B-DFlash (revision not recorded) | MIT (model card) |
| models/own/qwen4-unbound | **Qwen4-35B-A3B-Unbound by nokeep** (https://nokeep.ai), @ 3aaa02a2, from Qwen/Qwen4-35B-A3B; re-quantized | Apache-2.0; keep its NOTICE. Offered to others: name nokeep with a link |
| models/own/qwen4-flash | incoai/Qwen4-35B-A3B-DFlash2 @ c5a91526, a finetune of RadixArk/Qwen4-35B-A3B-Dflash2; re-quantized | Apache-2.0, Copyright 2026 RadixArk |
| models/own/minicpm5-unbound | **MiniCPM5-15B-A2.5B-Unbound by nokeep** (https://nokeep.ai), @ c50fb7da, from openbmb/MiniCPM5-15B-A2.5B; re-quantized | Apache-2.0; its NOTICE is kept next to the weights |
| models/own/mistral5-unbound, models/own/mistral5-draft | **Mistral-5-Nano-95B-A7B-Unbound by nokeep** (https://nokeep.ai), @ 920aa506, from Mistral AI's Mistral 5 Nano; the experts are the published numbers in our file layout, the rest re-quantized; mistral5-draft is the model's own guessing head | Mistral 5 Ecosystem Open-Weight License (licences/Mistral-5-Ecosystem-Open-Weight.md; it has conditions of its own, read it before passing the files on); NOTICE next to the weights |
| models/own/tokenizer*.bin | the tokenizers of Gemma 4, Ornith 1.5 and Qwen4 (source revisions not recorded), MiniCPM5 (@ c50fb7da), Mistral 5 Nano (@ 920aa506) | Apache-2.0, MIT, Apache-2.0, Apache-2.0 (model cards); Mistral: the Mistral 5 Ecosystem Open-Weight License, 2026 - Mistral (licences/Mistral-5-Ecosystem-Open-Weight.md, NOTICE-Mistral5-Unbound.txt) |

## Code and close derivations in the engine
| What | From | Licence |
|---|---|---|
| kernels `wide`, `wide8` | design of mlx-dspark's skinny_qmm.py; code-to-half conversion of llama.cpp | MIT erahim3; MIT ggml |
| src/chatml4.h | port of encoding_qwen4.py | Apache-2.0, Alibaba Cloud |
| src/chatml.h | chat template of the Qwen family (Alibaba Cloud), with its literal tool instruction, as shipped with Ornith 1.5 | Apache-2.0 (Qwen); MIT (Ornith), by their model cards |
| Gemma template in src/text.h | chat template of Google | Apache-2.0 (model card) |
| src/mistral5.h | port to C++ of llama.cpp's models/templates/mistralai-NemoChonk.jinja | MIT ggml |
| kernel `wide_mm` in src/wide.metal | adapted from TUFF's tensorops.metal: the same steps in the same order; changed: weight format, no bias, float output, inputs padded beforehand | Apache-2.0, Copyright 2026 Rex Hall |
| src/minicpm.h | chat template of MiniCPM5, with its literal tool instruction | Apache-2.0, OpenBMB / ModelBest |
| scale search in src/requant.cpp | ggml make_qx_quants | MIT ggml |

## Ideas and algorithms, own code

This table only gives credit for ideas. The code is our own and falls under `LICENSE`.

| What | From |
|---|---|
| Matrix tiles, nibble unpacking, number format (Q4_0) | llama.cpp / ggml, MIT |
| Two-pass experts and attention; top 8 by ranks; reading experts ahead with the next router | TUFF, Apache-2.0; MLX, MIT |
| One read of the keys for all heads that share them | mlx-dspark, MIT |
| Prompt kernel `delta_run8`: 8 columns per SIMD group | TUFF (gdn.metal), Apache-2.0; own code, close to the design. (For `wide_mm` see the table above; its multiplication is Apple's `matmul2d` from the Metal shading library that comes with macOS; without it the engine uses its own kernel `mm`.) |
| The CPU computes part of the large products while a prompt is read (src/share.h) | mlx-dspark, MIT; the split by output columns and the hand-over are ours. The CPU's product is `cblas_sgemm` from Apple's Accelerate |
| Experts that are needed are read before guessed ones, wrong guesses are taken back; the expert step split into those present and those on the way | Splash (Inco AI) and Magnitude, both Apache-2.0; own code |
| Rows of the n-gram table read on a thread of their own | Splash, Apache-2.0 |
| Qwen4: a small bonus in the router for experts that are in memory, while the best 4 of a token are always taken | Splash (Inco AI), Apache-2.0; own code |
| CPU and GPU sharing memory inside a running command buffer (kernel `hold`, router tags) | MLX fence, MIT. Using it to keep the GPU's clock up is our own; no earlier source was looked for thoroughly |
| DFlash and DFlash2 | z-lab, MIT; Inco AI; checked against llama.cpp and oMLX |
| Qwen4 structure, n-gram hash, sparse attention rule | Apple's mlx-lm, MIT |
| Forward passes of Gemma 4, Ornith and MiniCPM5, sampling order | Hugging Face Transformers, Apache-2.0 |
| Mistral 5 Nano structure (three streams, sparse attention, routers) | mlx-lm pull request 2203, MIT, and llama.cpp, MIT; own kernels (src/nemo.metal) |
| 4-bit rounding that looks at real inputs (tools/gptq_mistral5.py) | method GPTQ, Frantar and others 2022; own code |
| Leaving out experts that are not in memory and matter little (fast mode of Mistral) | not a new idea: published in similar forms, among others arXiv 2412.00099 (Skliar), KTransformers and BuddyMoE; own rule by rank, own code |
| Guessing with the head the model was trained with (src/mtp.h) | multi-token prediction as published by Mistral with the weights; own code; the order of its inputs was found by trying |
| An end to thinking after a number of tokens | "budget forcing" from s1 (Muennighoff and others 2025); own code |
| Prompt kernels `pairs_up` and `pairs_down`: one unpacking of an expert's weights shared by up to 128 tokens; `mix_up`: the sum of the streams made inside the product | the ideas are Strata's "ragged tiles" and `qmm_hc_up` (Niko1221/Strata pull request 10794, MIT); own code, own way of cutting; the multiplication is Apple's `matmul2d` |
| Restart points inside a long prompt of Qwen4: shortly before its end, and where it parts from an earlier one | the idea is TensorSharp's (zhongkaifu/TensorSharp, BSD-3) and Gufo's (gufo-org/gufo, MIT); own code, own file format |
| A launcher with a live screen next to the server (`./onylith`) | the idea is Strata's (Niko1221/Strata, MIT); own code |
| A statistics page served by the engine: live speed with a line of 60 s, where the experts came from, recent requests (`--stats on`) | the idea is Basalt's (jesdga95/basalt, MIT); own code |
| Limiting a draft model's output to common tokens | known relatives: mlx-dspark's draft_vocab_size, DynaSpec, SpecVocab; the way without a fixed list is ours |

## In the release package
| What | From | Licence |
|---|---|---|
| bench/prompts/prompts.json, the long reading texts (`./onylith bench`) | WikiText-2 (https://huggingface.co/datasets/Salesforce/wikitext), made from articles of the English Wikipedia by their authors; titles in bench/prompts/README.md | CC BY-SA 3.0 (https://creativecommons.org/licenses/by-sa/3.0/); cut into pieces by us, a number put in front and a question behind, otherwise unchanged |
| extra/qwen4-unbound/ahead.bin | learned by us from Qwen4-35B-A3B-Unbound by nokeep (https://nokeep.ai) | made from a model under Apache-2.0; its NOTICE is in licences/ |

## Only in tests and measurements, not part of the engine
Transformers, tokenizers, PyTorch, NumPy, Jinja, mlx-lm; WikiText-2 (CC BY-SA 3.0 / GFDL) in the reading prompts; mlx-lm source code in tests/ref-qwen4/edit_9000.json; the rival programs under third_party/.
