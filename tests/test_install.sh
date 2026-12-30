#!/bin/bash
# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
# The install script, with the packages in release/ from a server on this Mac and a home folder of its own. Touches nothing of the real user.
# Three parts that do not need each other run at the same time, each with its own home folder, server and folder for the lock.
cd "$(dirname "$0")/.."
if [ $# = 0 ]; then O=$(mktemp -d); for n in 1 2 3; do bash "$0" $n > "$O/$n" 2>&1 & done; wait; cat "$O"/1 "$O"/2 "$O"/3 | grep -v '^part '; n=$(cat "$O"/? | grep -c '^part . ok$'); rm -rf "$O"; [ "$n" = 3 ] && echo "ALL OK" || { echo WRONG; exit 1; }; exit; fi
PART=$1; R=$PWD; V=$(cat VERSION); T=$(mktemp -d); T=$(cd "$T" && pwd -P); bad=0; mkdir -p "$T/web/v$V" "$T/home" "$T/tmp"; P=$((8390 + PART))
for f in "onylith-engine-$V-macos-arm64.zip" "Onylith-$V.dmg"; do cp -c "release/$f" "$T/web/v$V/" || exit 1; done
(cd "$T/web" && exec python3 -m http.server $P --bind 127.0.0.1 >/dev/null 2>&1) & S=$!; trap 'kill $S 2>/dev/null; wait $S 2>/dev/null; rm -rf "$T"' EXIT; sleep 1
H="$T/home"; DATA="$H/Library/Application Support/Onylith"; APPS="$T/apps"; mkdir "$APPS"
go() { env -i HOME="$H" SHELL=/bin/zsh PATH=/usr/bin:/bin:/usr/sbin:/sbin TMPDIR="$T/tmp" ONYLITH_RELEASES=${FROM:-http://127.0.0.1:$P} ONYLITH_APPS="$APPS" /bin/bash -s -- "$@" < "${SCRIPT:-install.sh}" > "$T/out" 2>&1; }
ok() { local n=$1; shift; if "$@"; then echo "ok    $n"; else echo "WRONG $n"; sed 's/^/      /' "$T/out" | tail -5; bad=1; fi; }
said() { grep -qF -- "$1" "$T/out"; }
not() { ! "$@"; }

if [ $PART = 1 ]; then
go; ok "fresh install" said "is installed"; ok "  the app is there and whole" codesign --verify --strict "$APPS/Onylith.app"; ok "  not blocked by macOS" [ -z "$(xattr -r "$APPS/Onylith.app" | grep quarantine)" ]
ok "  the command says which version it is, from another folder" [ "$(cd / && env -i HOME="$H" PATH=/usr/bin:/bin "$H/.local/bin/onylith" version)" = "$V" ]
(cd / && env -i HOME="$H" PATH=/usr/bin:/bin "$H/.local/bin/onylith" chat) > "$T/out" 2>&1; ok "  it calls itself onylith" said "Get one with: onylith get"
(cd / && env -i HOME="$H" PATH=/usr/bin:/bin "$H/.local/bin/onylith" doctor) > "$T/out" 2>&1; ok "  doctor finds the program complete" said "engine in place"
own() { env -i HOME="$H" python3 -c "import sys;sys.path.insert(0,'$H/.onylith/tools');import place;print(place.own())"; }; ok "  the models of the app" [ "$(own)" = "$DATA/Models" ]; mkdir -p "$DATA"; echo "{\"modelFolder\": \"$T/else\"}" > "$DATA/settings.json"; ok "  also when another folder was chosen in the app" [ "$(own)" = "$T/else" ]; rm "$DATA/settings.json"; ok "  the path is in .zshrc once" [ "$(grep -c '.local/bin' "$H/.zshrc")" = 1 ]
ok "  a new terminal knows the command" [ "$(env -i HOME="$H" PATH=/usr/bin:/bin /bin/zsh -ic 'command -v onylith' 2>/dev/null)" = "$H/.local/bin/onylith" ]

mkdir -p "$DATA/Models/some-model" "$DATA/Chats" "$H/.onylith/.cache/prompts"; echo mine > "$DATA/Models/some-model/x"; echo chat > "$DATA/Chats/c"; echo kept > "$H/.onylith/.cache/prompts/p"; echo old > "$H/.onylith/tools/old.py"; echo old > "$H/.onylith/OLD.md"; echo OLD.md >> "$H/.onylith/.installed"; echo own > "$H/.onylith/of-the-user"; echo old > "$H/.onylith/VERSION"
go; ok "once more, as an update" said "is installed"; ok "  models, chats and saved text are still there" [ "$(cat "$DATA/Models/some-model/x" "$DATA/Chats/c" "$H/.onylith/.cache/prompts/p" | tr '\n' ' ')" = "mine chat kept " ]
ok "  a file of the user in that folder too" [ "$(cat "$H/.onylith/of-the-user")" = own ]; ok "  old files of the program are gone" [ ! -e "$H/.onylith/tools/old.py" -a ! -e "$H/.onylith/OLD.md" -a "$(cat "$H/.onylith/VERSION")" = "$V" ]; ok "  still one line in .zshrc" [ "$(grep -c '.local/bin' "$H/.zshrc")" = 1 ]; ok "  nothing half left behind" [ -z "$(find "$H/.onylith" "$APPS" -maxdepth 1 \( -name .new -o -name .old -o -name '.Onylith-*' \))" ]

sed "s/^DMG_SHA=./DMG_SHA=x/" install.sh > "$T/other.sh"; echo before > "$H/.onylith/VERSION"; SCRIPT=$T/other.sh go; ok "another SHA-256: refused" said "is not the file it should be"; ok "  and nothing was changed" [ "$(cat "$H/.onylith/VERSION")" = before ]
FROM=http://127.0.0.1:$P/none go; ok "file not there: refused" said "could not be downloaded"
sed '$d' install.sh > "$T/half.sh"; rm -rf "$T/home2"; H2=$H; H=$T/home2; mkdir "$H"; SCRIPT=$T/half.sh go; ok "a script that arrived half does nothing" [ -z "$(ls -A "$H")" ]; H=$H2
go --wrong; ok "an unknown option" said "I do not know the option"

printf '#include <unistd.h>\nint main(){sleep(60);}' > "$T/w.c"; clang -o "$T/w" "$T/w.c"; cp "$H/.onylith/bin/engine" "$T/engine"; cp "$T/w" "$H/.onylith/bin/engine"; "$H/.onylith/bin/engine" & W=$!; sleep 0.3
go; ok "while it is running: refused" said "is running in a terminal"; go --uninstall; ok "  also to remove it" said "is running in a terminal"; kill $W; wait $W 2>/dev/null

cp "$APPS/Onylith.app/Contents/MacOS/Onylith" "$T/real"; cp "$T/w" "$APPS/Onylith.app/Contents/MacOS/Onylith"; "$APPS/Onylith.app/Contents/MacOS/Onylith" & W=$!; sleep 0.3; go; ok "while the app is open: refused" said "the app is open"; kill $W; wait $W 2>/dev/null; cp "$T/real" "$APPS/Onylith.app/Contents/MacOS/Onylith"

go --uninstall; ok "remove leaves what is not ours" [ "$(ls -A "$H/.onylith")" = of-the-user ]; ok "  and says so" said "it is not ours"; rm -r "$H/.onylith"; go --uninstall; ok "remove when there is nothing" said "is not installed for this account"; go; go --uninstall; ok "remove" [ ! -e "$H/.onylith" -a ! -e "$H/.local/bin/onylith" -a ! -L "$H/.local/bin/onylith" -a ! -e "$APPS/Onylith.app" ]; ok "  models and chats stay" [ "$(cat "$DATA/Models/some-model/x" "$DATA/Chats/c" | tr '\n' ' ')" = "mine chat " ]; ok "  our line is out of .zshrc" not grep -q onylith "$H/.zshrc"
echo '# mine' > "$H/.zshrc"; mkdir -p "$APPS/Onylith.app/Contents"; echo other > "$H/.local/bin/onylith"; go; ok "another program with the name of the app: left alone" said "is another program"; ok "  and another command too" [ "$(cat "$H/.local/bin/onylith")" = other ]; rm -r "$APPS/Onylith.app"
go --uninstall; ok "remove leaves the other command and .zshrc" [ "$(cat "$H/.local/bin/onylith")" = other -a "$(grep -c '# mine' "$H/.zshrc")" = 1 ]; rm "$H/.local/bin/onylith"
mkdir -p "$H/.onylith"; echo x > "$H/.onylith/something"; go --no-app; ok "a folder of something else: refused" said "already holds something else"; rm -r "$H/.onylith"
go --no-app; ok "only the command" [ -x "$H/.onylith/onylith" -a ! -e "$APPS/Onylith.app" ]; go --uninstall; go --app-only; ok "only the app" [ -d "$APPS/Onylith.app" -a ! -e "$H/.onylith" ]
go --uninstall; go --uninstall --no-app; ok "two options at a time: refused" said "one option at a time"
fi; if [ $PART = 2 ]; then
# started twice: the lock of a run that is still going, and of one that is gone
L=$T/tmp/onylith-install-$(id -u); sleep 60 & W=$!; mkdir "$L"; echo $W > "$L/pid"; go; ok "already running in another window: refused" said "already running in another window"; ok "  and leaves the lock of the other alone" [ "$(cat "$L/pid")" = $W ]; kill $W; wait $W 2>/dev/null; go; ok "a lock that was left behind is no problem" said "is installed"; ok "  and it is gone afterwards" [ ! -e "$L" ]
# stopped at many moments: the next run always repairs it, and what is there is whole
n=0; for w in 0.15 0.3 0.45 0.6 0.75 0.9 1.1 1.3 1.6; do env -i HOME="$H" SHELL=/bin/zsh PATH=/usr/bin:/bin:/usr/sbin:/sbin TMPDIR="$T/tmp" ONYLITH_RELEASES=http://127.0.0.1:$P ONYLITH_APPS="$APPS" /bin/bash install.sh > "$T/out" 2>&1 & W=$!; sleep $w; kill -TERM $W 2>/dev/null; wait $W 2>/dev/null; codesign --verify --strict "$APPS/Onylith.app" 2>/dev/null && [ "$(env -i HOME="$H" PATH=/usr/bin:/bin "$H/.onylith/onylith" version)" = "$V" ] && n=$((n + 1)); done; ok "stopped at nine moments: always a whole program and app" [ $n = 9 ]; go; ok "  and the next run is fine" said "is installed"; go --uninstall
mkdir -p "$H/.onylith/models"; : > "$H/.onylith/.installed"; go --no-app; ok "a first run that was cut off can go on" said "is installed"; go --uninstall
fi; if [ $PART = 3 ]; then
# files of the shell
printf 'a\0b\nmine' > "$H/.zshrc"; cp "$H/.zshrc" "$T/z"; go --no-app; go --uninstall; ok ".zshrc with a strange byte and no last newline comes back whole" [ "$(xxd -p "$H/.zshrc")" = "$(xxd -p "$T/z")0a" ]
echo '# mine' > "$H/.zshrc"; chmod 444 "$H/.zshrc"; go; ok "a .zshrc that is read only: still installed" said "is installed"; ok "  and says how to start it" said "$H/.onylith/onylith get qwen4"; go --uninstall; ok "  and not changed" [ "$(cat "$H/.zshrc")" = '# mine' ]; chmod 644 "$H/.zshrc"
echo 'export MYTOOL=yes' > "$H/.profile"; env -i HOME="$H" SHELL=/bin/bash PATH=/usr/bin:/bin:/usr/sbin:/sbin TMPDIR="$T/tmp" ONYLITH_RELEASES=http://127.0.0.1:$P ONYLITH_APPS="$APPS" /bin/bash -s -- --no-app < install.sh > "$T/out" 2>&1; ok "bash with only .profile: still read" [ "$(env -i HOME="$H" /bin/bash -lc 'echo $MYTOOL $(command -v onylith)')" = "yes $H/.local/bin/onylith" ]; go --uninstall; ok "  and clean after removing" [ "$(cat "$H/.profile")" = 'export MYTOOL=yes' -a ! -e "$H/.bash_profile" ]
ln -s /nowhere "$H/.local/bin/onylith"; go --no-app; ok "a link of the user that leads nowhere: left alone" [ "$(readlink "$H/.local/bin/onylith")" = /nowhere ]; go --uninstall; rm "$H/.local/bin/onylith"
go; chflags uchg "$APPS/Onylith.app"; go; ok "a locked app: refused" said "Is it locked?"; ok "  and still whole" codesign --verify --strict "$APPS/Onylith.app"; chflags nouchg "$APPS/Onylith.app"; go; ok "  unlocked: fine" said "is installed"; go --uninstall
# a home folder on a disk that is almost full
hdiutil create -quiet -size 170m -fs APFS -volname onylith-test "$T/small.dmg" && mkdir "$T/vol" && hdiutil attach -quiet -nobrowse -mountpoint "$T/vol" "$T/small.dmg"; H2=$H; H=$T/vol/home; mkdir "$H"; for i in $(seq 3000); do echo "# line $i of the user"; done > "$H/.zshrc"; cp "$H/.zshrc" "$T/z"
mkfile 120m "$T/vol/fill"; go --no-app; ok "disk full: stopped" said "Stopped before it was finished"; ok "  .zshrc is whole" cmp -s "$H/.zshrc" "$T/z"; rm "$T/vol/fill"; go --no-app; ok "  with room again: fine" said "is installed"
dd if=/dev/zero of="$T/vol/fill" bs=1m 2>/dev/null; dd if=/dev/zero of="$T/vol/fill2" bs=512 2>/dev/null; mv "$H/.onylith/.installed" "$T/list"; go --uninstall; ok "remove on a full disk, nothing freed: .zshrc keeps every line" [ "$(grep -c "^# line" "$H/.zshrc")" = 3000 ]; ok "  and no half copy is left" [ -z "$(ls "$H"/.zshrc.* 2>/dev/null)" ]; rm "$T/vol/fill2" "$T/vol/fill"; cp "$T/list" "$H/.onylith/.installed"; go --uninstall; ok "  with room again: our line is out" cmp -s "$H/.zshrc" "$T/z"; H=$H2; hdiutil detach -quiet -force "$T/vol"
fi
ok "no disk image left open" not grep -q "$T" <(hdiutil info)
[ $bad = 0 ] && echo "part $PART ok" || { echo "part $PART WRONG"; exit 1; }
