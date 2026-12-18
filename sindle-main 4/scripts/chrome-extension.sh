#!/bin/bash
# Packs the Extension folder into build/Spindle-Chrome-Extension.zip for the Chrome Web Store
# or for sharing. To use it right away in Chrome, Brave or Edge: open chrome://extensions,
# turn on Developer mode, choose Load unpacked, and pick the Extension folder.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="build/Spindle-Chrome-Extension.zip"
mkdir -p build
rm -f "$OUT"

python3 -m json.tool Extension/manifest.json >/dev/null
node --check Extension/background.js
node --check Extension/content.js
node --check Extension/popup.js

# manifest.json sits at the root of the zip, as the Chrome Web Store and Chrome both expect.
(cd Extension && zip -r -q "../$OUT" manifest.json background.js content.js popup.html popup.js icons -x "*.DS_Store")

echo "Built: $OUT ($(du -h "$OUT" | cut -f1 | tr -d ' '))"
echo
echo "Load it in Chrome, Brave or Edge:"
echo " 1. Open chrome://extensions"
echo " 2. Turn on Developer mode"
echo " 3. Choose Load unpacked and pick:"
echo "    $(pwd)/Extension"
