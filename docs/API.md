# Using Onylith from your own program

Onylith's server speaks the format of OpenAI (chat completions). Most programs that let you set your own address work with it.

- **Address:** `http://127.0.0.1:8080/v1`
- **Key:** any text will do, unless you started with `--network` or `ENGINE_KEY`
- **Model:** any name will do; the server always runs the model you started it with

```
curl http://127.0.0.1:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"messages": [{"role": "user", "content": "What is the capital of France?"}], "max_tokens": 100}'
```

## Addresses

| Address | What |
|---|---|
| `POST /v1/chat/completions` | ask for an answer |
| `GET /v1/models` | name of the model and the length of the context |
| `POST /forget` | the engine forgets every chat, in memory and in the text it saved, and stays loaded. It first finishes what was asked before. Chats of other programs then have to be read again. The log is not touched. Mistral and MiniCPM5 cannot do this: error 501 |
| `GET /health` | whether the server is there; never asks for a key |
| `GET /stats`, `/stats/data`, `/metrics` | only with the dashboard on |

## Fields

| Field | Default | Note |
|---|---|---|
| `messages` | required | roles `system`, `developer`, `user`, `assistant`, `tool`; text only |
| `stream` | off | with `stream_options: {"include_usage": true}` also the counts |
| `max_tokens`, `max_completion_tokens` | until the context is full | always set a limit |
| `temperature` | 1 | 0 = always the most likely word; for the same words every time, see `seed` |
| `top_p` | 0.95; Mistral 1 | |
| `top_k` | Qwen4 20; Gemma and Ornith 64; Mistral and MiniCPM5 off | |
| `min_p` | 0; Mistral 0.05 (exact mode 0.005) | |
| `presence_penalty`, `frequency_penalty` | 0 | from -2 to 2 |
| `seed` | none | for repeatable answers; with Qwen4 only if the server was started with `ENGINE_LEAN=0` ([why](HOW_IT_WORKS.md#preferring-experts-in-memory)), and not in the fast mode of Mistral |
| `stop` | none | a text or a list |
| `tools`, `tool_choice` | none | `auto`, `none`, `required` or a function; MiniCPM5 only `auto` and `none` |
| `reasoning_effort` | none | `none` or `minimal` turns thinking off, any other value turns it on |

Our own fields, which OpenAI does not have:

| Field | Meaning |
|---|---|
| `chat_template_kwargs: {"enable_thinking": true}` | thinking on or off; takes precedence over `reasoning_effort` |
| `thinking_budget` | thinking stops after about this many tokens, at most a quarter later; -1 = no limit |
| `store: false` | do not keep the text already read in `.cache/prompts`. The log (with `--agents` and `--network`) does record the chat, unless you start with `--no-log` |
| `progress: true` | with `stream`: while a long text is read, comment lines such as `: read 20480 of 100764` tell how far it is |
| `reserve` | keep this many tokens free for the answer; if that does not fit, you get error 400 |

Not supported: `response_format` (except `text`), `logprobs`, `n` greater than 1, and images. These give error 400.

Mistral always thinks briefly, even with `enable_thinking: false` (then at most about 125 tokens). Only `reasoning_effort: "none"` really turns it off; math then gets worse.

## Answer

The format is that of OpenAI. In addition:

- The thinking is separate, in `reasoning_content`.
- `usage.prompt_tokens_details.cached_tokens` says how many tokens did not have to be read again.
- `timings` says how long reading and writing took.
- During a long wait the server sends signs of life: a line `: still busy` in a stream, or spaces before an ordinary answer. Programs that read JSON are not affected by them.

## Faster answers

- Put a long system prompt and tools **always at the front and always literally the same**. Then the server only has to read them once. A date or time at the top undoes that.
- With a follow-up question, send the whole chat along unchanged and only add to the end.

## Errors

| Code | Meaning |
|---|---|
| 400 | something in the request is not right; `context_length_exceeded` if the chat is too long |
| 401 | the key is missing or wrong |
| 403 | the request comes from a web page or an unknown name |
| 413 | the request is larger than 4 MB, or 16 MB with Qwen4 |
| 503 | too many requests waiting; it says after how many seconds you can try again |
