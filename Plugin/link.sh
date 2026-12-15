#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
app="build/PianoDesk Link 2.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>PianoDesk Link 2</string>
<key>CFBundleIdentifier</key><string>local.pianodesk.link2</string>
<key>CFBundleExecutable</key><string>PianoDeskLink</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.0.0</string>
<key>CFBundleVersion</key><string>200</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
swiftc -D LINK -swift-version 5 Sources/{Plan,MIDI}.swift Plugin/{Transfer,LogicLink}.swift -o "$app/Contents/MacOS/PianoDeskLink"
codesign --force -s - "$app"
codesign -v --strict "$app"
