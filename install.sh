#!/bin/bash
# Builds ClockCue on this Mac, copies it to ~/Applications and opens it.
#   ./install.sh           check this Mac, then build and install
#   ./install.sh --remove  take the app out again; your talks stay
set -euo pipefail
cd "$(dirname "$0")"
ID="io.github.marykovziridze.clockcue"
# CLOCKCUE_APPS: install somewhere else and don't open it (for testing this script).
APPS="${CLOCKCUE_APPS:-$HOME/Applications}"
APP="$APPS/ClockCue.app"
TALKS="$HOME/Library/Application Support/ClockCue"

quit_app() { if [ -z "${CLOCKCUE_APPS:-}" ]; then pkill -f "^$APP/Contents/MacOS/ClockCue" 2>/dev/null && sleep 1 || true; fi; }

case "${1:-}" in
  "") ;;
  --remove)
    quit_app
    rm -rf "$APP"
    if [ -z "${CLOCKCUE_APPS:-}" ]; then defaults delete "$ID" >/dev/null 2>&1 || true; tccutil reset ScreenCapture "$ID" >/dev/null 2>&1 || true; fi
    echo "Removed $APP."
    if [ -d "$TALKS" ]; then echo "Your talks are still in \"$TALKS\". Delete that folder too if you don't need them."; fi
    exit 0 ;;
  *) echo "Unknown option: $1. Use ./install.sh, or ./install.sh --remove."; exit 1 ;;
esac

macos="$(sw_vers -productVersion)"
if [ "${macos%%.*}" -lt 15 ]; then echo "ClockCue needs macOS 15 or later; this Mac has $macos."; exit 1; fi
tools="$(xcode-select -p 2>/dev/null || true)"
if [ -z "$tools" ] || [ ! -d "$tools" ]; then echo "ClockCue needs Apple's command-line tools. Run: xcode-select --install"; exit 1; fi

echo "Building ClockCue. The first time takes a minute or two."
scripts/build.sh
mkdir -p "$APPS"
quit_app
rm -rf "$APP"
cp -R build/ClockCue.app "$APP"
# macOS ties the screen recording permission, which only "Check hiding" uses, to one exact build. After an update the old
# switch still looks on but no longer works, so it is cleared and macOS asks again.
if [ -z "${CLOCKCUE_APPS:-}" ]; then tccutil reset ScreenCapture "$ID" >/dev/null 2>&1 || true; fi
echo "Installed $APP"
if [ -z "${CLOCKCUE_APPS:-}" ]; then open "$APP"; fi
