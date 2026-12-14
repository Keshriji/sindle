#!/bin/bash
set -e
cd "$(dirname "$0")"
swift build -c release
BIN=$(swift build -c release --show-bin-path)
APP="build/Spindle.app"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/Spindle" "$APP/Contents/MacOS/Spindle"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign "Apple Development: 919201072149 (G255963U93)" "$APP"
echo "Built and signed: $APP"