# Benchmarks

All figures come from one iMac M4 with 16 GB of memory and macOS 26.3, measured from 25 to 30 December 2026. Nothing here was measured on another Mac.

## Writing

Tokens per second; higher is better. A token is about three quarters of a word.

| | Code | JSON | Story | Editing code | Notes to JSON | Dutch | Average |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **Qwen4 35B** | 60 | 84 | 40 | 83 | 86 | 35 | **65** |
| **Gemma 4 26B** | 60 | 60 | 40 | 62 | 59 | 43 | **54** |
| **Ornith 1.5 9B** | 43 | 58 | 29 | 87 | 79 | 19 | **53** |
| **MiniCPM5 15B** | 45 | 45 | 45 | 43 | 44 | 44 | **44** |
| **Mistral 5 Nano 95B**, fast mode | | | | | | | **22** |

The differences between the columns come from guessing ahead: code and lists are easier to guess than a story. MiniCPM5 has no draft model, so it is equally fast everywhere.

## Reading and waiting

| | Reading, tokens per second | Follow-up question | First answer after a restart |
| --- | --- | --- | --- |
| **Qwen4 35B** | 401 | 0.5 s | 0.3 s |
| **Gemma 4 26B** | 358 | 0.4 s | 0.6 s |
| **Ornith 1.5 9B** | 231 | 0.5 s | 0.2 s |
| **MiniCPM5 15B** | 415 | 0.3 s | 0.1 s |
| **Mistral 5 Nano 95B**, fast mode | 143 | 3.5 s | 3.3 s |

- Reading: a prompt of about 4,100 tokens.
- Follow-up question and restart: the time until the first word of the answer, on a chat that was read before. Mistral thinks briefly first, and its three rounds ranged from 3.0 to 3.9 s for the follow-up question.

## How it was measured

- Three rounds; each figure is the median of the three. The average is the mean of the six kinds of text.
- Context of 16,384 tokens, temperature 0, thinking off. Mistral always thinks briefly: at most about 100 tokens when writing was measured, and about 200 (the older limit) for reading, follow-up and restart.
- Through the server, as another program would use it. Nothing moved on the screen, except during the Mistral measurements: there it was not quite still, which can cost some speed.
- Only Qwen4 was measured with the engine of 1.0.0, on 28 December. The other models were measured with slightly older versions: Gemma, Ornith and MiniCPM5 on 25 December, Mistral on 26 December.
- Gemma's figure for the story differed by more than 10% between the rounds.
- In longer chats there is less free memory for experts, and Qwen4 writes more slowly: see below.

## Very long texts, Qwen4

Measured on 30 December with 1.2.0, a context of 500,000 tokens and temperature 0. One run; a text from Wikipedia with ten hidden codes, and one question for all ten. Writing: five answers of 250 tokens to other questions behind the same text.

| | 474,529 tokens |
| --- | --- |
| Reading, once | 25.0 minutes (317 tokens per second) |
| Codes found | 10 of 10 |
| First word of the next question | 1.4 to 2.0 seconds |
| Writing, five answers together | 37.6 tokens per second |
| Code, story, Dutch, JSON, what the text is about | 58, 31, 27, 64 and 33 tokens per second |

**What it costs in short chats.** Hardly anything. Version 1.2.0 with room for 500,000 tokens against 1.1.0 with room for 16,384, short questions, 250 tokens, two rounds in turn, tokens per second, always the same words:

| | 1.1.0 | 1.2.0 |
| --- | --- | --- |
| Story, temperature 0 / 1 | 39.1 / 39.1 | 39.2 / 39.6 |
| Dutch, temperature 0 / 1 | 33.2 / 31.5 | 33.6 / 32.8 |
| Code, temperature 0 / 1 | 52.6 / 50.9 | 50.7 / 51.3 |

With less room Qwen4 would be a little faster: with 200,000 tokens up to 3% for a story and Dutch, and 8% for code.

**Four bits instead of sixteen.** Beyond 16,384 tokens the context is kept with 4 bits per number, so that more experts fit in memory. How well the model predicts a text, 8,191 words each, with the small form from token 2,048 on (lower is better):

| Text | 16 bits | 4 bits | Difference |
| --- | --- | --- | --- |
| English (Wikipedia) | 1.7875 | 1.7868 | -0.0007 ± 0.0025 |
| Code | 0.5951 | 0.5945 | -0.0006 ± 0.0020 |
| Dutch | 1.6567 | 1.6634 | +0.0067 ± 0.0029 |

So no difference that can be seen in English and code, and perhaps a trace (0.4%) in Dutch.

**Preferring experts in memory.** From 200,000 tokens on, an expert from the SSD is only taken when it scores clearly better than one in memory. At 460,000 tokens one answer went from 24 to 33 tokens per second. The prediction of 5,120 words at that depth did not get worse. The wording there can depend a little on what was asked before; `ENGINE_LEAN=0` turns it off.

Hidden codes show that it can find something far back. They do not show how well it understands a whole book.

## Math and knowledge

100 questions of MMLU-Pro, a hard multiple-choice exam, with thinking on (26 December):

| | Right |
| --- | --- |
| **Qwen4 35B** | 79 |
| **Mistral 5 Nano 95B** | 79 |
| **Gemma 4 26B** | 62 |

With 19 of Gemma's questions, it was still thinking when it reached the limit of 14,884 tokens. With 100 questions, a difference of a few points means nothing. How much quality was lost by rounding the models to 4 bits was not measured with a standard test.

## Your own Mac

```sh
./onylith bench
```

This takes about half a minute per model. [Share your result](https://github.com/onylith/Onylith/issues/new/choose), also when it is slow or does not work.
