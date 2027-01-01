# Onylith with Open WebUI

[Open WebUI](https://github.com/open-webui/open-webui) is a chat page in your browser. It can use Onylith next to Ollama: you add Onylith as a second connection, and choose the model at the top of each chat. Your models in Ollama stay where they are.

## 1. Start the server

| Open WebUI runs | Start Onylith with |
|---|---|
| straight on this Mac | `onylith server qwen4 --port 8090` |
| in Docker on this Mac | `onylith server qwen4 --port 8090 --agents --no-log` |
| on another computer in your network | `onylith server qwen4 --port 8090 --network` |

Port 8090, because Onylith and Open WebUI both use 8080 if you do not choose one. `--agents` lets a program in a container reach the engine; `--no-log` leaves out the log of your chats that belongs to it. With `--network` there is a log too, and the address and the key are on the screen. [More about `--network`](AGENTS.md#artex-on-another-computer).

Leave the window open for as long as you use Onylith.

With `--network` you need version 1.3.1 or newer: from 1.1.0 to 1.3.0 the engine stopped right after loading.

## 2. Add the connection

In Open WebUI, as administrator:

1. Go to **Settings > Connections** (admin section) and click **+**.
2. Choose **OpenAI-Compatible (Chat Completions)**.
3. Fill in:

| Field | Value |
|---|---|
| URL, straight on this Mac | `http://127.0.0.1:8090/v1` |
| URL, in Docker | `http://host.docker.internal:8090/v1` |
| URL, on another computer | the address on the screen; it ends in `/v1` |
| API key | leave empty; with `--network` the key on the screen |
| Model IDs | leave empty |

4. Click **Verify Connection**, then **Save**.

`qwen4-35b-a3b` is now in the list of models.

## Good to know

- **Open WebUI asks the model for more than your answer.** By default it also has it write a title and tags for a new chat, and suggestions for a next question after each answer. Onylith gives one answer at a time, so a question you ask meanwhile has to wait. In a short chat these took 2 to 5 seconds each; in a chat of 3,000 tokens, 4 to 9 seconds.
- **You can let a small model in Ollama do that**, or turn it off: **Settings > System Model** (admin section). Choose that model under **External System Model**, or switch off **Title Generation**, **Tags Generation** and **Follow Up Generation**. A model in Ollama needs memory too: with 16 GB, turning them off is the better choice.
- **Your chat is not read again after those extra tasks.** The next question in the chat of 3,000 tokens was answered in 1.3 seconds, against 1.0 without them.
- **Thinking** is off until you ask for it: set **Reasoning Effort** to `medium` in the settings of the chat.
- **Text only.** Onylith does not take images.

Tried on an iMac M4 with 16 GB with Open WebUI 0.14.3, straight on the Mac and on another computer in the network. The way with Docker on the same Mac has not been tried yet. Does something not work? [Report it](https://github.com/onylith/Onylith/issues/new/choose).
