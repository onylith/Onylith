# Onylith manual

**Installed with the one line?** Then type `onylith` instead of `./onylith`, in any folder. The folder of the package is `~/.onylith` (hidden; `cd ~/.onylith` brings you there), and the models are in the folder that the app uses, normally `~/Library/Application Support/Onylith/Models`.

This manual is about the terminal package. The app explains itself on the screen; installing it is in [INSTALL.md](INSTALL.md#the-app).

Give all commands in the folder of the terminal package, or in the folder of the source code if you built Onylith yourself.

## Commands

| Command | What it does |
|---|---|
| `./onylith` | choose a model and talk to it |
| `./onylith chat gemma` | talk to a model right away; part of the name is enough |
| `./onylith get qwen4` | download a model that is ready to use; without a name you see which ones there are |
| `./onylith server qwen4` | server on port 8080, for this Mac only |
| `./onylith server qwen4 8090` | the same on another port |
| `./onylith server qwen4 --dashboard` | with a dashboard at `http://127.0.0.1:8080/stats` |
| `./onylith server qwen4 --agents` | for agent programs: room for long chats (Qwen4 500,000 tokens, the others 40,960), a log, reachable from a container |
| `./onylith server qwen4 --network` | the same, also for other computers on your network, with an API key |
| `./onylith logs` | summary of the log |
| `./onylith doctor` | is everything in order? Says what is wrong and what to do about it. `--full` also reads every model file to the end, and compares the models of `./onylith get` with their list (Qwen4: half a minute or more) |
| `./onylith bench` | short speed test of all your models |
| `./onylith models` | which models there are |
| `./onylith version` | which version this is |

You stop a server with `q` or Ctrl+C.

## Chatting in the terminal

| During the chat | What it does |
|---|---|
| `/think` | thinking on or off; the model then thinks first and answers later, but often better. In a long chat with Qwen4, switching means that it reads the whole chat again; you then see how long that takes |
| `/new` | start an empty chat |
| `/model` | choose another model |
| `/stop` | quit |
| Ctrl+C | stop the answer |

After every answer you see how much was read and written, how fast that went and how much memory the engine uses.

## Which model to choose

- **Qwen4** for math, code and long texts.
- **Gemma** for quick chats and Dutch.
- **Ornith** when other programs are open: it uses 7.6 GB instead of 12 or more.
- **MiniCPM5** for English and code with a short wait. Weak at Dutch and math.
- **Mistral** is the largest (55 GB), but also the slowest, and still a trial. Get it with `./onylith get mistral`; the app does not offer it.

## The server on your network

With `--network`, every computer on your network can reach the engine, provided it has the key.

- The address and the key are on the screen. The key is made the first time and is stored in `.cache/llm/network-key`.
- **Use this only on a network you trust**, not on public or shared Wi-Fi. The key and your chats travel over the network unencrypted. Never open the port in your router either.
- New key: stop the server, delete `.cache/llm/network-key` and start again.
- The Mac has to stay awake.

## What is stored on your disk

What the terminal package keeps is in the folder `.cache` inside its own folder.

| Folder | What | How much |
|---|---|---|
| `.cache/prompts` | text already read, so that it does not have to be read again | at most 3 GB per model, 8 GB for Qwen4; 3 GB of the disk always stay free |
| `.cache/logs` | log, only with `--agents` and `--network` | at most 256 MB |
| `.cache/llm` | the key and temporary messages | very little |

**`.cache/prompts` and `.cache/logs` hold the contents of your chats.** Only your user account on the Mac can read them. You may delete both folders when the server is off. You turn the log off with `--no-log`.

**The app** keeps its chats, settings, saved prompts and log in `~/Library/Application Support/Onylith`, or in a folder `Onylith-data` next to the app if there is one. In Settings > Privacy you can delete the chats.

## Advanced settings

The engine chooses the best settings for each model itself. You can also start it directly, from the program's folder:

```
bin/engine serve --model models/own/qwen4-unbound --port 8080 --ctx 500000
```

| Option | Meaning | Default |
|---|---|---|
| `--ctx` | how many tokens a chat may hold, question and answer together | 4096 |
| `--port` | port | 8088 |
| `--store` | folder for saved prompts | `.cache/prompts` |
| `--store-gb` | how much space it may use; 0 = off | 4 |
| `--draft off` | without guessing ahead; slower | on |
| `--stats on` | dashboard and Prometheus | off |

| Variable | Meaning |
|---|---|
| `ENGINE_KEY` | key that every request has to send |
| `ENGINE_MEMORY` | about how much memory the engine may use, in GB, for example `ENGINE_MEMORY=14 onylith server qwen4`. For Qwen4, Gemma and Mistral. Without it the engine decides itself, see [Memory](#memory) |
| `ENGINE_LISTEN` | address to listen on, for example `0.0.0.0`; requires a key of at least 32 characters |
| `ENGINE_HOSTS` | extra names under which programs on this Mac may address the engine |
| `ENGINE_LOG` | folder for the log |
| `ENGINE_HOLD` | for how many seconds after the last answer the engine holds its memory, so that the next one starts at once; default 300 |
| `ENGINE_WHOLE` | Qwen4: how many tokens of a chat are kept with 16 bits per number, the later ones have 4; default 16384. `0` keeps all of them in 16 bits: slower in a long chat, and 2.7 GB more memory at 200,000 tokens. The largest context is then 200,000 tokens in `./onylith` |
| `ENGINE_SMALL` | Qwen4: `8` keeps the later tokens with 8 bits instead of 4 |
| `ENGINE_LEAN` | Qwen4: how strongly experts in memory are preferred while writing; up to 200,000 tokens the best 4 of each token are always taken. Default 0.25. `0` is off: slower, but then the same question gives the same words at temperature 0. Answers written before that stay in a saved chat as they are. In the app: Settings > Models. [More](HOW_IT_WORKS.md#preferring-experts-in-memory) |
| `ENGINE_LEANFROM` | Qwen4: from which token of the chat on this preference works; default 0 |
| `ENGINE_WAIT=10 ENGINE_PICK=10` | Mistral in the exact mode: about half as fast, but repeatable |

`./onylith server` gives Qwen4 500,000 tokens and the other models 16,384. A larger context costs memory. Qwen4 lends that memory to its experts until a chat needs it, so short chats lose only a little speed and really long ones more. Its largest context is 1,048,576 tokens; more than 500,000 was not tried.

### Memory

Qwen4, Gemma and Mistral keep as many of their parts (experts) in memory as fit, and read the others from the SSD. When a model is loaded, the engine looks at the memory of your Mac and at what other programs hold:

- **16 GB:** almost 12 GB for the engine.
- **More than 16 GB:** up to about two thirds of the memory, until the whole model is in it. The engine takes less when another program holds memory that cannot be moved, such as a model in Ollama, and then tries to keep 6 GB free. It does not count the memory of ordinary programs, such as a browser, and it does not go below what version 1.2.1 took (Qwen4 15 GB, Gemma 12 GB), unless another Onylith engine is running.

What it would come to with little else open. This is calculated: only the Mac with 16 GB was tried.

| Mac | Qwen4, room for 500,000 tokens | Gemma | Mistral |
|---|---|---|---|
| 16 GB | 12 GB, a third of the experts | 12 GB, two thirds | 12 GB, a sixth |
| 24 GB | 16 GB, half (hardly more than before) | 16 GB, all of them | 16 GB, a quarter |
| 32 GB | 21 GB, four fifths | 16 GB, all of them | 21 GB, a third |
| 64 GB | 24 GB, all of them | 16 GB, all of them | 47 GB, almost nine tenths |

**Want to keep more free?** Set `ENGINE_MEMORY` in the terminal, for example `ENGINE_MEMORY=14 onylith server qwen4` for about 14 GB. macOS may count up to half a GB more. The app has no setting for this yet; there you can choose Ornith, or let the model leave the memory sooner (Settings). The amount is chosen when the model is loaded and does not change while it runs.

**Two engines on a larger Mac.** The first one now takes more, so on a Mac with 32 or 36 GB a second one may no longer fit, and with 36 or 48 GB it may get less than before and be slower. Start the smaller model first, or give the first one less with `ENGINE_MEMORY`.

**One engine at a time.** Two large models do not fit in 16 GB. Since 1.2.0 a second engine waits 30 seconds for room and then stops with a message. Older versions do not check this well: close them first. Two engines at once can make macOS restart.

## Troubleshooting

| What you see | What to do |
|---|---|
| macOS says that the program cannot be opened | see [INSTALL.md](INSTALL.md) |
| `There is no model in models/own yet` | see [MODELS.md](MODELS.md) |
| `Insufficient Memory`, or the engine stops right away | close heavy programs and wait ten seconds; macOS only gives back the memory of a stopped engine after a few seconds |
| `cannot listen on port` | another program is using the port; choose another one |
| Error 400 with `maximum context length` | the chat is too long; shorten it, or start with `--agents` (40,960 tokens; Qwen4 always has 500,000) |
| Error 401 | the key is missing or wrong |
| Error 403 | the request comes from a web page or uses an unknown name; see `ENGINE_HOSTS` |
| Error 503 | 32 requests are already waiting; try again after 5 seconds |
| Qwen4 gives other words for the same question, also at temperature 0 | that is normal: it prefers experts that are in memory, and which ones those are depends on earlier questions and on timing. For repeatable answers, start with `ENGINE_LEAN=0`, or turn off "Faster writing with Qwen4" in the app; it then writes more slowly |
| Writing is slower than expected | something moving on the screen costs about 10%; close videos and heavy windows |
| `Note: the small draft model is missing` | see [MODELS.md](MODELS.md); if you start `bin/engine` directly, it says `no draft model` (for MiniCPM5 that is normal) |
