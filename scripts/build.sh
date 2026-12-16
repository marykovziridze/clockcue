#!/bin/bash
# Builds build/ClockCue.app. It does not open it.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP=build/ClockCue.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Resources/icon.png is drawn from icon.svg.
SET="$(mktemp -d)/icon.iconset"; mkdir "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/icon.png --out "$SET/icon_${s}x$s.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) Resources/icon.png --out "$SET/icon_${s}x$s@2x.png" >/dev/null
done
rm -f "$APP/Contents/Resources/"*.icns   # a new picture gets a new name, or macOS keeps showing the old one
iconutil -c icns "$SET" -o "$APP/Contents/Resources/icon-marks.icns"
cp "$(swift build -c release --show-bin-path)/ClockCue" "$APP/Contents/MacOS/ClockCue"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.marykovziridze.clockcue</string>
<key>CFBundleName</key><string>ClockCue</string>
<key>CFBundleExecutable</key><string>ClockCue</string>
<key>CFBundleIconFile</key><string>icon-marks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.3.0</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign -s - --force "$APP"
echo "Built $PWD/$APP"
