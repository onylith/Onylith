# Benchmarks

**Measured on:** iMac M4 (10-core CPU, 10-core GPU), 16 GB of memory, 500 GB internal SSD, macOS 26.3, 25 to 31 December 2026. Nothing here was measured on another Mac.

The words are the usual ones:

- **Prompt processing** (also called prefill): how fast the model reads what you give it, in tokens per second (tok/s).
- **Generation** (also called decode): how fast it writes the answer, without the first token.
- **TTFT**, time to first token: the seconds between sending the question and the first word of the answer.
- **Context**: how many tokens are already in the chat. A token is about three quarters of an English word.

## Speed per model

Short context. All models are converted to about 4 bits per weight, and all but MiniCPM5 guess ahead with a small draft model (speculative decoding).

| Model | Prompt processing (tok/s) | Generation (tok/s) | TTFT, follow-up question (s) | TTFT, after a restart (s) |
| --- | ---: | ---: | ---: | ---: |
| **Qwen4 35B** | 401 | 77 | 0.5 | 0.3 |
| **Gemma 4 26B** | 358 | 54 | 0.4 | 0.6 |
| **Ornith 1.5 9B** | 231 | 53 | 0.5 | 0.2 |
| **MiniCPM5 15B** | 415 | 44 | 0.3 | 0.1 |
| **Mistral 5 Nano 95B**, fast mode | 143 | 22 | 3.5 | 3.3 |

- Prompt processing: a new prompt of about 4,100 tokens.
- Generation: the mean of six kinds of text, see the next table.
- TTFT: on a chat that was read before, from memory or, after a restart, from the SSD. Mistral thinks briefly first; its three runs ranged from 3.0 to 3.9 s for the follow-up question.

### Generation per kind of text (tok/s)

| Model | Code | JSON | Story | Editing code | Notes to JSON | Dutch | Mean |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| **Qwen4 35B** | 77 | 98 | 43 | 106 | 105 | 36 | **77** |
| **Gemma 4 26B** | 60 | 60 | 40 | 62 | 59 | 43 | **54** |
| **Ornith 1.5 9B** | 43 | 58 | 29 | 87 | 79 | 19 | **53** |
| **MiniCPM5 15B** | 45 | 45 | 45 | 43 | 44 | 44 | **44** |
| **Mistral 5 Nano 95B**, fast mode | - | - | - | - | - | - | **22** |

The columns differ because of the guessing ahead: code and lists are easier to guess than a story.

### Conditions

- Three runs; each figure is the median.
- Context size 16,384, temperature 0, thinking off. Mistral always thinks briefly: at most about 100 tokens when generation was measured, and about 200 (the older limit) for the other columns.
- Through the server, as another program would use it. Nothing moved on the screen, except during the Mistral measurements: there it was not quite still, which can cost some speed.
- Qwen4: generation was measured with the engine of 1.3.0, on 31 December, and the other columns with that of 1.0.0, on 28 December. The other models were measured with slightly older versions: Gemma, Ornith and MiniCPM5 on 25 December, Mistral on 26 December.
- Gemma's figure for the story differed by more than 10% between the runs.

## Speed at long context, Qwen4 35B

Onylith 1.2.0, context size 500,000, thinking off, one request at a time, 30 December 2026. At the end of the conversation of 463,248 tokens below, the engine used 12.3 GB of memory. [Scripts and raw results](https://github.com/onylith/Onylith/tree/main/bench/long-context).

In that version Qwen4 [preferred experts in memory](#preferring-experts-in-memory) only from 200,000 tokens on. Since 1.3.0 it always does, so below that length generation can now be faster than in these figures; that was not measured again.

### With llama-benchy

[llama-benchy](https://github.com/eugr/llama-benchy) 0.4.0, from another computer on the same network (about 10 ms away), at the server's usual temperature of 1:

```sh
llama-benchy --base-url http://127.0.0.1:18080/v1 --model onylith/qwen4-35b-a3b --served-model-name qwen4-35b-a3b \
  --pp 2048 --tg 256 --enable-prefix-caching --runs 3 --depth 0 4096 16384 32768
```

65,536 was run with `--runs 2` and 131,072 with `--runs 1`, because reading takes so long.

Each row is a new question of 2,048 tokens behind a context that was read before (`pp2048 @ d...` and `tg256 @ d...`). "Reading the context" is the speed at which that context itself was read, once.

| Context (tokens) | Reading the context (tok/s) | Prompt processing (tok/s) | TTFT (s) | Generation (tok/s) | Lowest to highest | Runs |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 | - | 412 | 4.98 | 33.5 | 32.9 to 39.0 | 3 |
| 4,096 | 388 | 347 | 5.92 | 35.5 | 35.4 to 35.7 | 3 |
| 16,384 | 364 | 332 | 6.18 | 37.4 | 34.0 to 85.5 | 3 |
| 32,768 | 362 | 320 | 6.41 | 33.4 | 31.0 to 36.5 | 3 |
| 65,536 | 354 | 313 | 6.55 | 33.4 | 32.9 to 34.0 | 2 |
| 131,072 | 345 | 292 | 7.02 | 31.9 | - | 1 |

- Medians. llama-benchy itself prints means; its own output is in the raw results.
- **We do not use llama-benchy's own prompt speed.** Our server sends an empty first message before it starts to read, and llama-benchy takes that for the first answer: it then reports anything from 11,000 to 750,000 tok/s. The figures here are the prompt tokens divided by the time to the first real word (`e2e_ttft`), less the network delay.
- Its questions continue a story, which is hard to guess ahead. That is one reason why generation is lower here than in the first table, also without any context.

### One conversation that keeps growing

Temperature 0, one run, from the same other computer. At each depth a new piece of Wikipedia is added, followed by three short questions with answers of 200 tokens.

| Context (tokens) | New tokens | Prompt processing (tok/s) | TTFT, next question (s) | Generation (tok/s) | Code | Story | Dutch |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 32,907 | 32,907 | 366 | 0.8 to 1.0 | 34.6 | 46.0 | 32.0 | 29.6 |
| 129,837 | 96,931 | 340 | 1.0 to 1.3 | 32.8 | 45.1 | 29.3 | 28.3 |
| 256,233 | 126,397 | 321 | 1.0 to 1.4 | 36.6 | 59.1 | 32.8 | 29.0 |
| 383,103 | 126,871 | 306 | 1.2 to 1.6 | 33.2 | 54.8 | 29.5 | 26.2 |
| 463,248 | 80,146 | 292 | 1.3 to 1.5 | 32.8 | 52.7 | 28.1 | 27.0 |

- Prompt processing covers only the new tokens of that row. All 463,252 together took 24.3 minutes (318 tok/s).
- Generation is all tokens of the three answers divided by all the time they took. It is lower than in the first table because the easier lists and JSON are not in it, and because a long chat leaves less memory for experts.
- At the end it found all ten codes that were hidden in the text.

### One text of 474,529 tokens

Temperature 0, one run: a text from Wikipedia with ten hidden codes, one question for all ten, and then five answers of 250 tokens to other questions.

| Context (tokens) | Prompt processing (tok/s) | Time to read, once | TTFT, next question (s) | Generation (tok/s) | Codes found |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 474,529 | 317 | 25.0 min | 1.4 to 2.0 | 37.6 | 10/10 |

Per answer: code 58, story 31, Dutch 27, JSON 64 and what the text is about 33 tok/s.

## Questions about a long text, Qwen4 35B

Our own test, not a standard benchmark. In a text from Wikipedia we put 50 made-up facts, spread evenly, and asked the same 30 questions at three lengths. Some answers are literally in the text; others are worded differently, need two facts from different places, or changed later in the text. For six questions the right answer is that the text does not say it.

| Prompt (tokens) | Correct | Answer is in the text | Answer is not in the text |
| ---: | ---: | ---: | ---: |
| 12,596 | 30/30 | 24/24 | 6/6 |
| 132,495 | 28/30 | 22/24 | 6/6 |
| 469,373 | 26/30 | 21/24 | 5/6 |

- Onylith 1.2.0, one text, one run per length, temperature 0, thinking off, judged by a list of words per question. We made some of those lists wider after seeing the answers, because they rejected correct ones; the questions stayed the same.
- **30 questions is a small sample.** The differences between the rows can be chance, so this proves neither a decline nor that there is none. The figures cannot be compared with those of RULER, NoLiMa or LongBench.
- The mistakes at 469,373 tokens: two questions that need two facts, one that also needs outside knowledge (the Semperoper is in Dresden), and one about a tower that the text does not mention.
- The same questions at 132,495 tokens with the context in 16 bits instead of 4: also 28/30, with the same two mistakes. At 469,373 tokens 16 bits do not fit in the memory, so there we could not compare.
- In two answers at 469,373 tokens that counted as correct, something was not right: one gave a wrong order first and then corrected itself, and one had two people the wrong way round in a remark that was not asked for.
- [Questions, answers and scripts](https://github.com/onylith/Onylith/tree/main/bench/long-context).

## What the long context costs, Qwen4 35B

### Speed in short chats

Hardly any difference. Version 1.2.0 with a context size of 500,000 against 1.1.0 with 16,384; short questions, 250 tokens, two runs in turn, always the same words:

| Generation (tok/s) | 1.1.0 | 1.2.0 |
| --- | ---: | ---: |
| Story, temperature 0 / 1 | 39.1 / 39.1 | 39.2 / 39.6 |
| Dutch, temperature 0 / 1 | 33.2 / 31.5 | 33.6 / 32.8 |
| Code, temperature 0 / 1 | 52.6 / 50.9 | 50.7 / 51.3 |

In that version Qwen4 was a little faster with less room: with 200,000 tokens up to 3% for a story and Dutch, and 8% for code.

### Context in 4 bits instead of 16 (KV cache)

Beyond 16,384 tokens the context is kept with 4 bits per number, so that more experts fit in memory. How well the model predicts a text of 8,191 tokens, with the small form from token 2,048 on. The figure is the average negative log-likelihood per token; lower is better:

| Text | 16 bits | 4 bits | Difference |
| --- | ---: | ---: | ---: |
| English (Wikipedia) | 1.7875 | 1.7868 | -0.0007 ± 0.0025 |
| Code | 0.5951 | 0.5945 | -0.0006 ± 0.0020 |
| Dutch | 1.6567 | 1.6634 | +0.0067 ± 0.0029 |

So no difference that can be seen in English and code, and perhaps a trace (0.4%) in Dutch.

### Preferring experts in memory

While Qwen4 writes, the best 4 experts of each token are always taken. For the other 4, an expert from the SSD is only taken when it scores clearly better than one in memory. Up to version 1.2.3 this began at 200,000 tokens, now it is always on. From 200,000 tokens on nothing changed: there all 8 can give way, because so few experts fit in memory.

**What it gives.** The same six texts, up to 512 tokens each, through the server, three runs in turn on 31 December 2026; medians:

| Generation (tok/s) | Code | JSON | Story | Editing code | Notes to JSON | Dutch | Mean |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1.2.3 | 59 | 84 | 40 | 82 | 87 | 35 | 64 |
| 1.3.0 | 77 | 98 | 43 | 106 | 105 | 36 | 77 |

So 20% faster on average, much more for code and hardly for Dutch. At 460,000 tokens, where 1.2.0 already did this, one answer had gone from 24 to 33 tok/s.

**What it costs.**

- How well the model predicts three fixed texts (code, Dutch and English, 15,357 tokens together): the average negative log-likelihood per token went up by 0.0037 ± 0.0019. A very small loss.
- 100 questions of MMLU-Pro with thinking: 78 correct, against 79 without it. That can be chance.
- Long answers in Dutch, up to 5,000 tokens: 8 of 24 began to repeat themselves, against 6 of 24 without it. That can be chance too, but with so few answers a small disadvantage is not ruled out.
- The words depend a little on which experts happen to be in memory. The same question can get other words, also at temperature 0. `ENGINE_LEAN=0` turns it off and then gives the words of 1.2.3 (compared on two texts).

## What rounding to 4 bits costs, Qwen4 35B

Our files compared with the [unrounded model they were made from](https://huggingface.co/nokeepai/Qwen4-35B-A3B-Unbound) (16 bits), 31 December 2026. The same calculation was done twice, so only the rounding differs. [Program and raw results](https://github.com/onylith/Onylith/tree/main/bench/rounding).

**How well it predicts text.** Perplexity: lower is better. Per kind 20 pieces of 1,024 tokens, of which the second half counts. Between brackets the 95% confidence interval of the change, made by drawing whole pieces again.

| Text | Original | Rounded | Change | Same first choice |
| --- | ---: | ---: | ---: | ---: |
| English (Wikipedia) | 7.36 | 7.57 | +2.8% (1.5 to 4.2) | 84.8% |
| Dutch (Wikipedia) | 6.51 | 6.86 | +5.4% (4.2 to 6.6) | 86.1% |
| Code | 2.03 | 2.12 | +4.2% (3.4 to 5.1) | 93.2% |
| Math | 2.36 | 2.44 | +3.7% (2.6 to 4.8) | 91.2% |
| **These four together** | **3.89** | **4.05** | **+4.0% (3.4 to 4.6)** | **88.8%** |
| Longer texts, 8,192 tokens (only four) | 3.60 | 3.77 | +4.7% | 88.9% |

- Same first choice: how often both find the same next token the most likely. Where the original is more than 90% sure, that is 99.6%.
- The mean KL divergence over the four kinds is 0.105 nats per token (0.098 to 0.112).

**MMLU**, without thinking; the answer is the most likely of the four letters:

| Questions | Original | Rounded | Change |
| --- | ---: | ---: | ---: |
| 1,000 in English | 78.9% | 77.6% | -1.3 points (-3.3 to +0.8) |
| 300 in Dutch | 72.0% | 71.3% | -0.7 points (-4.0 to +2.7) |

So no loss was shown here, but one of 3 to 4 points cannot be ruled out either. The separate answers do change: both chose the same letter in 85.7% (English) and 88.0% (Dutch) of the questions, against 94% in the noise test below. In English 61 right answers were lost and 48 were won.

**The noise.** Qwen4 reacts to tiny differences in the calculation. Our own files, calculated with 16-bit instead of 32-bit numbers, gave the same first choice in 96.2% of the places, 0.1% higher perplexity (-0.1 to +0.4), a KL divergence of 0.014, and MMLU scores that were 0.9 points (English) and 1.7 points (Dutch) higher. The change in perplexity is therefore really from the rounding; the change in the MMLU score may be chance.

What this does not say:

- The original here is nokeep's version without refusals, not the official Qwen4.
- It says nothing about thinking or about how good long answers are.
- Both sides were calculated with Apple's mlx-lm layers and the same small program, not with our engine. So the effect of [preferring experts in memory](#preferring-experts-in-memory) is not in these figures; it comes on top.
- The MMLU scores cannot be compared with published ones, which are measured in other ways. The rounded model also gave the four letters together a lower probability than the original did (16% against 33% in English): without the restriction to a letter, it would more often have begun with another word.
- The Dutch questions are translations, and some contain mistakes.
- The other models were not measured.

## MMLU-Pro

100 questions of this hard multiple-choice exam, with thinking on (26 December):

| Model | Correct |
| --- | ---: |
| **Qwen4 35B** | 79/100 |
| **Mistral 5 Nano 95B** | 79/100 |
| **Gemma 4 26B** | 62/100 |

Qwen4 did not yet [prefer experts in memory](#preferring-experts-in-memory) here; with that on it had 78 of the same questions right.

With 19 of Gemma's questions, it was still thinking when it reached the limit of 14,884 tokens. With 100 questions, a difference of a few points means nothing, and the figures cannot be compared with published ones for all 12,000 questions. What the rounding to 4 bits costs is measured in another way, [see above](#what-rounding-to-4-bits-costs-qwen4-35b).

## Your own Mac

```sh
./onylith bench
```

This takes about half a minute per model. [Share your result](https://github.com/onylith/Onylith/issues/new/choose), also when it is slow or does not work.
