#!/bin/bash
# Download a sample of the SingleStepTests "v20" suite (MIT licence, by Daniel
# Balsom): recordings of single instructions executed by a real NEC V20.
# https://github.com/SingleStepTests/v20
#
# The first 300 KB of each opcode file is enough for several hundred tests per
# opcode; the complete suite is about ten times larger. Kept outside the repo.
set -e
OUT="${PSION_V20_DIR:-${PSION_BUILD_DIR:-/tmp/psionbuild}/v20}"
REPO=SingleStepTests/v20
DIR=v1_native_binary
mkdir -p "$OUT"
COMMIT=ac81c1125c0450da88b5bb420f015584afee58c9
BASE="https://raw.githubusercontent.com/$REPO/$COMMIT/$DIR"
# The names are kept here: listing them through GitHub's API is rate limited.
tr -s ' \n' '\n' < "$(dirname "$0")/v20_opcodes.txt" | sed '/^$/d; s/$/.MOO.gz/' > "$OUT/list"
xargs -P 8 -I{} sh -c '[ -s "$1/{}" ] || { curl -fsSL --retry 3 -r 0-307199 -o "$1/{}.part" "$2/{}" && mv "$1/{}.part" "$1/{}"; }' _ "$OUT" "$BASE" < "$OUT/list"
if [ ! -s "$OUT/metadata.json" ]; then
  curl -fsSL --retry 3 -o "$OUT/metadata.json.part" "$BASE/metadata.json"
  mv "$OUT/metadata.json.part" "$OUT/metadata.json"
fi
echo "$(ls "$OUT" | grep -c 'MOO.gz$') of $(wc -l < "$OUT/list" | tr -d ' ') opcode files in $OUT"
[ "$(ls "$OUT" | grep -c 'MOO.gz$')" = "$(wc -l < "$OUT/list" | tr -d ' ')" ]
