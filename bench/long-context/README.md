# Long-context tests

The scripts and raw results behind the long-context part of [docs/BENCHMARKS.md](../../docs/BENCHMARKS.md). They were made for Qwen4 35B on an iMac M4 with 16 GB, Onylith 1.2.0, 30 December 2026.

| File | What it does |
| --- | --- |
| `conversation.py` | one conversation that grows to about 463,000 tokens; at five depths it measures prompt processing, TTFT and generation |
| `questions.py`, `items.py` | 50 made-up facts in one text, and 30 questions about them |
| `score.py` | judges saved answers again |
| `results/` | the raw results: `llama-benchy-*.json`, `conversation.json`, `questions-*.json` (the number is the prompt length in tokens) |

## Repeat it

Versions after 1.2.3 let Qwen4 prefer experts in memory at every length, so a newer version gives other speeds and sometimes other words. `ENGINE_LEAN=0` turns that off, but then also beyond 200,000 tokens, where 1.2.0 had it on.

The text is the first 2,200,000 characters of the validation and training parts of WikiText-2 (raw), one after the other: English Wikipedia, by its authors, under [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). It is not in this repository. With the unpacked data set `wikitext-2-raw` in this folder:

```sh
python3 -c "w=open('wikitext-2-raw/wiki.valid.raw').read()+open('wikitext-2-raw/wiki.train.raw').read(); open('wiki.txt','w').write(w[:2200000])"
```

Start the server in one window: `onylith server qwen4 --port 18080`. Then, one at a time, in this folder:

```sh
python3 conversation.py              # about 27 minutes
python3 questions.py short 48000     # about 2 minutes
python3 questions.py middle 569000   # about 8 minutes
python3 questions.py long 2050000    # about 27 minutes
python3 score.py short middle long
```
