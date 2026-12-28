# Installing Onylith

There are two downloads on the [releases page](https://github.com/onylith/Onylith/releases/latest). The models are not in them.

| File | What it is |
| --- | --- |
| `Onylith-1.0.0.dmg` | the app: talking to a model in an ordinary window |
| `onylith-engine-1.0.0-macos-arm64.zip` | the same in the terminal, a server for other programs, and the tools to get models |

You need a Mac with an M2 chip or newer, 16 GB of memory and macOS 26 or newer. The terminal package also needs Python 3.9 or newer. If your Mac does not have it, macOS offers to install Apple's Command Line Tools the first time you type `./onylith`: choose Install, wait until it is finished and give the same command again.

## Checking the download

Also download `SHA256SUMS` from the releases page and put it in the same folder as the download, usually Downloads. Open the app Terminal and type:

```sh
cd ~/Downloads
shasum -a 256 --ignore-missing -c SHA256SUMS
```

It should say "OK" after the file name. Does it say "no file was verified"? Then your browser has probably unpacked the zip already, and the zip itself is in the Trash. Put it back and try again.

## The app

1. Open `Onylith-1.0.0.dmg` and drag Onylith to Applications.
2. Open it. The first time, macOS blocks it, because Apple has not checked this version. Close the warning with Done, not with Move to Trash. Then go to System Settings > Privacy & Security, scroll down and choose "Open Anyway". Confirm with your password. The button is there for about an hour after you tried to open the app.
3. Get a model with the terminal package: see below. The app cannot do that yet.
4. In Onylith, choose the folder with your models: `models/own` in the folder of the terminal package.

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

All commands are in the [manual](MANUAL.md).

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

**App:** download the new version and drag it to Applications again. Your chats and settings stay.

**Terminal package:** unpack the new version next to the old one. Move the model folders, for example `qwen4-unbound` and `qwen4-flash`, from the old `models/own` to the new one. Then you do not have to download them again. In the app, choose the new folder in Settings.

## Removing it

Delete the folder of the terminal package. Your models, saved prompts and logs are inside it, so move `models/own` out first if you want to keep them.

For the app: delete it from Applications. Your chats, settings, saved prompts and log stay in `~/Library/Application Support/Onylith`, or in the folder `Onylith-data` next to the app if you made one. Delete that folder too if you want to keep nothing. Look first whether there are models in it. To get there in the Finder: Go > Go to Folder, and paste the path.
