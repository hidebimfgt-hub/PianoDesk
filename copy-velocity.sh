#!/bin/zsh
# Called from the project root with the bundle's Resources directory.
set -eu
if [[ -f Resources/Velocity.json ]]; then
  cp Resources/Velocity.json "$1/Velocity.json"
else
  echo "Using synthetic piano dynamics (no local performance profile)." >&2
  # Three dynamics levels x 16 positions per bar x 29 pitch bands.
  awk 'BEGIN {
    printf "["
    for (i=0; i<1392; i++) {
      slot=int(i/29)%16
      printf "%s%d", i ? "," : "", 60+14*int(i/464)+(slot==0 ? 8 : slot%4==0 ? 4 : 0)
    }
    print "]"
  }' > "$1/Velocity.json"
fi
