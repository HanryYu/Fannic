#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/Fanline.app"
BUILD_CONFIGURATION="${FANLINE_CONFIGURATION:-release}"
SIGN_IDENTITY="${FANLINE_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk -F '\"' '/Apple Development:|Developer ID Application:/ { print $2; exit }')"
    if [[ -z "$SIGN_IDENTITY" ]]; then
        echo 'No developer signing identity found. Set FANLINE_SIGN_IDENTITY, or use FANLINE_SIGN_IDENTITY=- for read-only development.' >&2
        exit 1
    fi
fi

case "$MODE" in run|--verify|--build|--logs|--telemetry|--debug|--preview) ;; *) echo "Usage: $0 [--build|--verify|--logs|--telemetry|--debug|--preview]" >&2; exit 2 ;; esac
cd "$ROOT_DIR"
export CLANG_MODULE_CACHE_PATH="$ROOT_DIR/.build/ModuleCache"

# A helper lease survives neither disconnection nor its short heartbeat timeout.
# Do not kill the independently managed service when relaunching the UI.
if [[ "$MODE" != "--build" ]]; then
    pkill -TERM -x Fanline >/dev/null 2>&1 || true
fi
if [[ "$MODE" == "--preview" ]]; then
    APP_BUNDLE="$ROOT_DIR/work/preview/Fanline.app"
    BUILD_CONFIGURATION=debug
    swift build --disable-sandbox --cache-path "$ROOT_DIR/.build/cache" --configuration "$BUILD_CONFIGURATION" --product Fanline
else
    swift build --disable-sandbox --cache-path "$ROOT_DIR/.build/cache" --configuration "$BUILD_CONFIGURATION"
fi
BIN_DIR="$(swift build --disable-sandbox --cache-path "$ROOT_DIR/.build/cache" --configuration "$BUILD_CONFIGURATION" --show-bin-path)"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" \
    "$APP_BUNDLE/Contents/Library/HelperTools" "$APP_BUNDLE/Contents/Library/LaunchDaemons"
cp "$BIN_DIR/Fanline" "$APP_BUNDLE/Contents/MacOS/Fanline"
cp Resources/Info.plist "$APP_BUNDLE/Contents/Info.plist"
if [[ "$MODE" != "--preview" ]]; then
    cp "$BIN_DIR/FanlineHelper" "$APP_BUNDLE/Contents/Library/HelperTools/FanlineHelper"
    cp Resources/io.fanline.helper.plist "$APP_BUNDLE/Contents/Library/LaunchDaemons/"
    codesign --force --options runtime --sign "$SIGN_IDENTITY" --identifier io.fanline.helper "$APP_BUNDLE/Contents/Library/HelperTools/FanlineHelper"
fi

cp Resources/PreviewBackdrop.png "$APP_BUNDLE/Contents/Resources/"
if [[ -f Resources/AppIcon.icns ]]; then cp Resources/AppIcon.icns "$APP_BUNDLE/Contents/Resources/"; fi
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    echo "Ad-hoc signing: read-only UI works; the privileged service requires a real signing team."
fi
codesign --force --options runtime --sign "$SIGN_IDENTITY" --identifier io.fanline.app "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

case "$MODE" in
    --build) echo "Built: $APP_BUNDLE" ;;
    --debug) lldb -- "$APP_BUNDLE/Contents/MacOS/Fanline" ;;
    --logs|--telemetry)
        open -n "$APP_BUNDLE"
        /usr/bin/log stream --info --style compact --predicate 'process == "Fanline" OR process == "FanlineHelper"'
        ;;
    --verify)
        open -n "$APP_BUNDLE"
        sleep 2
        pgrep -x Fanline >/dev/null
        echo "Launched: $APP_BUNDLE"
        ;;
    *) open -n "$APP_BUNDLE" ;;
esac
