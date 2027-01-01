# Installing Onylith

You need a Mac with an M2 chip or newer, 16 GB of memory and macOS 26 or newer.

## One line

Open the app Terminal (press Command and the space bar, type `Terminal`, press Return), paste this and press Return:

```sh
curl -fsSL https://github.com/onylith/Onylith/releases/latest/download/install.sh | bash
```

- It downloads the app and the terminal package of the newest release from GitHub, and checks both against the SHA-256 in the script.
- The app goes to Applications, or to the folder Applications in your home folder if your account may not write in the first. The program goes to `~/.onylith` and the command `onylith` to `~/.local/bin`. If that folder is not in your PATH yet, the script adds one line to `~/.zshrc` (with bash: to the file that bash reads).
- It asks for no password, and it never touches your models, chats and settings. The terminal uses the folder of models that the app uses: `~/Library/Application Support/Onylith/Models`, or the one you chose in the app under Settings, Models.
- macOS does not block what comes in this way, and Apple has not checked it. So you trust the script and us. Do you want to read it first? It is [install.sh](https://github.com/onylith/Onylith/blob/main/install.sh), in plain text.

Then open Onylith from Applications and press Download. Or open a new Terminal window and type `onylith get qwen4` and then `onylith`. The terminal part needs Python 3.9 or newer; if your Mac does not have it, give this once: `xcode-select --install`.

| Also possible | |
| --- | --- |
| only the command, without the app | end the line with `bash -s -- --no-app` |
| only the app | end the line with `bash -s -- --app-only` |
| update | give the same line again, with Onylith closed |
| remove the program, keep models and chats | end the line with `bash -s -- --uninstall` |

In the other texts you see `./onylith`. Installed this way, you type `onylith`, in any folder. Removing it also deletes saved text, logs and the network key in `~/.onylith/.cache`.

## By hand

There are two downloads on the [releases page](https://github.com/onylith/Onylith/releases/latest). The models are not in them.

| File | What it is |
| --- | --- |
| `Onylith-1.3.1.dmg` | the app: getting a model and talking to it in an ordinary window |
| `onylith-engine-1.3.1-macos-arm64.zip` | the same in the terminal, a server for other programs, and the tools to get models |

The terminal package needs Python 3.9 or newer. If your Mac does not have it, macOS offers to install Apple's Command Line Tools the first time you type `./onylith`: choose Install, wait until it is finished and give the same command again.

## Checking the download

Also download `SHA256SUMS` from the releases page and put it in the same folder as the download, usually Downloads. Open the app Terminal and type:

```sh
cd ~/Downloads
shasum -a 256 --ignore-missing -c SHA256SUMS
```

It should say "OK" after the file name. Does it say "no file was verified"? Then your browser has probably unpacked the zip already, and the zip itself is in the Trash. Put it back and try again.

## The app

1. Open `Onylith-1.3.1.dmg` and drag Onylith to Applications.
2. Open it. The first time, macOS blocks it, because Apple has not checked this version. Close the warning with Done, not with Move to Trash. Then go to System Settings > Privacy & Security, scroll down and choose "Open Anyway". Confirm with your password. The button is there for about an hour after you tried to open the app.
3. Press Download. This gets Qwen4 from huggingface.co: 31.8 GB, and you need about 37 GB of free space. Every file is checked. You can pause, close the app or lose the connection: it goes on where it was, as soon as you press Continue. The model is not included in Time Machine backups, since you can always download it again. Behind a firewall? The files come from `huggingface.co` and its download servers under `hf.co`.
4. Do you already have a model, for example from the terminal package? Then choose its folder instead: `models/own` in the folder of that package.

## The terminal package

1. Double-click the zip file to unpack it. Open the app Terminal (press Command and the space bar, type `Terminal`, press Return). Type `cd` and a space, drag the unpacked folder into the window and press Return. Give all commands below in this window. If macOS asks whether Terminal may open the folder, choose Allow.
2. macOS blocks programs from the internet that Apple has not checked. If you trust the sender and the check above says OK, remove the block for this folder:
   ```sh
   xattr -dr com.apple.quarantine .
   ```
3. Get a model:
   ```sh
   ./onylith get qwen4
   ```
   This is 31.8 GB, and you need about 37 GB of free space. Every file is checked. Does it stop halfway? Give the same command again; it goes on where it was. For the other models, see [MODELS.md](MODELS.md).
4. Start:
   ```sh
   ./onylith
   ```

All commands are in the [manual](MANUAL.md). Does something not work, or is it slow? `./onylith doctor` tells you what is wrong and what to do about it.

## Building from source

You need Apple's Command Line Tools, not all of Xcode. Install them first and wait until the window says that it is finished:

```sh
xcode-select --install
```

Then:

```sh
git clone https://github.com/onylith/Onylith.git && cd Onylith
./build.sh
bash app/build.sh
```

`./build.sh` makes the engine; after that, `./onylith` works. `bash app/build.sh` puts the app in `app/dist`. macOS does not block programs you built yourself.

## Updating

**Installed with the one line?** Close Onylith and give the same line again. Did you use the terminal package by hand before? If the app already uses the models in that package, then you are done: the new command uses them too, so keep that folder. Otherwise move the model folders, for example `qwen4-unbound` and `qwen4-flash`, to `~/Library/Application Support/Onylith/Models`.

**App:** download the new version and drag it to Applications again. Your chats and settings stay.

**Terminal package:** unpack the new version next to the old one. Move the model folders, for example `qwen4-unbound` and `qwen4-flash`, from the old `models/own` to the new one. Then you do not have to download them again. In the app, choose the new folder in Settings. After updating from 1.0.0, text that was read before is read once more: it is saved in a new way.

## Removing it

**Installed with the one line?** See the table at the top. The rest of this part is for an installation by hand.

Delete the folder of the terminal package. Your models, saved prompts and logs are inside it, so move `models/own` out first if you want to keep them.

For the app: delete it from Applications. Your chats, settings, saved prompts and log stay in `~/Library/Application Support/Onylith`, or in the folder `Onylith-data` next to the app if you made one. Delete that folder too if you want to keep nothing. Look first whether there are models in it. To get there in the Finder: Go > Go to Folder, and paste the path.
