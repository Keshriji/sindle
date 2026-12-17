#!/bin/bash
# Builds the Safari extension, installs it in /Applications, registers it, and opens Safari.
# No developer switch is needed: the app and its extension are signed with a real certificate.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Spindle Bridge"
BUILT="build/SafariExtension/derived/Build/Products/Release/$APP_NAME.app"
INSTALLED="/Applications/$APP_NAME.app"

echo "==> Building and signing the Safari extension"
./scripts/safari-extension.sh

echo "==> Installing to $INSTALLED"
rm -rf "$INSTALLED"
cp -R "$BUILT" "$INSTALLED"
xattr -dr com.apple.quarantine "$INSTALLED" 2>/dev/null || true

echo "==> Registering the extension"
pluginkit -r "$INSTALLED/Contents/PlugIns/$APP_NAME Extension.appex" 2>/dev/null || true
pluginkit -a "$INSTALLED/Contents/PlugIns/$APP_NAME Extension.appex" 2>/dev/null || true

echo "==> Opening the app once so Safari sees the extension"
open "$INSTALLED"
sleep 2

echo "==> Opening Safari"
open -a Safari

echo
echo "Done. In Safari:"
echo " 1. Settings > Extensions: tick '$APP_NAME'."
echo " 2. In the same place, set website access to 'Always Allow on Every Website'."
echo
echo "A build signed with a certificate from Apple needs nothing else."
echo "A build signed ad-hoc (the note above says so) is listed only while Settings > Developer >"
echo "Allow unsigned extensions is on, and that switch resets when Safari quits."
