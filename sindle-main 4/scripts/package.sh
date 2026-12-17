#!/bin/bash
# Builds Spindle.app from the Swift package and wraps it in a .dmg.
# Run on a Mac (or on the GitHub macOS runner): ./scripts/package.sh
# Set SPINDLE_VERBOSE=1 for a full shell trace.
#
# Signing, all optional and read from the environment:
#   SPINDLE_SIGN_IDENTITY   codesigning identity name or SHA-1 (default "-" = ad-hoc)
#   SPINDLE_KEYCHAIN        keychain that holds that identity
#   SPINDLE_TIMESTAMP       1 to ask Apple for a secure timestamp (Developer ID only)
#   SPINDLE_NOTARY_APPLE_ID / SPINDLE_NOTARY_TEAM_ID / SPINDLE_NOTARY_PASSWORD
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "${SPINDLE_VERBOSE:-0}" = "1" ]; then set -x; fi

echo "==> Host: $(uname -m), macOS $(sw_vers -productVersion)"
swift --version || true
xcodebuild -version || true

echo "==> swift build -c release"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BIN="$BIN_DIR/Spindle"
if [ ! -f "$BIN" ]; then
  echo "error: expected executable at $BIN" >&2
  ls -la "$BIN_DIR" >&2 || true
  exit 1
fi
echo "==> Built: $(file "$BIN")"

APP="build/Spindle.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/dmg
cp "$BIN" "$APP/Contents/MacOS/Spindle"
chmod +x "$APP/Contents/MacOS/Spindle"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/Spindle.icns "$APP/Contents/Resources/Spindle.icns"
# Wallpapers are not bundled: the app downloads them from Cloudinary. Only the URL manifest travels inside.
cp Resources/wallpaper-urls.json "$APP/Contents/Resources/wallpaper-urls.json"
printf 'APPL????' > "$APP/Contents/PkgInfo"
# The browser extension travels inside the app so Settings can open it in Finder.
cp -R Extension "$APP/Contents/Resources/Extension"

echo "==> Signing"
SIGN_ID="${SPINDLE_SIGN_IDENTITY:--}"
# If no identity was chosen, try to find a stable Apple Development identity so that
# rebuilds keep the same code signature and the Keychain does not ask for a password.
if [ "$SIGN_ID" = "-" ]; then
  DETECTED="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development[^)]*)\)".*/\1/p' | head -1)"
  if [ -n "$DETECTED" ]; then
    SIGN_ID="$DETECTED"
    echo "    auto-detected identity: $SIGN_ID"
  fi
fi
SIGN_KIND="adhoc"
if [ "$SIGN_ID" = "-" ]; then
  echo "    ad-hoc: macOS sees a new code requirement on every launch, so Screen Recording"
  echo "    is granted again each time. Set SPINDLE_SIGN_IDENTITY to avoid that."
  codesign --force --deep --sign - --entitlements Spindle.entitlements "$APP"
else
  echo "    identity: $SIGN_ID"
  SIGN_ARGS=(--force --deep --sign "$SIGN_ID" --identifier com.example.spindle --options runtime --entitlements Spindle.entitlements)
  if [ -n "${SPINDLE_KEYCHAIN:-}" ]; then SIGN_ARGS+=(--keychain "$SPINDLE_KEYCHAIN"); fi
  if [ "${SPINDLE_TIMESTAMP:-0}" = "1" ]; then SIGN_ARGS+=(--timestamp); else SIGN_ARGS+=(--timestamp=none); fi
  if codesign "${SIGN_ARGS[@]}" "$APP"; then
    SIGN_KIND="identity"
  elif [ "${SPINDLE_REQUIRE_SIGNING:-0}" = "1" ]; then
    echo "::error::codesign with $SIGN_ID failed; refusing to build an unsigned release"
    exit 1
  else
    echo "::warning::codesign with $SIGN_ID failed; falling back to ad-hoc signing"
    codesign --force --deep --sign - --entitlements Spindle.entitlements "$APP"
    SIGN_KIND="adhoc-fallback"
  fi
fi
codesign --verify --strict --verbose=2 "$APP"

# Write down what macOS keys the permission on. If this changes between builds the grant
# is thrown away, so it belongs in the log and in the release notes.
DR="$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p')"
{
  echo "kind: $SIGN_KIND"
  echo "identity: $SIGN_ID"
  echo "designated requirement: $DR"
  printf 'dr_sha256 %s\n' "$(printf '%s' "$DR" | shasum -a 256 | cut -d' ' -f1)"
} | tee build/signature.txt

if [ -n "${SPINDLE_NOTARY_APPLE_ID:-}" ] && [ -n "${SPINDLE_NOTARY_TEAM_ID:-}" ] && [ -n "${SPINDLE_NOTARY_PASSWORD:-}" ]; then
  echo "==> Notarizing"
  ditto -c -k --keepParent "$APP" build/notarize.zip
  xcrun notarytool submit build/notarize.zip \
    --apple-id "$SPINDLE_NOTARY_APPLE_ID" \
    --team-id "$SPINDLE_NOTARY_TEAM_ID" \
    --password "$SPINDLE_NOTARY_PASSWORD" --wait
  xcrun stapler staple "$APP"
  rm -f build/notarize.zip
  echo "==> Notarized and stapled"
else
  echo "==> Not notarized (no notary credentials): right-click > Open on first launch"
fi

echo "==> Packaging dmg"
cp -R "$APP" build/dmg/
ln -s /Applications build/dmg/Applications
hdiutil create -volname Spindle -srcfolder build/dmg -ov -format UDZO build/Spindle.dmg

# Sign the DMG itself so the in-app updater can check its signature and Team ID before opening it.
if [ "$SIGN_KIND" = "identity" ]; then
  echo "==> Signing dmg"
  DMG_ARGS=(--force --sign "$SIGN_ID" --identifier com.example.spindle)
  if [ -n "${SPINDLE_KEYCHAIN:-}" ]; then DMG_ARGS+=(--keychain "$SPINDLE_KEYCHAIN"); fi
  if [ "${SPINDLE_TIMESTAMP:-0}" = "1" ]; then DMG_ARGS+=(--timestamp); else DMG_ARGS+=(--timestamp=none); fi
  codesign "${DMG_ARGS[@]}" build/Spindle.dmg
  codesign --verify --strict build/Spindle.dmg
else
  if [ "${SPINDLE_REQUIRE_SIGNING:-0}" = "1" ]; then
    echo "::error::dmg could not be signed with an Apple identity; refusing to release it"
    exit 1
  fi
  echo "::warning::dmg is not signed ($SIGN_KIND); the in-app updater will refuse it"
fi
printf 'dmg_sha256 %s\n' "$(shasum -a 256 build/Spindle.dmg | cut -d' ' -f1)" | tee -a build/signature.txt

echo "Done: build/Spindle.dmg"
