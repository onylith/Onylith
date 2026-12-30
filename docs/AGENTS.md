# Onylith with Artex or another agent program

**Installed with the one line?** Then type `onylith` instead of `./onylith`, in any folder. The folder of the package is `~/.onylith` (hidden; `cd ~/.onylith` brings you there), and the models are in the folder that the app uses, normally `~/Library/Application Support/Onylith/Models`.

## Artex on another computer

`IP-OF-THE-MAC` is the address shown on the screen at the start.

1. On the Mac with the engine, start: `./onylith server qwen4 --network`. The address and the API key are on the screen; the key is also in `.cache/llm/network-key`.
2. On the other computer, in Artex's `.env`, add `IP-OF-THE-MAC:8080` to `ARTEX_LLM_PRIVATE_ENDPOINTS` (with a comma after what is already there) and restart with `docker compose up -d artex`.
3. Make a profile in Artex: type OpenAI, address `http://IP-OF-THE-MAC:8080/v1`, model `qwen4-35b-a3b`, the key, context 36 (thousand tokens; with Qwen4 up to 495), at most 4096 tokens per answer, 1 worker.

- The address of the Mac can change: reserve a fixed one in your router. The Mac has to stay awake.
- Use `--network` only on a network you trust, and never open port 8080 in the router: the key and the chats travel over the network unencrypted.
- New key: stop the engine, delete `.cache/llm/network-key` and start again.

## A program on this Mac

Start: `./onylith server qwen4 --agents` (port 8080). Then there is room for chats of 40,960 tokens, with Qwen4 500,000, and a program in a container may reach the engine under the name `host.docker.internal`. The engine still listens on this Mac only.

| Setting | Value |
|---|---|
| Type of provider | OpenAI (chat completions) |
| Address, program on this Mac | `http://127.0.0.1:8080/v1` |
| Address, program in Docker or Colima | `http://host.docker.internal:8080/v1` |
| Key | any text will do; if you want a real key, start with `ENGINE_KEY=...` |
| Context (thousand tokens) | 36; with Qwen4 up to 495, but every new long text has to be read once, at about 300 tokens per second |
| Tokens per answer | at most 4096 |
| Workers | 1; more workers are not faster, because the engine answers one request at a time |
| Artex only, in `.env` | `ARTEX_LLM_PRIVATE_ENDPOINTS=host.docker.internal:8080` |

- Requests are answered one by one, in the order in which they come in. 32 of them can wait; after that the engine answers with 503 and the advice to try again in 5 seconds.
- While waiting and reading, the engine sends a sign of life, so that the program does not hang up.
- If a chat is too long, the engine says so in the words by which agent programs recognize it, so that they shorten it themselves.
- Not supported yet: `response_format` (an answer in a fixed JSON format) and `/v1/responses`.
- Tested with Artex (version of December 2026) on another computer. With a larger context, or without a limit per answer, 400 errors came up: the question and the answer together did not fit then. If they do come back, set the context to 34.
- Use pentest programs only on systems you have permission for.

## Log

With `--agents` and `--network` the engine records everything in `.cache/logs`: every question, every answer (exactly as the model wrote it), waiting time, reading time, writing time, what came from memory or from the SSD, errors, dropped connections and refused visitors.

- `./onylith logs` gives a summary with what stands out; `./onylith logs --days 1` only the last day; `./onylith logs --show NUMBER` a whole request.
- There may be passwords or other secrets in it. Only you can read the files; do not share them carelessly. The API key is never written down.
- At most 256 MB in total; the oldest goes first. If less than 1 GB is free on the disk, the log waits.
- Turning it off: `--no-log` after the start command.
