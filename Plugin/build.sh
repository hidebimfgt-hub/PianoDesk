#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
link="build/PianoDesk Link.app/Contents/MacOS/PianoDeskLink"
for input in Plugin/{LogicLink.swift,Transfer.swift,link.sh} Sources/{Plan,MIDI}.swift; do
 if [[ ! -f "$link" || "$input" -nt "$link" ]]; then zsh Plugin/link.sh; break; fi
done
test -f build/aubs/AUBase.o || zsh Plugin/sdk.sh
dest=build/PianoDesk.component/Contents
mkdir -p "$dest"/{MacOS,Resources}
cp Plugin/Info.plist "$dest"
cp build/AudioUnitSDK/LICENSE.txt "$dest/Resources"
zsh copy-velocity.sh "$dest/Resources"
clang++ -std=c++23 -O2 -fvisibility=hidden -fobjc-arc -Ibuild/AudioUnitSDK/include -c Plugin/Unit.mm -o build/unit.o
if test -f Plugin/Panel.swift; then
 swiftc -swift-version 5 -Onone -module-name PDInsert -emit-object -whole-module-optimization Sources/{MIDI,Harmony,Plan}.swift Plugin/{Panel,Transfer,DirectionParser,Reharmonize,HarmonyAI}.swift -o build/panel.o
 clang++ -bundle -Wl,-dead_strip -framework AudioToolbox -framework CoreMIDI -framework CoreAudio -framework AppKit -F"$(xcrun --show-sdk-path)/System/Library/Frameworks" -L"$(xcrun --show-sdk-path)/usr/lib/swift" -L"$(dirname "$(xcrun -f swiftc)")/../lib/swift/macosx" build/panel.o build/unit.o build/aubs/*.o -o "$dest/MacOS/PianoDeskFX"
else
 clang++ -bundle -Wl,-dead_strip -framework AudioToolbox -framework CoreMIDI -framework CoreAudio -framework AppKit build/unit.o build/aubs/*.o -o "$dest/MacOS/PianoDeskFX"
fi
codesign --force -s - build/PianoDesk.component
codesign -v --strict build/PianoDesk.component
