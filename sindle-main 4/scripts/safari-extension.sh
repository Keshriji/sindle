#!/bin/bash
# Turns the Extension folder into a Safari extension and builds it. Needs Xcode (the full app, not only the
# command line tools) because Safari only loads extensions that live inside an app.
#
#   ./scripts/safari-extension.sh
#
# The app and the extension are signed with an Apple certificate, so Safari lists the extension with no
# developer switch and no "unsigned" warning. To get one: Xcode > Settings > Accounts > sign in with
# your Apple ID > Manage Certificates > + > Apple Development. The script finds that certificate by
# itself. If it says the chain is not trusted, add Apple's WWDR G3 certificate:
#   curl -LO https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer
#   security import AppleWWDRCAG3.cer -k ~/Library/Keychains/login.keychain-db
# Use a Developer ID instead with:
#   SIGN_ID="Developer ID Application: Your Name (TEAMID)" ./scripts/safari-extension.sh
#
# Afterwards:
#   1. Open the app that was built (the script opens its folder).
#   2. Safari > Settings > Extensions: tick "Spindle Bridge".
#   3. In the same place, set website access to "Always Allow on Every Website".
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

# The converter derives the parent app bundle id from the app name (e.g. com.example.spindle.Spindle-Bridge)
# but the extension id from --bundle-identifier (e.g. com.example.spindle.bridge.Extension). The
# mismatch fails embedded-binary validation. Align the parent id to the extension's base id.
PROJ="$(find "$OUT" -maxdepth 2 -name '*.xcodeproj' | head -1)"
python3 - "$PROJ/project.pbxproj" <<'PY'
import re, sys
path = sys.argv[1]
s = open(path).read()
ids = set(re.findall(r'"PRODUCT_BUNDLE_IDENTIFIER":\s*"([^"]+)"', s))
ext_base = None
parent_id = None
for i in ids:
    if i.endswith(".Extension"):
        ext_base = i[:-len(".Extension")]
    else:
        parent_id = i
if ext_base and parent_id and parent_id != ext_base:
    s = s.replace(parent_id, ext_base)
    open(path, "w").write(s)
    print("patched bundle id:", parent_id, "->", ext_base)
PY

# Safari MV3 service workers are subject to CORS for fetch() (WebKit bug). Use the background page
# (scripts) instead, which is CORS-exempt when the host is listed in host_permissions.
python3 - "$OUT" <<'PY'
import json, glob, os, sys
root = sys.argv[1]
for p in glob.glob(os.path.join(root, "*", "* Extension", "Resources", "manifest.json")):
    with open(p) as f:
        m = json.load(f)
    bg = m.get("background", {})
    if "service_worker" in bg:
        del bg["service_worker"]
        m["background"] = bg
        with open(p, "w") as f:
            json.dump(m, f, indent=2)
            f.write("\n")
        print("patched manifest:", p)
PY

# Safari lists a Safari web extension only when a certificate that Apple issued signs it. Use the best
# such certificate on this Mac. A certificate you made yourself on this Mac is not enough: measured,
# Safari still leaves the extension out of its list.
find_sign_id() {
  local want found=""
  for want in "Developer ID Application" "Apple Development" "Apple Distribution"; do
    found="$(security find-identity -v -p codesigning \
      | sed -n "s/.*\"\($want[^\"]*\)\".*/\1/p" | head -1)"
    if [ -n "$found" ]; then
      printf '%s' "$found"
      return 0
    fi
  done
  return 0
}

SIGN_ID="${SIGN_ID:-}"
[ -z "$SIGN_ID" ] && SIGN_ID="$(find_sign_id)"

# A certificate can be in the keychain and still be unusable, with 0 valid identities, when Apple's
# intermediate certificate is missing. Add it, then look again.
if [ -z "$SIGN_ID" ]; then
  if security find-certificate -c "Apple Development" >/dev/null 2>&1 \
    || security find-certificate -c "Developer ID Application" >/dev/null 2>&1 \
    || security find-certificate -c "Apple Distribution" >/dev/null 2>&1; then
    echo "A certificate is present but not usable. Adding Apple's WWDR G3 certificate..."
    TMPDIR_SIGN="$(mktemp -d)"
    if curl -sSfL -o "$TMPDIR_SIGN/wwdrg3.cer" https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer; then
      security import "$TMPDIR_SIGN/wwdrg3.cer" -k "$HOME/Library/Keychains/login.keychain-db" >/dev/null 2>&1 || true
    fi
    rm -rf "$TMPDIR_SIGN"
    SIGN_ID="$(find_sign_id)"
    [ -n "$SIGN_ID" ] && echo "Certificate is usable now."
  fi
fi

if [ -z "$SIGN_ID" ]; then
  SIGN_ID="-"
  echo "NOTE: this Mac has no certificate from Apple, so the build is signed ad-hoc." >&2
  echo "      Safari shows the extension only while Settings > Developer > Allow unsigned extensions" >&2
  echo "      is on, and that switch resets each time Safari quits." >&2
  echo "      To remove the switch: sign in with your Apple ID in Xcode (Settings > Accounts), then" >&2
  echo "      run this script again. It finds that certificate by itself." >&2
fi
echo "Signing with: $SIGN_ID"

xcodebuild -project "$PROJ" -scheme "$NAME" -configuration Release \
  -derivedDataPath "$OUT/derived" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build

APP="$(find "$OUT/derived/Build/Products/Release" -maxdepth 1 -name '*.app' | head -1)"

# Xcode will not sign with a certificate that has no team profile, so sign both bundles here, after the
# build. Safari reads this signature before it lists the extension.
EXT="$APP/Contents/PlugIns/$(basename "$APP" .app) Extension.appex"
# macOS refuses to register an extension that is not sandboxed. The build above does not apply the
# entitlements, because it does not sign, so pass them here.
if [ -d "$EXT" ]; then
  codesign --force --options runtime --entitlements Extension/Extension.entitlements \
    --sign "$SIGN_ID" "$EXT"
fi
if [ -d "$APP/Contents/Frameworks" ]; then
  while read -r item; do
    codesign --force --options runtime --sign "$SIGN_ID" "$item"
  done < <(find "$APP/Contents/Frameworks" -maxdepth 1 -name '*.framework' -o -maxdepth 1 -name '*.dylib')
fi
codesign --force --options runtime --sign "$SIGN_ID" "$APP"

if [ "${SIGN_ID}" != "-" ]; then
  codesign --verify --deep --strict "$APP" || {
    echo "The signature does not verify. Safari will not list the extension." >&2
    exit 1
  }
fi

echo "Built: $APP"
echo "Signature on the app:"
codesign -dv --verbose=2 "$APP" 2>&1 | grep -E 'Authority|TeamIdentifier|Signature|Sealed Resources' || true
EXT="$APP/Contents/PlugIns/$(basename "$APP" .app) Extension.appex"
if [ -d "$EXT" ]; then
  echo "Signature on the extension:"
  codesign -dv --verbose=2 "$EXT" 2>&1 | grep -E 'Authority|TeamIdentifier|Signature|Sealed Resources' || true
fi
if [ -z "${CI:-}" ]; then
  open -R "$APP"
  open "$APP"
fi
