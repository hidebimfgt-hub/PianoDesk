#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/aubs
if ! test -f build/AudioUnitSDK/include/AudioUnitSDK/AUBase.h; then
 git clone -q https://github.com/apple/AudioUnitSDK.git build/AudioUnitSDK
 git -C build/AudioUnitSDK checkout -q bd98b31feff57a15989fcfab4cd86dc63382b1ac
fi
cd build/AudioUnitSDK
for f in src/AudioUnitSDK/*.cpp;do echo "$f";done | xargs -P 4 -n 1 sh -c 'clang++ -std=c++23 -fvisibility=hidden -O2 -Iinclude -c "$0" -o "../aubs/$(basename "$0" .cpp).o"'
