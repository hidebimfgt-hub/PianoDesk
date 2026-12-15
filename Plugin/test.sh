#!/bin/zsh
cd "$(dirname "$0")/.." || exit 1
set -eu
mkdir -p build/harmony2/tests
p=build/harmony2/tests
swiftc -swift-version 5 -emit-library -enable-testing -emit-module -module-name PDTest -emit-module-path "$p/PDTest.swiftmodule" Sources/{Plan,MIDI,Harmony}.swift Plugin/{Panel,Symbols,Performance,Phrases,Arrangement,ArrangerAPI,Studio,DirectionParser,Reharmonize,HarmonyAI,Transfer}.swift -o "$p/libPDTest.dylib"
for f in TheoryTest ParserTest RollTest PlacementTest ArrangementTest PhraseTest; do
  {
    echo '@testable import PDTest'
    if [[ "$f" == PhraseTest ]]; then sed 's/@main struct ArrangementTest/struct ArrangementTest/' Plugin/ArrangementTest.swift; fi
    cat Plugin/$f.swift
  } > "$p/$f.swift"
  swiftc -parse-as-library -I "$p" -L "$p" -lPDTest "$p/$f.swift" -o "$p/$f"
  "$p/$f"
done
clang++ -std=c++23 -Wall -Wextra Plugin/RangeTest.cpp -framework AudioToolbox -framework CoreMIDI -o "$p/RangeTest"
"$p/RangeTest"
