#!/bin/bash
# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
# Builds Onylith.app with Apple's Command Line Tools only.  build.sh [check]   check: quick build with the tests in it, in .cache/app
set -euo pipefail; cd "$(dirname "$0")"; R=$(cd .. && pwd); W=$R/.cache/app; mkdir -p "$W"; CLT=/Library/Developer/CommandLineTools
# Some Macs have two files that define the same module in the Command Line Tools (a leftover of an older version). Hide the old one from the compiler, change nothing on the system.
OV=(); if [ -f $CLT/usr/include/swift/module.modulemap ] && [ -f $CLT/usr/include/swift/bridging.modulemap ]; then : > "$W/empty.modulemap"
  echo "{\"version\":0,\"case-sensitive\":\"false\",\"roots\":[{\"type\":\"directory\",\"name\":\"$CLT/usr/include/swift\",\"contents\":[{\"type\":\"file\",\"name\":\"module.modulemap\",\"external-contents\":\"$W/empty.modulemap\"}]}]}" > "$W/vfs.yaml"; OV=(-vfsoverlay "$W/vfs.yaml" -Xcc -ivfsoverlay -Xcc "$W/vfs.yaml"); fi
F=(-swift-version 5 -parse-as-library -target arm64-apple-macos15.0 -module-cache-path "$W/modules" ${OV[@]+"${OV[@]}"})
if [ "${1:-}" = check ]; then OUT=$W/check; FLAGS=(-Onone -D CHECKS); FILES=(Sources/*.swift Checks.swift Shots.swift); else OUT=$R/app/dist; FLAGS=(-O -wmo); FILES=(Sources/*.swift); fi
A=$OUT/Onylith.app; [ -x "$W/icon" ] && [ "$W/icon" -nt icon.swift ] || swiftc -swift-version 5 -module-cache-path "$W/modules" ${OV[@]+"${OV[@]}"} icon.swift -o "$W/icon"
mkdir -p "$OUT"; swiftc "${F[@]}" "${FLAGS[@]}" -module-name Onylith "${FILES[@]}" -o "$W/Onylith.new"
rm -rf "$A"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources/engine/bin" "$A/Contents/Resources/engine/src"
mv "$W/Onylith.new" "$A/Contents/MacOS/Onylith"; cp Info.plist "$A/Contents/"
rm -rf "$W/Onylith.iconset"; "$W/icon" "$W/Onylith.iconset"; iconutil -c icns "$W/Onylith.iconset" -o "$A/Contents/Resources/Onylith.icns"
E=$A/Contents/Resources/engine; cp "$R/bin/engine" "$E/bin/"; cp "$R"/src/{kernels,wide,moe,nemo}.metal "$R/src/stats.html" "$E/src/"; cp -c "$R"/models/own/tokenizer*.bin "$E/"; cp -R "$R/licences" "$E/"; cp "$R/THIRD_PARTY.md" "$E/licences/Overview.md"; cp "$R/LICENSE" "$E/licences/Onylith.txt"
cp "$R/tools/models.json" "$A/Contents/Resources/"; mkdir -p "$A/Contents/Resources/en.lproj"
# Signed for this Mac only ("-"). For other people's Macs an Apple Developer certificate and notarization are needed: SIGN="Developer ID Application: ..." ./build.sh
S=${SIGN:--}; O=(); [ "$S" = - ] || O=(--options runtime --timestamp); codesign --force -s "$S" ${O[@]+"${O[@]}"} "$E/bin/engine"; codesign --force -s "$S" ${O[@]+"${O[@]}"} "$A"; codesign --verify --strict "$A"; echo "built $A"
