#!/bin/zsh
set -eu
cd "$(dirname "$0")"
dest=build/PianoDesk.app/Contents
mkdir -p "$dest/MacOS" "$dest/Resources"
swiftc -swift-version 5 -O Sources/*.swift -o "$dest/MacOS/PianoDesk"
cp Info.plist "$dest"
cp Resources/PianoDesk.{js,icns} "$dest/Resources/"
zsh copy-velocity.sh "$dest/Resources"
codesign -s - --force build/PianoDesk.app
codesign --verify --strict build/PianoDesk.app
