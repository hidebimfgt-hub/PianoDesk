#!/bin/zsh
cd "$(dirname "$0")/.." || exit 1
set -eu
mkdir -p build/harmony2/tests
p=build/harmony2/tests
swiftc -swift-version 5 -emit-library -enable-testing -emit-module -module-name PDTest -emit-module-path "$p/PDTest.swiftmodule" Sources/{Plan,MIDI,Harmony}.swift Plugin/{Panel,DirectionParser,Reharmonize,HarmonyAI,Transfer}.swift -o "$p/libPDTest.dylib"
for f in TheoryTest ParserTest RollTest PlacementTest; do
  (echo '@testable import PDTest';cat Plugin/$f.swift) > "$p/$f.swift"
  swiftc -parse-as-library -I "$p" -L "$p" -lPDTest "$p/$f.swift" -o "$p/$f"
  "$p/$f"
done
