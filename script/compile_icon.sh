#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ICON_SOURCE="$ROOT_DIR/Resources/AppIcon.icon"
LEGACY_ICON="$ROOT_DIR/Resources/AppIcon.icns"
APP_ICON_NAME="AppIcon"
OUTPUT_DIR="$ROOT_DIR/dist/Fannic.app/Contents/Resources"
ALLOW_MISSING_ACTOOL=0

if [[ $# -gt 0 && "$1" != --* ]]; then
    OUTPUT_DIR="$1"
    shift
fi

while [[ $# -gt 0 ]]; do
    case "$1" in
        --optional)
            ALLOW_MISSING_ACTOOL=1
            ;;
        --help|-h)
            cat <<'USAGE'
Usage: script/compile_icon.sh [output-resources-directory] [--optional]

Compile Resources/AppIcon.icon with Apple's actool into Assets.car and retain
an AppIcon.icns fallback for macOS releases that predate Icon Composer icons.
--optional keeps a legacy-only bundle buildable when Xcode's actool is absent.
USAGE
            exit 0
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 2
            ;;
    esac
    shift
done

if [[ ! -d "$ICON_SOURCE" || ! -s "$ICON_SOURCE/icon.json" ]]; then
    echo "Icon Composer package is missing or incomplete: $ICON_SOURCE" >&2
    exit 1
fi

if [[ ! -s "$ICON_SOURCE/Assets/Fannic-Rotor-Layer.svg" ]]; then
    echo "Icon Composer artwork is missing: $ICON_SOURCE/Assets/Fannic-Rotor-Layer.svg" >&2
    exit 1
fi

mkdir -p "$OUTPUT_DIR"
rm -f "$OUTPUT_DIR/Assets.car"
if [[ -s "$LEGACY_ICON" ]]; then
    cp -f "$LEGACY_ICON" "$OUTPUT_DIR/FannicAppIcon.icns"
fi

if [[ -f "$ICON_SOURCE/DRAFT-NOT-FOR-BUILD" ]]; then
    echo "Icon Composer source is an archived visual draft; packaging the selected FannicAppIcon.icns artwork." >&2
    if [[ "$ALLOW_MISSING_ACTOOL" -eq 1 && -s "$LEGACY_ICON" ]]; then
        exit 0
    fi
    echo "Update and validate the layered source before removing DRAFT-NOT-FOR-BUILD." >&2
    exit 2
fi

ACTOOL_BIN="${FANLINE_ACTOOL:-}"
if [[ -z "$ACTOOL_BIN" ]]; then
    if command -v xcrun >/dev/null 2>&1; then
        ACTOOL_BIN="$(xcrun --find actool 2>/dev/null || true)"
    fi
fi

if [[ -z "$ACTOOL_BIN" || ! -x "$ACTOOL_BIN" ]]; then
    echo "Apple actool is unavailable through the selected developer directory; keeping the legacy FannicAppIcon.icns fallback." >&2
    if [[ "$ALLOW_MISSING_ACTOOL" -eq 1 ]]; then
        exit 0
    fi
    echo "Install/select full Xcode or set FANLINE_ACTOOL to an executable actool path to compile Assets.car." >&2
    exit 2
fi

BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/fanline-icon.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT

MINIMUM_SYSTEM_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$ROOT_DIR/Resources/Info.plist")"
"$ACTOOL_BIN" "$ICON_SOURCE" \
    --compile "$BUILD_DIR" \
    --app-icon "$APP_ICON_NAME" \
    --enable-on-demand-resources NO \
    --development-region en \
    --target-device mac \
    --platform macosx \
    --minimum-deployment-target "$MINIMUM_SYSTEM_VERSION" \
    --output-partial-info-plist "$BUILD_DIR/PartialInfo.plist"

if [[ ! -s "$BUILD_DIR/Assets.car" ]]; then
    echo "actool completed without producing Assets.car; refusing to report a successful modern icon compile." >&2
    exit 1
fi

cp -f "$BUILD_DIR/Assets.car" "$OUTPUT_DIR/Assets.car"
if [[ -s "$BUILD_DIR/AppIcon.icns" ]]; then
    cp -f "$BUILD_DIR/AppIcon.icns" "$OUTPUT_DIR/FannicAppIcon.icns"
fi

echo "Compiled $ICON_SOURCE to $OUTPUT_DIR/Assets.car"
