# Onylith: the app

The Mac app around Onylith's engine.

- **Building:** first `./build.sh`, then `bash app/build.sh`. The app is then in `app/dist`.
- **Your chats and settings** are in `~/Library/Application Support/Onylith`. If there is a folder `Onylith-data` next to the app, it uses that one.
- **Tests:** `bash app/build.sh check` and then `ONYLITH_HOME=<empty test folder> ONYLITH_MODELS=<folder with models> .cache/app/check/Onylith.app/Contents/MacOS/Onylith --check`. Note: the test folder is wiped.

## Keyboard shortcuts
| Key | What |
|---|---|
| ⌘N, ⇧⌘N | new chat, new temporary chat |
| Return, ⇧Return | send, new line |
| ⌘. | stop the answer |
| ⌘O | add a document |
| ⌘S | save the chat as a Word or Markdown file |
| ⌘+, ⌘- | larger or smaller text |
| ⇧⌘⌫ | delete the chat |
