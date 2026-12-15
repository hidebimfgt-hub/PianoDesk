#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
p=build/harmony2/tests
(echo '@testable import PDTest'; sed 's/@main struct ArrangementTest/struct ArrangementTest/' Plugin/ArrangementTest.swift;cat Plugin/StudioTest.swift) > "$p/StudioTest.swift"
swiftc -parse-as-library -I "$p" -L "$p" -lPDTest "$p/StudioTest.swift" -o "$p/StudioTest"
"$p/StudioTest"
clang++ -std=c++23 Plugin/Probe.cpp -framework AudioToolbox -framework CoreMIDI -framework CoreFoundation -o "$p/Probe"
"$p/Probe"
