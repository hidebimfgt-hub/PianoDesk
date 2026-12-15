#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
dest="$HOME/Library/Audio/Plug-Ins/Components/PianoDesk2.component"
mkdir -p "$HOME/Applications" "$HOME/Library/Audio/Plug-Ins/Components"
if ! cmp -s "build/PianoDesk Link 2.app/Contents/MacOS/PianoDeskLink" "$HOME/Applications/PianoDesk Link 2.app/Contents/MacOS/PianoDeskLink"; then
 ditto "build/PianoDesk Link 2.app" "$HOME/Applications/PianoDesk Link 2.app"
fi
codesign --verify --strict "$HOME/Applications/PianoDesk Link 2.app"
ditto build/PianoDesk2.component "$dest"
codesign --verify --strict "$dest"
# ditto can preserve the previous directory timestamps and the AU registry's old version.
touch "$dest" "${dest:h}"
swift - <<'SWIFT'
import Foundation
import AudioToolbox
var d=AudioComponentDescription(componentType:0x61756d69,componentSubType:0x50645632,componentManufacturer:0x506e446b,componentFlags:0,componentFlagsMask:0)
let info=Bundle(path:"build/PianoDesk2.component")!.infoDictionary!
let expected=(info["AudioComponents"] as! [[String:Any]])[0]["version"] as! UInt32
var actual:UInt32=0
for _ in 0..<50 {
    if let component=AudioComponentFindNext(nil,&d),
       AudioComponentGetVersion(component,&actual)==noErr,actual==expected {break}
    RunLoop.current.run(until:Date(timeIntervalSinceNow:0.2))
}
guard actual==expected else {
    print("Audio Unit version mismatch: expected \(expected), got \(actual)")
    exit(1)
}
SWIFT
auval -v aumi PdV2 PnDk >build/auval.log 2>&1 || { tail -35 build/auval.log;exit 1; }
tail -8 build/auval.log
