#!/bin/sh
set -eu
cd "$(dirname "$0")"
[ "$(uname -s)" = Darwin ] || { echo 'Run this on macOS with Xcode command-line tools installed.' >&2; exit 1; }
swift build -c release
bin=$(swift build -c release --show-bin-path)
app='release/Spindle.app'
mkdir -p "$app/Contents/MacOS"
cp "$bin/Spindle" "$app/Contents/MacOS/Spindle"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
printf 'Built %s\n' "$app"
