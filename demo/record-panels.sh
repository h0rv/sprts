#!/usr/bin/env bash
set -euo pipefail

# Requires ImageMagick and the Chrome browser used by check:layout.
# Both scenes use local fixtures, so this does not depend on a live game.
cd "$(dirname "$0")/.."
frames=$(mktemp -d)
trap 'rm -rf "$frames"' EXIT
mise exec -- zig build
mise exec -- node tools/check-layout.mjs "$frames"
args=()
for file in "$frames"/*.png; do
    name=${file##*/}
    delay=${name#*-}
    args+=(-delay "${delay%.png}" "$file")
done
magick "${args[@]}" -strip -colors 96 -layers Optimize -loop 0 assets/panels.gif
