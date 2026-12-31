# What rounding costs

The raw results behind [the rounding part of docs/BENCHMARKS.md](../../docs/BENCHMARKS.md#what-rounding-to-4-bits-costs-qwen4-35b). The program is [`tools/loss_qwen4.py`](../../tools/loss_qwen4.py). Measured on 31 December 2026 on an iMac M4 with 16 GB.

It runs the same calculation twice: with the weights of the [original](https://huggingface.co/nokeepai/Qwen4-35B-A3B-Unbound/tree/3aaa02a2a26c3e6947b9dfb32b15f5d08ade9e87) (16 bits) and with [our files](https://huggingface.co/onylith) (mostly 4 bits). Both use Apple's layers from [mlx-lm](https://github.com/ml-explore/mlx-lm), not our own engine. Only the experts are calculated by the program itself, in the same way for both. So only the rounding differs.

The texts: 20 random pieces of 1,024 tokens per kind, and four longer ones of 8,192, one of each kind. Only the second half of a piece counts. The Dutch articles are those of more than 1,200 characters, cut off at 4,000. The 95% intervals are made by drawing whole pieces or questions again; from only four longer texts such an interval is not reliable.

| File in `results/` | What it holds |
| --- | --- |
| `rounded-against-original.json` | our files compared with the original |
| `noise-16bit-arithmetic.json` | our files compared with themselves, calculated once with 32-bit and once with 16-bit numbers (the experts and the output layer stayed in 32 bits) |
| `noise-16bit-states.json` | the same, with only the numbers between the layers in 16 bits (100 texts, no questions) |
| `questions.json` | per MMLU question: the right letter and the letters chosen. The `id` is the `sample_id` in Global-MMLU |

For the longer texts and the questions, the numbers between the layers were kept in 16 bits in every run, also in the main comparison, to fit in memory. It is the same for both sides.

`own answers` in these files are texts that our rounded model wrote itself. That makes its perplexity look better than the original's (-11%), so we do not count them in any total. The KL divergence is higher there than in the other kinds: 0.132.

## Repeat it

This is a tool for people who know their way around Python, not a finished product. It downloads about 114 GB, of which it keeps about 4 GB, and our own files are another 31.8 GB. Keep at least 12 GB free: otherwise `run orig` cannot save where it was, and starts again after a stop. It took about 2.5 hours here. We wrote these steps down afterwards and did not go through them again on an empty computer.

1. Clone this repository and build it: `xcode-select --install`, then `./build.sh`. Get our files with `./onylith get qwen4`, and copy the list of their parts: `cp bench/rounding/parts.json models/own/qwen4-unbound/`.
2. Get mlx-lm at commit `bd0c171d51c5791b9640688ae23b915cf3fdf4b5` in `third_party/mlx-lm` and, for the texts with code, llama.cpp at commit `868803eb50d0c014f8c68a6ab94a877e90920416` in `third_party/llama.cpp`.
3. Python 3.12 with these packages, in the versions used here: mlx 0.33.0, transformers 5.27.1, tokenizers 0.23.3, jinja2 3.1.6, pyarrow 27.0.0, numpy 2.5.5.
4. Put `tokenizer.json` and `chat_template.jinja` of the original in `models/ref-qwen4`.
5. Put the texts in place:

| File | Source |
| --- | --- |
| `bench/data/wikitext-2-raw/wiki.test.raw` | [WikiText-2 (raw)](https://huggingface.co/datasets/ggml-org/ci/resolve/main/wikitext-2-raw-v1.zip), test part |
| `.cache/loss/sets/en.parquet`, `nl.parquet` | [Global-MMLU](https://huggingface.co/datasets/CohereLabs/Global-MMLU/tree/0e619dbeb34206cd48705a1a0ea7fb21cae09993), test parts `en` and `nl` |
| `.cache/loss/sets/gsm8k.parquet` | [GSM8K](https://huggingface.co/datasets/openai/gsm8k/tree/740312add88f781978c0658806c59bc2815b9866), test part of `main` |
| `.cache/loss/sets/wiki_nl_0.json`, `_100`, `_200`, `_300` | 100 rows each of [Wikipedia](https://huggingface.co/datasets/wikimedia/wikipedia), `20231101.nl`, from row 5,000, 205,000, 405,000 and 605,000, as the [rows API](https://huggingface.co/docs/dataset-viewer/rows) gives them |

Then, one at a time:

```sh
python tools/loss_qwen4.py sets
python tools/loss_qwen4.py rows
python tools/loss_qwen4.py ngram            # 41 GB to download
python tools/loss_qwen4.py run ours
python tools/loss_qwen4.py run orig         # 73 GB to download
python tools/loss_qwen4.py score ours orig
python tools/loss_qwen4.py run ours --bf16  # the noise
python tools/loss_qwen4.py score ours-bf16 ours
python tools/loss_qwen4.py run ours --half --texts 80
python tools/loss_qwen4.py score ours-80-half ours --texts 80
```

We used `--texts 100` in the last two, because of our 20 own answers. Without those saved answers, the program leaves that kind of text out and draws other MMLU questions. Which questions we used is in `questions.json`.
