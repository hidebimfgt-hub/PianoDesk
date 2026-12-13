#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
dest="$HOME/Library/Audio/Plug-Ins/Components/PianoDesk.component"
mkdir -p "$HOME/Applications"
if ! cmp -s "build/PianoDesk Link.app/Contents/MacOS/PianoDeskLink" "$HOME/Applications/PianoDesk Link.app/Contents/MacOS/PianoDeskLink"; then
 ditto "build/PianoDesk Link.app" "$HOME/Applications/PianoDesk Link.app"
fi
codesign --verify --strict "$HOME/Applications/PianoDesk Link.app"
ditto build/PianoDesk.component "$dest"
codesign --verify --strict "$dest"
auval -v aumi PdFx PnDk >build/auval.log 2>&1 || { tail -35 build/auval.log;exit 1; }
tail -8 build/auval.log
