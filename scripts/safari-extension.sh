#!/bin/bash
# Turns the Extension folder into a Safari extension and builds it. Needs Xcode (the full app, not only the
# command line tools) because Safari only loads extensions that live inside an app.
#
#   ./scripts/safari-extension.sh
#
# Afterwards:
#   1. Open the app that was built (the script opens its folder).
#   2. Safari > Settings > Advanced: tick "Show features for web developers".
#   3. Safari > Develop > Allow Unsigned Extensions (asked again after every Safari restart for a locally built extension).
#   4. Safari > Settings > Extensions: tick "Spindle Bridge" and choose "Always Allow on Every Website".
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="Spindle Bridge"
OUT="build/SafariExtension"
rm -rf "$OUT"
mkdir -p "$OUT"

xcrun safari-web-extension-converter Extension \
  --project-location "$OUT" --app-name "$NAME" \
  --bundle-identifier com.example.spindle.bridge \
  --macos-only --no-open --no-prompt --copy-resources

# Safari's background page talks to Spindle on 127.0.0.1 over plain http; allow local networking for the extension.
PB=/usr/libexec/PlistBuddy
find "$OUT" -name Info.plist -not -path "*/build/*" | while read -r plist; do
  if "$PB" -c "Print :NSExtension" "$plist" >/dev/null 2>&1; then
    "$PB" -c "Add :NSAppTransportSecurity dict" "$plist" 2>/dev/null || true
    "$PB" -c "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true" "$plist" 2>/dev/null || true
  fi
done

PROJ="$(find "$OUT" -maxdepth 2 -name '*.xcodeproj' | head -1)"
xcodebuild -project "$PROJ" -scheme "$NAME" -configuration Release \
  -derivedDataPath "$OUT/derived" CODE_SIGN_IDENTITY="-" CODE_SIGNING_ALLOWED=YES build

APP="$(find "$OUT/derived/Build/Products/Release" -maxdepth 1 -name '*.app' | head -1)"
echo "Built: $APP"
if [ -z "${CI:-}" ]; then
  open -R "$APP"
  open "$APP"
fi
