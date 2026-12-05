#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Resources/Info.plist")"
DMG_PATH="${1:-$ROOT_DIR/dist/Fannic-${APP_VERSION}-arm64.dmg}"
NOTARY_PROFILE="${FANLINE_NOTARY_PROFILE:-fannic-notary}"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    cat <<'HELP'
Usage: script/notarize_dmg.sh [path/to/Fannic-<version>-arm64.dmg]

Submit a Developer ID-signed DMG to Apple's notarization service, staple the
ticket, and verify Gatekeeper acceptance.

One-time credential setup (stored securely in your login Keychain, never in git):
  xcrun notarytool store-credentials "fannic-notary" \
    --apple-id "you@example.com" \
    --team-id "YOUR_TEAM_ID" \
    --password "app-specific-password"

Environment:
  FANLINE_NOTARY_PROFILE  Keychain profile name (default: fannic-notary)
HELP
    exit 0
fi

[[ -f "$DMG_PATH" ]] || { echo "notarize_dmg: DMG not found: $DMG_PATH" >&2; exit 1; }
command -v xcrun >/dev/null 2>&1 || { echo "notarize_dmg: xcrun not found (install Xcode)" >&2; exit 1; }

echo "Verifying DMG signature before submission..."
codesign --verify --verbose=2 "$DMG_PATH"

echo "Submitting $DMG_PATH for notarization using profile '$NOTARY_PROFILE'..."
xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait

echo "Stapling notarization ticket..."
xcrun stapler staple "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"

echo "Checking Gatekeeper assessment..."
spctl -a -t open --context context:primary-signature -v "$DMG_PATH"
echo "Notarized and verified: $DMG_PATH"
