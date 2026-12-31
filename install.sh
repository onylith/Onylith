#!/bin/bash
# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
# Installs Onylith, or brings it up to date:
#   curl -fsSL https://github.com/onylith/Onylith/releases/latest/download/install.sh | bash
# Options go after `bash -s --`:  --no-app (only the command), --app-only, --uninstall
#
# What it does: downloads two files of the release from GitHub, checks their SHA-256, and puts
#   the app      in /Applications (or ~/Applications when that is not allowed)
#   the program  in ~/.onylith, with the command `onylith` in ~/.local/bin
# It asks for no password, sends nothing, and never deletes models, chats or settings.
set -euo pipefail

VERSION=1.3.0
ZIP_SHA=439a4be899a7eb1509b3777219bd8dbf1b098730367e08232a721565679ab298
DMG_SHA=1bcf37fba84c55d39c41932ac27bb2ba605c03708b398137ccfff4f04266e618

FROM=${ONYLITH_RELEASES:-https://github.com/onylith/Onylith/releases/download}      # another place with the same files, for the tests
DIR=$HOME/.onylith; BIN=$HOME/.local/bin; DATA="$HOME/Library/Application Support/Onylith"; LIST=$DIR/.installed      # LIST: what this script put in DIR, one name on a line; only that is ever replaced or removed
MARK='# added by the installer of Onylith'; ID=app.onylith.mac; LOCK=${TMPDIR:-/tmp}/onylith-install-$(id -u)
T=; MOUNTED=; LOCKED=; SWAP=; NEWAPP=; OLDAPP=; TOAPP=; DONE=; TOLD=; APP=; RUN=onylith; WINDOW=

say() { printf '%s\n' "$*"; }
stop() { TOLD=1; printf '\n%s: %s\n' "${STOPPED:-Not installed}" "$*" >&2; exit 1; }
there() { [ -e "$1" ] || [ -L "$1" ]; }
lines() { grep -ac '' "$1" || true; }
bundle() { plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist" 2>/dev/null || true; }
running() {      # no grep -q: it stops reading early, and with pipefail that counts as "not found"
  local d; d=$(cd "${1%/*}" 2>/dev/null && pwd -P) || return 1; [ -n "$(ps -axo comm= | grep -xF -e "$1" -e "$d/${1##*/}" || true)" ]
}
idle() { ! running "$DIR/bin/engine" || stop "Onylith is running in a terminal. Stop it first, then give the same command again."; }
places() { if [ -n "${ONYLITH_APPS:-}" ]; then say "$ONYLITH_APPS"; else say /Applications; say "$HOME/Applications"; fi; }

back() {      # something went wrong halfway: the parts that were there come back
  local i n
  if [ -n "$SWAP" ]; then for i in "$DIR"/.old/* ; do n=${i##*/}; if there "$i"; then rm -rf "${DIR:?}/$n"; mv "$i" "$DIR/$n"; fi; done; rm -rf "$DIR/.old" "$DIR/.new"; fi
  if [ -n "$OLDAPP" ] && [ -e "$OLDAPP" ] && [ ! -e "$TOAPP" ]; then mv "$OLDAPP" "$TOAPP"; fi
  [ -z "$NEWAPP" ] || rm -rf "$NEWAPP"
}
clean() {
  local code=$?; trap '' INT TERM HUP; set +e
  [ -n "$DONE" ] || back
  [ -z "$MOUNTED" ] || hdiutil detach -quiet -force "$MOUNTED" 2>/dev/null; [ -z "$T" ] || rm -rf "$T"; [ -z "$LOCKED" ] || rm -rf "$LOCK"
  if [ $code != 0 ] && [ -z "$TOLD" ]; then printf '\n%s\n' "Stopped before it was finished. Solve the problem above, if there is one, and give the same command again." >&2; fi
  exit $code
}
lock() {
  local pid; if ! mkdir "$LOCK" 2>/dev/null; then
    sleep 1; pid=$(cat "$LOCK/pid" 2>/dev/null || true); if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then stop "this script is already running in another window."; fi
    rm -rf "$LOCK"; mkdir "$LOCK" 2>/dev/null || stop "this script is already running in another window."
  fi; LOCKED=1; echo $$ > "$LOCK/pid"
}
fits() {
  [ "$(uname -s)" = Darwin ] || stop "Onylith only works on a Mac."
  [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ] || stop "this Mac has an Intel chip. Onylith needs an M2 or newer."
  case "$(sysctl -n machdep.cpu.brand_string)" in "Apple M1"|"Apple M1 "*) stop "this Mac has an M1 chip. Onylith needs an M2 or newer." ;; esac
  local v; v=$(sw_vers -productVersion); [ "${v%%.*}" -ge 26 ] || stop "this Mac has macOS $v. Onylith needs macOS 26 or newer."
  [ "$(sysctl -n hw.memsize)" -ge 16000000000 ] || say "Note: this Mac has less than 16 GB of memory. Most models will not fit."
}
fetch() {      # name, sum
  say "Downloading $1"
  curl -fL --progress-bar --retry 3 --connect-timeout 20 -o "$T/$1" "$FROM/v$VERSION/$1" || stop "$1 could not be downloaded. Look at your connection and at the room on your disk, and try again."
  [ "$(shasum -a 256 "$T/$1" | cut -d' ' -f1)" = "$2" ] || stop "$1 is not the file it should be (another SHA-256). Try again later."
}

profile() {      # the file that this user's shell reads when a terminal opens
  local f; case ${SHELL:-} in
    */zsh) say "${ZDOTDIR:-$HOME}/.zshrc" ;;
    */bash) for f in .bash_profile .bash_login .profile; do if there "$HOME/$f"; then say "$HOME/$f"; return; fi; done; say "$HOME/.bash_profile" ;;      # bash reads only the first one that exists
  esac
}
path() {
  local p; case ":$PATH:" in *":$BIN:"*) return ;; esac
  p=$(profile); if [ -n "$p" ] && grep -aqF "$MARK" "$p" 2>/dev/null; then WINDOW=1; return; fi
  if [ -n "$p" ] && { [ ! -s "$p" ] || [ -z "$(tail -c1 "$p" 2>/dev/null)" ] || echo >> "$p"; } 2>/dev/null && { echo "export PATH=\"\$HOME/.local/bin:\$PATH\"      $MARK" >> "$p"; } 2>/dev/null; then WINDOW=1; say "Added ~/.local/bin to your PATH, in $p"
  else say "Note: ~/.local/bin is not in your PATH. Add it if you want to type only: onylith"; RUN=$DIR/onylith; fi
}
unpath() {      # takes our line out: a whole new file first, and only then in the place of the old one, so a full disk does no harm
  local p r c n hint; for p in "${ZDOTDIR:-$HOME}/.zshrc" "$HOME/.zshrc" "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; do
    [ -f "$p" ] && n=$(grep -acF "$MARK" "$p") || continue
    hint="Note: take the line with \"$MARK\" out of $p yourself."; r=$(realpath "$p") || { say "$hint"; continue; }; c=$r.onylith-$$
    if [ -w "$r" ] && cp -p "$r" "$c" 2>/dev/null && { grep -avF "$MARK" "$r" > "$c" || [ $? = 1 ]; } 2>/dev/null && [ $(($(lines "$r") - n)) = "$(lines "$c")" ]; then
      if [ ! -s "$c" ] && [ ! -L "$p" ]; then rm -f "$r" "$c"; else mv -f "$c" "$r"; fi; say "Took our line out of $p"
    else rm -f "$c"; say "$hint"; fi
  done
}

program() {
  local name=onylith-engine-$VERSION-macos-arm64 new i n; idle
  if there "$DIR" && [ ! -e "$LIST" ] && [ -n "$(ls -A "$DIR" 2>/dev/null || echo x)" ]; then stop "$DIR already holds something else."; fi
  ditto -xk "$T/$name.zip" "$T/zip"; new=$T/zip/$name; codesign --verify --strict "$new/bin/engine" || stop "the program is damaged."
  mkdir -p "$DIR"; [ -e "$LIST" ] || : > "$LIST"; SWAP=1
  if [ -d "$DIR/.old" ]; then for i in "$DIR"/.old/*; do n=${i##*/}; if there "$i" && ! there "$DIR/$n"; then mv "$i" "$DIR/$n"; fi; done; fi      # an earlier run was cut off
  rm -rf "$DIR/.new" "$DIR/.old"; mkdir "$DIR/.new" "$DIR/.old"; cp -R "$new"/* "$DIR/.new/"      # everything is on the right disk before anything changes
  for n in $( (cat "$LIST"; ls "$new") | sort -u); do
    if [ "$n" != models ]; then there "$DIR/$n" && mv "$DIR/$n" "$DIR/.old/$n"; if there "$DIR/.new/$n"; then echo "$n" >> "$LIST"; mv "$DIR/.new/$n" "$DIR/$n"; fi; fi
  done
  mkdir -p "$DIR/models/own"; cp "$DIR"/.new/models/own/tokenizer*.bin "$DIR/models/own/"      # the models themselves are in the folder of the app
  SWAP=; rm -rf "$DIR/.old" "$DIR/.new"; ls "$new" > "$LIST"
  mkdir -p "$BIN"; if there "$BIN/onylith" && [ "$(readlink "$BIN/onylith" || true)" != "$DIR/onylith" ]; then say "Note: $BIN/onylith already exists and is left alone."; RUN=$DIR/onylith; else ln -sfn "$DIR/onylith" "$BIN/onylith"; path; fi
}

app() {
  local d a to=; while IFS= read -r d; do a=$d/Onylith.app
    if there "$a"; then
      ! running "$a/Contents/MacOS/Onylith" || stop "the app is open. Quit Onylith, then give the same command again."
      if [ -w "$d" ] && [ -z "$to" ]; then [ "$(bundle "$a")" = "$ID" ] || stop "$a is another program."; to=$d; else say "Note: there is also a $a, which stays as it is."; fi
    fi; done < <(places)
  if [ -z "$to" ]; then while IFS= read -r d; do if [ -z "$to" ] && { [ -w "$d" ] || [ "$d" != /Applications ]; }; then to=$d; fi; done < <(places); fi
  mkdir -p "$to" "$T/dmg"; hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$T/dmg" "$T/Onylith-$VERSION.dmg" || stop "the disk image could not be opened."; MOUNTED=$T/dmg
  TOAPP=$to/Onylith.app; NEWAPP=$to/.Onylith-new-$$.app; ditto "$T/dmg/Onylith.app" "$NEWAPP"; codesign --verify --strict "$NEWAPP" || stop "the app is damaged."
  if [ -e "$TOAPP" ]; then mv "$TOAPP" "$to/.Onylith-old-$$.app" || stop "$TOAPP cannot be replaced. Is it locked?"; OLDAPP=$to/.Onylith-old-$$.app; fi
  mv "$NEWAPP" "$TOAPP"; NEWAPP=; APP=$TOAPP; if [ -n "$OLDAPP" ]; then rm -rf "$OLDAPP" || say "Note: a part of the old version is left in $OLDAPP"; OLDAPP=; fi
}

uninstall() {
  local d a n found=; STOPPED="Not removed"; idle
  while IFS= read -r d; do ! running "$d/Onylith.app/Contents/MacOS/Onylith" || stop "the app is open. Quit Onylith first."; done < <(places)
  while IFS= read -r d; do a=$d/Onylith.app; if [ "$(bundle "$a")" = "$ID" ]; then found=1; if [ -w "$d" ] && rm -rf "$a"; then say "Removed $a"; else say "Not removed, because your account may not do that: $a"; fi; fi; done < <(places)
  if [ "$(readlink "$BIN/onylith" 2>/dev/null || true)" = "$DIR/onylith" ]; then found=1; rm -f "$BIN/onylith"; say "Removed $BIN/onylith"; fi
  if [ -e "$LIST" ]; then found=1
    while IFS= read -r n; do case $n in ''|*/*|.|..|models) ;; *) rm -rf "${DIR:?}/$n" ;; esac; done < "$LIST"
    rm -rf "$DIR/.cache" "$DIR/.new" "$DIR/.old" "$LIST"; rm -f "$DIR"/models/own/tokenizer*.bin "$DIR/.DS_Store"; rmdir "$DIR/models/own" "$DIR/models" "$DIR" 2>/dev/null || true
    if [ -e "$DIR" ]; then say "Removed the program. Left alone, because it is not ours: what is still in $DIR"; else say "Removed $DIR"; fi
  fi
  unpath
  [ -n "$found" ] || say "Onylith is not installed for this account."
  [ ! -d "$DATA" ] || say "Kept: your models, chats and settings, in $DATA. Delete that folder yourself if you want to keep nothing."
}

main() {
  local want=both
  [ $# -le 1 ] || stop "give one option at a time: --no-app, --app-only or --uninstall"
  case ${1:-} in '') ;; --no-app) want=program ;; --app-only) want=app ;; --uninstall) want=none ;; *) stop "I do not know the option $1. There are: --no-app, --app-only, --uninstall" ;; esac
  [ "$(id -u)" != 0 ] || stop "do not use sudo. Onylith is installed for your own account only."
  trap clean EXIT; trap 'exit 130' INT TERM HUP; lock; T=$(mktemp -d)
  if [ $want = none ]; then uninstall; DONE=1; return; fi
  fits; say "Onylith $VERSION"
  [ $want = app ] || { idle; fetch "onylith-engine-$VERSION-macos-arm64.zip" $ZIP_SHA; }
  [ $want = program ] || fetch "Onylith-$VERSION.dmg" $DMG_SHA
  [ $want = app ] || program
  [ $want = program ] || app
  DONE=1; say ""; say "Onylith $VERSION is installed."
  if [ -n "$APP" ]; then say ""; say "The app:       open \"$APP\""; say "               Press Download in the app to get a model."; fi
  if [ $want != app ]; then
    [ -z "$WINDOW" ] || { say ""; say "Open a new terminal window first, so that it knows the command onylith."; }
    say ""; say "The terminal:  $RUN get qwen4      a model, 31.8 GB; $RUN get shows smaller ones"; say "               $RUN                start talking to it"
    xcode-select -p >/dev/null 2>&1 || say "               This needs Python. Give this command once: xcode-select --install"
    say ""; say "The terminal uses the models of the app."
  fi
  say ""; say "Update: give the same command again. Remove: see https://github.com/onylith/Onylith/blob/main/docs/INSTALL.md"
}
main "$@"      # on the last line: half a download does nothing
