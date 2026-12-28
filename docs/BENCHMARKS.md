# Benchmarks

All figures come from one iMac M4 with 16 GB of memory and macOS 26.3, measured from 25 to 28 December 2026. Nothing here was measured on another Mac.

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
- In longer chats there is less free memory for experts, and Qwen4 writes more slowly.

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
