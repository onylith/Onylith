# Changelog

## 1.3.1 (1 January 2027)

- **Repaired: `onylith server --network` works again.** From 1.1.0 to 1.3.0 it stopped with an error right after loading the model, so other computers in your network could not use the engine. The app, the server for programs on the same Mac (also with `--agents`) and the chat in the terminal did not have this fault. The tests started the engine without this part of the program and therefore missed it; now there is a test for it.
- [Open WebUI](https://github.com/onylith/Onylith/blob/main/docs/OPENWEBUI.md) was tried on another computer in the network, with Qwen4: chat, tools and searching the web.
- The models and their speed have not changed.

## 1.3.0 (31 December 2026)

- **Qwen4 writes about 20% faster:** 77 instead of 64 tokens per second on average over six kinds of text. Code went from 59 to 77 and editing code from 82 to 106; Dutch hardly gained (35 to 36). For each token the model picks 8 parts (experts). The best 4 are always taken; for the other 4 it now prefers one that is already in memory over one on the SSD that scores only a little better. Up to 1.2.3 it did this only from 200,000 tokens on. The idea comes from Splash.
- **The words can differ.** With Qwen4 the same question can now get slightly different words, also at temperature 0 or with a `seed`, because it depends on what is in memory. We also measured a very small loss in how well it predicts text. [What it gives and costs](https://github.com/onylith/Onylith/blob/main/docs/BENCHMARKS.md#preferring-experts-in-memory)
- **You can turn it off:** in the app under Settings > Models, in the terminal with `ENGINE_LEAN=0` in front of the command. Qwen4 then writes the same words as 1.2.3, at the same speed.
- The other models have not changed.
- **New: [how to use Onylith with Open WebUI](https://github.com/onylith/Onylith/blob/main/docs/OPENWEBUI.md)**, next to Ollama.

## 1.2.3 (31 December 2026)

- **On a Mac with more than 16 GB, the models use more of the memory.** Qwen4 and Gemma had a fixed limit: about 9 GB for their parts (experts), however much memory there was. Now the engine looks at the memory of the Mac and at what other AI programs hold. By calculation, Qwen4 takes about 21 GB on a Mac with 32 GB instead of 15, so it has to wait less for the SSD. With 24 GB, Gemma gains and Qwen4 hardly does. **This was not tried on a larger Mac yet:** [tell us how it goes](https://github.com/onylith/Onylith/issues/new/choose).
- **A limit of your own:** `ENGINE_MEMORY=14 onylith server qwen4` keeps the engine at about 14 GB. [More about memory](https://github.com/onylith/Onylith/blob/main/docs/MANUAL.md#memory)
- **Two engines at once on a Mac with 32 to 48 GB:** the first one takes more, so the second one may get less, or not fit at all (32 and 36 GB). Start the smaller model first, or give the first one a limit.
- On a Mac with 16 GB nothing changes: the same memory, the same speed and the same words.
- **Mistral 5 Nano was tested again**, for the first time since 1.0.0, on a Mac with 16 GB: chat, server, a text of 9,100 tokens and its own tests. It writes about 20 tokens per second in the fast mode.

There is no version 1.2.2.

## 1.2.1 (30 December 2026)

- **Dashboard: reading and writing speed side by side.** While Qwen4 read a long text, the big number still was the writing speed of the last answer. Now the speed of what the engine is doing is the big one, with below it how many new tokens were read and in how many seconds.
- **A warning before a long wait.** Qwen4 is told in its first line whether it may think. If you turn Think on or off in a long chat, it therefore has to read the whole chat again, and with a very long chat that takes close to half an hour. The app now says so above the text field, with how long it takes, before you ask. In the terminal, `/think` says the same.
- **Benchmarks in the usual layout**, with the usual words: prompt processing, generation and TTFT, one row per context length. New: Qwen4 measured with llama-benchy up to 131,072 tokens, one conversation that grows to 463,248 tokens, and 30 questions about a long text. The scripts and raw results are in `bench/long-context`.
- **The README explains why the models are converted**, who made them and what you can check yourself.

The models and the way they answer are the same as in 1.2.0.

## 1.2.0 (30 December 2026)

### Very long texts with Qwen4
- **Chats and documents of up to 500,000 tokens**, about 370,000 words. It was 16,384, or 40,960 with `--agents`. This works in the app and in the terminal, without a setting. On the test Mac, Qwen4 read 474,529 tokens in 25 minutes (317 tokens per second) and found all ten hidden codes. The other models keep 16,384.
- **Read once.** The next question about that text of 474,529 tokens began after 1.4 to 2 seconds.
- **Stopping costs nothing.** If you stop while a long text is being read, it goes on from there the next time. Every 32,000 tokens it is also saved, so a restart does little harm either.
- **Short chats stay about as fast as in 1.1.0**, with the same words: between 4% slower (code at temperature 0) and 4% faster (Dutch at temperature 1). The memory for a long chat is lent to the model until the chat needs it.
- Behind those 474,529 tokens Qwen4 wrote about 38 tokens per second over five kinds of answers, between 27 (Dutch) and 64 (JSON).
- **Beyond 16,384 tokens the chat is kept in a smaller form** (4 bits per number instead of 16), so that more of the model stays in memory. The model predicted English and code just as well with it, and Dutch perhaps a trace worse (0.4%). From 200,000 tokens on, the engine also prefers parts of the model that are already in memory. In such chats the wording of an answer can therefore differ; shorter chats give exactly the same words as before. In the terminal, `ENGINE_WHOLE=0 ENGINE_LEAN=0` in front of a command turns this off; the context is then 200,000 tokens.
- What was read takes room on the disk: up to 8 GB for Qwen4 (3 GB for the others). 3 GB of the disk always stay free.
- In the app, one question can hold up to 1.4 MB of text from documents, about 240,000 words in English; it was 27 KB. While the app reads, it shows how long that still takes. If a document turns out not to fit after all, the app reads the beginning and says so.

### Faster
- **No more waiting after a pause.** A few seconds after an answer, macOS took back the memory of the graphics chip and compressed it. The next question then waited 1.3 to 51 seconds for its first word (four measurements after a pause of 12 seconds, Qwen4). Now that is about 0.2 seconds. The engine holds its memory for five minutes after the last answer; after that, other programs can have it.
- **Gemma writes faster with some creativity**, which is how the app and most programs ask: by 8 to 14% (250 tokens of code, a story and Dutch at temperature 1; the middle of three rounds, in turn with 1.1.0, always the same words). Qwen4 has the same improvement, but uses it to pay for the much larger context. Ornith stays as fast as it was.
- **Long chats in the app start answering sooner.** When a chat no longer fits, the app leaves out the oldest questions and answers. It used to do that a little at a time, and then nearly every question made the model read the whole chat again. Now it clears a quarter of the room at once. In a calculated example of 38 questions, 7 instead of 33 had to be read again.
- **Deleting a chat no longer loads the model again.** The engine forgets everything it had read in about 0.2 seconds and is ready for the next question. With Mistral and MiniCPM5 it still loads again.
- **The model wakes when you start typing.** After a while without questions it leaves the memory. It now comes back at your first letter, not only when you press Ask. Not after "Unload from memory".
- Reading long texts is a little faster: some of the work was done twice.
- When the room for saved text is full, older turns of the same chat go first, instead of another chat.
- Long programs in an answer cost less work on the screen while they are being written.

### Repaired
- `./onylith server qwen4 --port 8081` works, and an unknown option gives a clear sentence.
- **Two engines at once can no longer fill the memory.** Two that started at the same moment, such as the app and a server in Terminal, could together take more memory than the Mac has. On the test Mac that made macOS restart. Now the second one waits 30 seconds for room and then stops with a message that says what to close. Do not run 1.1.0 or older next to another engine.
- `./onylith doctor --full` measured the memory instead of the disk.

### New for programs
- `"progress": true` in a streamed request: the engine tells how far it is with reading a long text.
- `POST /forget`: the engine forgets every chat, in memory and in the text it saved. See [docs/API.md](docs/API.md).

### Good to know
- **Another licence.** The licence written for Onylith makes way for two standard ones: [PolyForm Noncommercial](LICENSE) for everyone, and [PolyForm Internal Use](LICENSE-INTERNAL-USE.md) for companies. You may now also change and share Onylith, as long as it is not commercial. It is still source-available, not open source.
- In chats that are too long, the model now sees somewhat less of the oldest part, so an answer there can differ from the one 1.1.0 gave. Qwen4 chats beyond 16,384 tokens can also be worded differently (see above). All other answers stay the same.

### What was tested
- Every automatic test with Qwen4, Gemma and Ornith, on one iMac M4 with 16 GB. After forgetting, all memory of the engine was compared with that of an engine that had never read the chat: nothing was left.
- Not tested: Mistral and MiniCPM5 with this version, and other Macs. Longer than 500,000 tokens was not tried.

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
