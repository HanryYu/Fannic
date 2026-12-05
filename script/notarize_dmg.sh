#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Resources/Info.plist")"
DMG_PATH="${1:-$ROOT_DIR/dist/Fannic-${APP_VERSION}-arm64.dmg}"
APP_PATH="$ROOT_DIR/dist/Fannic.app"
NOTARY_PROFILE="${FANLINE_NOTARY_PROFILE:-fannic-notary}"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    cat <<'HELP'
Usage: script/notarize_dmg.sh [path/to/Fannic-<version>-arm64.dmg]

Submit a Developer ID-signed DMG to Apple's notarization service, staple the
ticket, and verify Gatekeeper acceptance.

Option 1 — Keychain profile (one-time setup):
  xcrun notarytool store-credentials "fannic-notary" \
    --apple-id "you@example.com" \
    --team-id "YOUR_TEAM_ID"

Option 2 — Non-interactive App Store Connect API key:
  APP_STORE_CONNECT_PRIVATE_KEY_PATH=/path/to/AuthKey.p8 \
  APP_STORE_CONNECT_KEY_ID=KEYID \
  APP_STORE_CONNECT_ISSUER_ID=ISSUER_UUID \
  ./script/notarize_dmg.sh

Environment:
  FANLINE_NOTARY_PROFILE  Keychain profile name (default: fannic-notary)
HELP
    exit 0
fi

[[ -f "$DMG_PATH" ]] || { echo "notarize_dmg: DMG not found: $DMG_PATH" >&2; exit 1; }
command -v xcrun >/dev/null 2>&1 || { echo "notarize_dmg: xcrun not found (install Xcode)" >&2; exit 1; }

NOTARY_AUTH_ARGS=()
if [[ -n "${APP_STORE_CONNECT_PRIVATE_KEY_PATH:-}" && -n "${APP_STORE_CONNECT_KEY_ID:-}" && -n "${APP_STORE_CONNECT_ISSUER_ID:-}" ]]; then
    [[ -f "$APP_STORE_CONNECT_PRIVATE_KEY_PATH" ]] || { echo "notarize_dmg: private key file not found" >&2; exit 1; }
    NOTARY_AUTH_ARGS=(--key "$APP_STORE_CONNECT_PRIVATE_KEY_PATH" --key-id "$APP_STORE_CONNECT_KEY_ID" --issuer "$APP_STORE_CONNECT_ISSUER_ID")
else
    NOTARY_AUTH_ARGS=(--keychain-profile "$NOTARY_PROFILE")
fi

echo "Verifying DMG signature before submission..."
codesign --verify --verbose=2 "$DMG_PATH"

echo "Submitting $DMG_PATH for Apple notarization..."
xcrun notarytool submit "$DMG_PATH" "${NOTARY_AUTH_ARGS[@]}" --wait

echo "Stapling notarization ticket..."
xcrun stapler staple "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"
if [[ -d "$APP_PATH" ]]; then
    xcrun stapler staple "$APP_PATH"
    xcrun stapler validate "$APP_PATH"
fi

echo "Checking Gatekeeper assessment..."
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH"
echo "Notarized and verified: $DMG_PATH"
