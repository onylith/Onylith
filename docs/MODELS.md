# Downloading and converting models for Onylith

**Installed with the one line?** Then type `onylith` instead of `./onylith`, in any folder. The folder of the package is `~/.onylith` (hidden; `cd ~/.onylith` brings you there), and the models are in the folder that the app uses, normally `~/Library/Application Support/Onylith/Models`.

The models are not in the download: they are 5 to 55 GB in size and have their own licences. You get them from Hugging Face, ready to use, or you convert the original yourself.

## The short way

```
./onylith get qwen4       31.8 GB
./onylith get gemma       14.8 GB
./onylith get ornith       5.8 GB
./onylith get mistral     54.5 GB, a trial
```

This downloads a model with its draft model, already converted, checks every file and puts it in `models/own`. Does it stop halfway? Give the same command again; it goes on where it was. The files are on [Hugging Face](https://huggingface.co/onylith). The app downloads them too, except Mistral.

MiniCPM5 you still convert yourself, as described below. For the others that is only needed if you want to make the files yourself.

**Do you already have converted models**, for example from another Mac? Put the folders in `models/own` and you are done. Also bring the small folder with `-flash` or `-draft`: that is the draft model, and without it writing is much slower.

## Space and time if you convert a model yourself

| Model | On the disk | Download, approximately | Licence |
|---|---|---|---|
| Qwen4 35B | 31.6 GB | 115 GB | Apache-2.0, with attribution |
| Gemma 4 26B | 14.8 GB | 53 GB | Apache-2.0 |
| Ornith 1.5 9B | 5.8 GB | 21 GB | MIT |
| MiniCPM5 15B | not measured | 30 GB | Apache-2.0 |

- Much more is downloaded than is kept: the conversion happens right away, piece by piece. So the original files do not end up on your disk, except those of the small draft models (up to 2.6 GB, which you may delete afterwards).
- Gemma took about 40 minutes here. The rest depends on your internet connection.
- Does it stop halfway with Qwen4, Gemma or MiniCPM5? Run the same command again; it continues where it left off.

**What of this has been tested:** the models on the author's iMac were made with these programs. For this release, the conversion of Qwen4's draft model was done again, with Apple's Python and with exactly the same result. The large models were not downloaded again. For Ornith, it was not noted at the time which version of the draft model was used.

## Preparing

Do you have the source code from GitHub instead of the package? Then build first: `xcode-select --install`, followed by `./build.sh`.

You need Python 3.9 or newer with three packages. The Python that Apple offers is fine. Do this in the folder of the terminal package:

```
python3 -m venv convert-env
convert-env/bin/pip install numpy torch safetensors
mkdir -p sources
```

## Qwen4 35B

**You do not need this if you used `./onylith get qwen4`.** These are the steps to convert the original model yourself (115 GB to download).

```
convert-env/bin/python tools/convert_qwen4.py run models/own/qwen4-unbound
convert-env/bin/python tools/index_qwen4.py models/own/qwen4-unbound
cp extra/qwen4-unbound/ahead.bin models/own/qwen4-unbound/
cp licences/NOTICE-Qwen4-Unbound.txt models/own/qwen4-unbound/NOTICE
```

`ahead.bin` predicts which parts the model will need next. It is there for the speed. Because Qwen4 prefers parts that are already in memory, it can also change the wording a little; with `ENGINE_LEAN=0` it changes only the speed. It belongs to exactly this model.

The draft model (0.8 GB to download):

```
mkdir -p sources/qwen4-flash
U=https://huggingface.co/incoai/Qwen4-35B-A3B-DFlash2/resolve/c5a9152602aa9af9165e518f1df3aa09688217fe
for f in config.json model.safetensors LICENSE; do curl -fL -o sources/qwen4-flash/$f $U/$f; done
convert-env/bin/python tools/convert_dflash.py sources/qwen4-flash models/own/qwen4-flash
cp sources/qwen4-flash/LICENSE models/own/qwen4-flash/
```

## Gemma 4 26B

```
convert-env/bin/python tools/convert26.py run models/own/gemma26-heretic --source heretic
```

Do not leave out `--source heretic`: otherwise you get other weights, which were much worse at math here.

The draft model (0.8 GB to download):

```
mkdir -p sources/gemma-draft
U=https://huggingface.co/google/gemma-4-26B-A4B-it-assistant/resolve/6e5aaaf4c42b98394530b8fda2e95cadd65c151c
curl -fL -o sources/gemma-draft/model.safetensors $U/model.safetensors
convert-env/bin/python tools/convert_draft.py sources/gemma-draft models/own/gemma26-heretic-draft
```

## Ornith 1.5 9B

```
convert-env/bin/python tools/convert_qwen.py models/own/ornith9-uncensored
```

The draft model (2.6 GB to download):

```
mkdir -p sources/ornith-flash
U=https://huggingface.co/ornith-ai/Ornith-1.5-9B-DFlash/resolve/21be3446a606afa67e20c33e68ca37396499248f
for f in config.json model.safetensors; do curl -fL -o sources/ornith-flash/$f $U/$f; done
convert-env/bin/python tools/convert_dflash.py sources/ornith-flash models/own/ornith9-flash
```

## MiniCPM5 15B

```
convert-env/bin/python tools/convert_minicpm5.py models/own/minicpm5-unbound
cp licences/NOTICE-MiniCPM5-Unbound.txt models/own/minicpm5-unbound/NOTICE
```

This model does not need a draft model.

## Mistral 5 Nano 95B

Get it with `./onylith get mistral`. There are no instructions for converting it yourself yet: that takes an extra step with sample text of your own, and that step has not been made suitable for others yet. Also read the licence first: `licences/Mistral-5-Ecosystem-Open-Weight.md`.

## Checking

- `./onylith models`: is the model in the list? It only appears there when it is completely finished.
- `./onylith chat qwen4`: does it give a normal answer?

If `./onylith` says at the start that the draft model is missing, it is not in the right place. The name has to be right: `qwen4-flash` belongs to `qwen4-unbound`, `ornith9-flash` to `ornith9-uncensored` and `gemma26-heretic-draft` to `gemma26-heretic`.

## Models in the app

After the one-line install there is nothing to choose: the terminal uses the models of the app. With an unpacked package, choose its folder `models/own` in Settings. The app and `./onylith` can use the same folder, but do not run them at the same time.

## If you offer a model to others

For the models by nokeep you have to mention the name, with a link to https://nokeep.ai. The exact text is in the `NOTICE` files in the folder `licences`. Mistral comes with extra conditions for commercial use.
