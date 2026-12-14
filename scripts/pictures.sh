#!/bin/bash
# Redraws the README pictures in docs/ from the example talk. Nothing appears on screen. Needs ffmpeg.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
swift build -c release
BIN="$(swift build -c release --show-bin-path)/ClockCue"
export CLOCKCUE_HOME="$T/talks"
"$BIN" --import example/deck.html example/speech.md
"$BIN" --demo "$T/frames"
"$BIN" --check "$T/shots"
mkdir -p docs
ffmpeg -v error -y -framerate 12 -i "$T/frames/%04d.png" -vf "split[a][b];[a]palettegen=max_colors=160:stats_mode=full[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" docs/demo.gif
cp "$T/shots/library-light.png" docs/library.png
ls -la docs
