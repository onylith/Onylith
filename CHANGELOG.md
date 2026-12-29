# Changelog

## 1.1.0 (29 December 2026)

### New
- **Installing with one line** in the Terminal: `curl -fsSL https://github.com/onylith/Onylith/releases/latest/download/install.sh | bash`. It installs the app and the command `onylith`, and updates them.
- **The app downloads the model itself.** Press Download, and it gets Qwen4, Gemma or Ornith from Hugging Face, checks every file and starts. Pausing, closing the app and a lost connection do no harm: it goes on where it was. The app and `./onylith get` can finish each other's download.
- **Gemma, Ornith and Mistral ready to use:** `./onylith get gemma`, `ornith` or `mistral`. No more converting. Mistral is still a trial.
- **`./onylith doctor`** looks at your Mac, the engine, the models and the disk, and says what is wrong and what to do. With `--full` it reads every model file to the end, and compares the models of `./onylith get` with their list. It changes nothing and sends nothing.
- **Less writing to the SSD.** Every turn of a chat is saved, so that it does not have to be read again. Now only what is new is written, instead of the whole chat. How much that saves depends on the use: about 80% per turn in a chat of 20,000 tokens, and about a third in a log of agent programs with many different chats (both calculated from the sizes). Answers and speed stay the same.
- `./onylith logs` says how much was written to the SSD.
- You can support the work: [buymeacoffee.com/onylith](https://buymeacoffee.com/onylith).

### What was tested
- Every automatic test with Qwen4, Gemma and Ornith, on one iMac M4 with 16 GB. Text that comes back from the SSD is bit for bit the same as text that is read again (Qwen4).
- Not tested: Mistral and MiniCPM5 with this version, other Macs, and a real power cut while a chat is being saved.

### Good to know
- Text that 1.0.0 had saved is read once more: the new version saves it in another way.
- The app now connects to the internet, but only to Hugging Face (huggingface.co and its download servers under hf.co), and only when you press Download or Continue.

## 1.0.0 (28 December 2026)

The first release.

### What is in it
- Our own engine in C++ and Metal for Qwen4 35B, Gemma 4 26B, Ornith 1.5 9B, MiniCPM5 15B and, as a trial, Mistral 5 Nano 95B.
- Experts that come from the SSD while the model works, so that models larger than the memory still fit.
- Guessing ahead with a small model. With the same settings and temperature 0 this does not change the text. Exception: the fast mode of Mistral.
- A server in the style of OpenAI, with tools, thinking and streaming.
- A store for text already read, so that a follow-up question, or a new chat with the same long system prompt, starts much faster, also after a restart.
- A dashboard in the browser and figures for Prometheus.
- The Onylith app and the command `./onylith`.
- Public source code. Reading and using it is allowed, copying it into other work is not: see [LICENSE](LICENSE).

### New compared with the last trial version
- Qwen4 writes faster because more experts fit in memory: in short chats 26% with the context set to 40,960 tokens and 7% with 4,096 (three texts), in chats of up to 11,000 tokens 6 to 21% (one round). Always with the same tokens.
- Qwen4 reads long texts 12% faster: from 356 to 399 tokens per second at about 4,100 tokens (three rounds, the same texts).
- Qwen4: a new question about the same long text, also in a new chat, starts much faster: from 11.9 to 1.3 seconds at 4,700 tokens. A text with the same first half: from 9.0 to 3.3 seconds. The answers stayed the same in the tests. With a long system prompt, or when only the first half is the same, this works from the third question on.
- Long system prompts are kept longer when many chats run side by side.
- `./onylith` works with the Python that Apple supplies (3.9). Before, it needed 3.12.
- `./onylith get qwen4` downloads Qwen4 ready to use: 31.8 GB instead of 115, and no converting.
- `./onylith version`, and a clear message when there is no model yet or when the draft model is missing.

### What was tested
- **Qwen4:** all our own tests, including the comparison with Apple's code (mlx-lm) and texts of up to 16,000 tokens.
- **Gemma and Ornith:** the engine tests passed. The separate check of their text processing was not done on this version; that part has not changed since the last check that passed.
- **Mistral:** only partly tested on this version: the text, the comparison with the reference, long prompts and repeated answers were right. The server, agents and logs were not tested with it.
- **MiniCPM5:** not tested on this version.
- Everything on one iMac M4 with 16 GB and macOS 26.3.

### Known limitations
- Not signed and not checked by Apple. That is why macOS gives a warning the first time you open it.
- Only Qwen4 can be downloaded ready to use, with `./onylith get`; the app cannot do that yet. The other models you convert yourself. For Mistral, this is not possible at all yet with this package.
- `response_format`, `logprobs`, several answers per request (`n`) and `/v1/responses` are not supported.
- One answer at a time.
- The app and the messages of `./onylith` are in English. So are the error messages of the server.
- In the fast mode, Mistral does not always give the same answer to the same question, not even at temperature 0.
- When the disk is almost full, a long chat is sometimes read again.

### When you switch from a trial version
Saved Qwen4 prompts of more than 2,304 tokens are deleted at the first start, because the storage format has changed. They are made again automatically.
