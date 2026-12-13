#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/check.app/Contents/{MacOS,Resources}
cp Resources/* build/check.app/Contents/Resources
swiftc Sources/Plan.swift Sources/MIDI.swift Sources/Live.swift Sources/Harmony.swift Tests/HarmonyTest.swift Tests/Verify.swift -o build/check.app/Contents/MacOS/check
build/check.app/Contents/MacOS/check
