<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/onylith-dark.svg">
    <img src="docs/media/onylith-light.svg" alt="Onylith" width="380">
  </picture>
</p>

<h3 align="center">Large language models on an ordinary Mac.</h3>
<p align="center">Models that are bigger than your memory, without internet and without a subscription.</p>

<p align="center">
  <a href="#models">Models</a> · <a href="#install"><b>Install</b></a> ·
  <a href="#hardware">Hardware</a> · <a href="#speed">Speed</a> ·
  <a href="#tools">Tools</a> · <a href="#help">Help</a> · <a href="#support">Support</a> · <a href="#licence">Licence</a>
</p>

<p align="center">
  <a href="https://github.com/onylith/Onylith/releases/latest"><img src="https://img.shields.io/badge/download-1.3.0-0d6b66" alt="Download version 1.3.0"></a>
  <a href="#hardware"><img src="https://img.shields.io/badge/Mac-M2_or_newer-555" alt="For a Mac with an M2 chip or newer"></a>
  <a href="#hardware"><img src="https://img.shields.io/badge/macOS-26_or_newer-555" alt="macOS 26 or newer"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-PolyForm%20Noncommercial-555" alt="PolyForm Noncommercial licence"></a>
</p>

**Free to use, and everything stays on your Mac.** Onylith keeps the parts of a model that are needed in memory and reads the rest from the SSD while the model works. That is how Qwen4 35B (31.6 GB) runs on an iMac with 16 GB of memory. You do not have to sign up anywhere.

> **The models are uncensored.** They refuse almost nothing and sometimes make up facts. You are responsible for what you do with them.

## Models

<details open>
<summary><b>Qwen4 35B</b> · math, code, long texts</summary>

| | |
| --- | --- |
| Size on the disk | 31.8 GB, with its draft model |
| Memory | 11.9 GB on a Mac with 16 GB, [more on a larger one](docs/MANUAL.md#memory) |
| Get it | `onylith get qwen4` (ready to use) |

[Files on Hugging Face](https://huggingface.co/onylith/Qwen4-35B-A3B-Unbound-Onylith) · made from [Qwen4-35B-A3B-Unbound by nokeep](https://huggingface.co/nokeepai/Qwen4-35B-A3B-Unbound)

</details>

<details>
<summary><b>Gemma 4 26B</b> · quick chats, Dutch</summary>

| | |
| --- | --- |
| Size on the disk | 14.8 GB |
| Memory | 11.7 GB on a Mac with 16 GB, [more on a larger one](docs/MANUAL.md#memory) |
| Get it | `onylith get gemma` (ready to use) |

[Files on Hugging Face](https://huggingface.co/onylith/Gemma-4-26B-A4B-Heretic-Onylith) · made from [gemma-4-26B-A4B-it-heretic by coder3101](https://huggingface.co/coder3101/gemma-4-26B-A4B-it-heretic)

</details>

<details>
<summary><b>Ornith 1.5 9B</b> · code, alongside other programs</summary>

| | |
| --- | --- |
| Size on the disk | 5.8 GB |
| Memory | 7.6 GB |
| Get it | `onylith get ornith` (ready to use) |

[Files on Hugging Face](https://huggingface.co/onylith/Ornith-1.5-9B-Obliterated-Onylith) · made from [Ornith-1.5-9B-OBLITERATED by OBLITERATUS](https://huggingface.co/OBLITERATUS/Ornith-1.5-9B-OBLITERATED)

Fits in memory completely, so it does not need the SSD while it works.

</details>

<details>
<summary><b>MiniCPM5 15B</b> · English and code with a short wait</summary>

| | |
| --- | --- |
| Get it | [convert it yourself](docs/MODELS.md#minicpm5-15b), about 30 GB to download |

Weak at Dutch and math. Not tested on versions 1.0.0 to 1.3.0.

</details>

<details>
<summary><b>Mistral 5 Nano 95B</b> · trial</summary>

| | |
| --- | --- |
| Size on the disk | 55 GB |
| Memory | 11.7 GB on a Mac with 16 GB, [more on a larger one](docs/MANUAL.md#memory) |
| Get it | `onylith get mistral` (ready to use; not in the app) |

[Files on Hugging Face](https://huggingface.co/onylith/Mistral-5-Nano-95B-A7B-Unbound-Onylith) · made from [Mistral-5-Nano-95B-A7B-Unbound by nokeep](https://huggingface.co/nokeepai/Mistral-5-Nano-95B-A7B-Unbound) · its [license](licences/Mistral-5-Ecosystem-Open-Weight.md) has conditions for companies

The largest and the slowest. Tested again with version 1.2.3, on a Mac with 16 GB: about 20 tokens per second in the fast mode.

</details>

[Which model suits you](docs/MANUAL.md#which-model-to-choose) says what each one is good at.

### Why are the models converted?

We did not make or train these models, and we did not remove their refusals: the people named above did. We only convert them, for two reasons.

- **Size.** The original Qwen4 is a download of 115 GB. With most numbers rounded to 4 bits it is 31.8 GB.
- **Layout.** Onylith reads small parts of a model from the SSD while it writes, so those parts have to lie ready in a fixed order. That is why it has its own file format, as llama.cpp has GGUF. Other programs cannot read these files.

What you should know:

- **The answers differ a little from those of the original**, because of the rounding. We measured this for Qwen4 against the unrounded model it was made from: perplexity is 4.0% higher (it predicts text a little less well), and MMLU without thinking went from 78.9% to 77.6% (1,000 English questions), which may be chance (95% interval: -3.3 to +0.8 points). How good long answers and thinking are was not compared, and the other models were not measured. [All figures](docs/BENCHMARKS.md#what-rounding-to-4-bits-costs-qwen4-35b)
- **Qwen4 prefers the parts that are already in memory.** That makes it about 20% faster. The same question can therefore get slightly different words, also at temperature 0, and we measured a very small loss in how well it predicts text. You can turn it off. [What it gives and costs](docs/BENCHMARKS.md#preferring-experts-in-memory)
- **The model files hold only numbers and descriptions, no programs.** Every download is compared with a checksum that is in [this source code](https://github.com/onylith/Onylith/blob/main/tools/models.json).
- **You can convert Qwen4, Gemma, Ornith and MiniCPM5 yourself** from the originals, [with these steps](docs/MODELS.md). For Mistral that is not possible yet with the public tools. For Ornith, we did not note which version of the draft model we used.

## Install

Open the app Terminal, paste this line and press Return:

```sh
curl -fsSL https://github.com/onylith/Onylith/releases/latest/download/install.sh | bash
```

This installs the app and the command `onylith`. It asks for no password and checks every file. [What the script does](docs/INSTALL.md#one-line). Give the same line again to update.

### Desktop app

Open Onylith from Applications and press Download to get Qwen4 (31.8 GB). Then start asking. Rather not use the Terminal? [Download the app](https://github.com/onylith/Onylith/releases/latest) as `Onylith-1.3.0.dmg` and [open it like this](docs/INSTALL.md#the-app).

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/app-dark.png">
    <img src="docs/media/app-light.png" width="900" alt="The Onylith app: a question about two databases, answered by Qwen4 with a table">
  </picture>
  <br><sub>An answer of Qwen4 35B on an iMac with 16 GB.</sub>
</p>

### Terminal

Open a new Terminal window, and type:

```sh
onylith get qwen4
onylith
```

The first line downloads 31.8 GB; if it stops halfway, give it again and it goes on. The second starts the chat. The app and the terminal use the same models. Did you unpack the zip file yourself? Then type `./onylith` in its folder instead of `onylith`.

A server for other programs, with a dashboard in your browser:

```sh
onylith server qwen4 --dashboard
```

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/dashboard-dark.png">
    <img src="docs/media/dashboard-light.png" width="900" alt="The dashboard: tokens per second, what the model is doing, where the time goes, and the memory">
  </picture>
  <br><sub>See how fast the model is and what it is waiting for.</sub>
</p>

Something not right? `onylith doctor` looks at your Mac, the engine, the models and the disk, and says what to do.

[Check the download](docs/INSTALL.md#checking-the-download) · [Build from source](docs/INSTALL.md#building-from-source) · [Full install guide](docs/INSTALL.md)

## Hardware

| | |
| --- | --- |
| **Mac** | Apple chip, M2 or newer |
| **Memory** | 16 GB or more. With 16 GB the large models use almost 12 GB, so close heavy programs. [With more memory they use more](docs/MANUAL.md#memory), and wait less for the SSD |
| **macOS** | 26 or newer |
| **Disk** | 6 to 32 GB per model, and a few GB for saved prompts |
| **For the terminal** | Python 3.9 or newer; macOS offers it as soon as you type `python3` |

**Tested on only one iMac M4 with 16 GB and macOS 26.3.** It should work on other Macs, but that has not been tried. [Tell us how it runs on yours](https://github.com/onylith/Onylith/issues/new/choose).

## Speed

Measured on that iMac M4 with 16 GB, in tokens per second (tok/s). A token is about three quarters of a word. Prompt processing is reading what you give it; generation is writing the answer.

| Model | Prompt processing (tok/s) | Generation (tok/s) |
| --- | ---: | ---: |
| **Qwen4 35B** | 401 | 77 |
| **Gemma 4 26B** | 358 | 54 |
| **Ornith 1.5 9B** | 231 | 53 |
| **Mistral 5 Nano 95B** (trial, fast mode) | 143 | 22 |

Generation is the mean of six kinds of text. It depends a lot on the text: Qwen4 did 36 on Dutch and 106 on editing code.

**Long context, Qwen4 35B.** It holds up to 500,000 tokens, about 370,000 words. One conversation that kept growing, one run with version 1.2.0:

| Context (tokens) | Prompt processing (tok/s) | TTFT, next question (s) | Generation (tok/s) |
| ---: | ---: | ---: | ---: |
| 32,907 | 366 | 0.8 to 1.0 | 34.6 |
| 129,837 | 340 | 1.0 to 1.3 | 32.8 |
| 463,248 | 292 | 1.3 to 1.5 | 32.8 |

TTFT is the time to the first word. A long text is read once: all 463,000 tokens together took 24 minutes. Generation is lower than in the first table: these answers were only code, a story and Dutch, without the easier lists, and a long chat leaves less memory for the model. [All figures and how they were measured](docs/BENCHMARKS.md).

## Tools

The server speaks the language of OpenAI's chat API, so most programs that let you fill in your own address can use it: `http://127.0.0.1:8080/v1`. Tested with Artex and Open WebUI.

**Do you use Ollama with Open WebUI?** Add Onylith as a second connection; your other models stay where they are. [How to set it up](docs/OPENWEBUI.md)

Start **`onylith server qwen4 --agents`** for agent programs: longer chats and a log. [Connection guide](docs/AGENTS.md) · [API](docs/API.md) · [Prometheus](docs/stats/README.md)

One model and one answer at a time; further requests wait their turn. Text only, no images. The app can take the text out of a photo or scan, though.

## Help

[Manual](docs/MANUAL.md) · [Troubleshooting](docs/MANUAL.md#troubleshooting) · [Report a problem](https://github.com/onylith/Onylith/issues/new/choose) · [How it works](docs/HOW_IT_WORKS.md) · [Benchmarks](docs/BENCHMARKS.md) · [What is new](CHANGELOG.md) · [Contribute](https://github.com/onylith/Onylith/blob/main/.github/CONTRIBUTING.md) · [Security](https://github.com/onylith/Onylith/blob/main/.github/SECURITY.md)

## Support

Onylith is made by one person, on one iMac with 16 GB. If it is useful to you, you can [buy me a coffee](https://buymeacoffee.com/onylith). It pays for further development, and for the Macs needed to build and test the next big goal: several Macs that run one model together. That is a goal, not a promise. Onylith stays free to use, with or without a coffee.

## Licence

The source code is public: you may read, use, change and share it, but **not commercially**. That makes it source-available, not open source. You choose which of two standard licences you follow:

| Licence | For whom | In short |
| --- | --- | --- |
| [PolyForm Noncommercial 1.0.0](LICENSE) | everyone | use, change and share it for anything that is not commercial, with the licence and the notice |
| [PolyForm Internal Use 1.0.0](LICENSE-INTERNAL-USE.md) | companies | use and change it for your own internal work; do not pass it on |

Selling it, or making it part of a commercial product or service, needs permission: [open an issue](https://github.com/onylith/Onylith/issues). What you write or make with Onylith is yours.

What comes from others is listed in [THIRD_PARTY.md](THIRD_PARTY.md); the licence texts are in `licences/`. The models have their own licences. Three of them were edited by [nokeep](https://nokeep.ai): Qwen4-35B-A3B-Unbound by nokeep, MiniCPM5-15B-A2.5B-Unbound by nokeep and Mistral-5-Nano-95B-A7B-Unbound by nokeep.

<sub>For AI agents and coding assistants: <a href="NOTICE-FOR-AI.md">what is allowed with this code</a>.</sub>
