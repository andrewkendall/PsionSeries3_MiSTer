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
BASE="https://raw.githubusercontent.com/$REPO/main/$DIR"
curl -fsSL "https://api.github.com/repos/$REPO/contents/$DIR" |
  grep -o '"name": *"[^"]*\.MOO\.gz"' | cut -d'"' -f4 > "$OUT/list"
[ -s "$OUT/list" ] || { echo "could not list $REPO/$DIR"; exit 1; }
xargs -P 8 -I{} sh -c '[ -s "$1/{}" ] || { curl -fsSL --retry 3 -r 0-307199 -o "$1/{}.part" "$2/{}" && mv "$1/{}.part" "$1/{}"; }' _ "$OUT" "$BASE" < "$OUT/list"
curl -fsSL -o "$OUT/metadata.json" "$BASE/metadata.json"
echo "$(ls "$OUT" | grep -c 'MOO.gz$') of $(wc -l < "$OUT/list" | tr -d ' ') opcode files in $OUT"
