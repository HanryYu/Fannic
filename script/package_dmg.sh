#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/Fannic.app"
APP_INFO="$APP_BUNDLE/Contents/Info.plist"
BACKGROUND_TIFF="$ROOT_DIR/Resources/DMG/background.tiff"
LAYOUT_HELPER="$ROOT_DIR/script/configure_dmg_layout.py"
WORK_DIR="$ROOT_DIR/work/dmg"
VOLUME_NAME="Fannic"
SIGN_IDENTITY="${FANLINE_SIGN_IDENTITY:-}"
LAYOUT_ONLY=0

case "${1:-}" in
    "") ;;
    --layout-only) LAYOUT_ONLY=1 ;;
    -h|--help)
        cat <<'HELP'
Usage: script/package_dmg.sh [--layout-only]

  --layout-only  Create a temporary writable image, write/read back its
                 Finder layout, run hdiutil verify, then remove the image.

Environment:
  FANLINE_SIGN_IDENTITY  Optional code-signing identity used to sign the final DMG.
  DMG_PYTHON             Optional Python 3 interpreter with ds_store and mac_alias.
HELP
        exit 0
        ;;
    *)
        echo "Usage: script/package_dmg.sh [--layout-only]" >&2
        exit 2
        ;;
esac

die() {
    echo "package_dmg: $*" >&2
    exit 1
}

for tool in ditto hdiutil chflags lipo; do
    command -v "$tool" >/dev/null 2>&1 || die "required macOS tool not found: $tool"
done

[[ "$(uname -s)" == "Darwin" ]] || die "this script must run on macOS"
[[ -d "$APP_BUNDLE" ]] || die "built app bundle not found: $APP_BUNDLE"
[[ -f "$APP_INFO" ]] || die "app Info.plist not found: $APP_INFO"
[[ -f "$BACKGROUND_TIFF" ]] || die "Finder background not found: $BACKGROUND_TIFF"
[[ -f "$LAYOUT_HELPER" ]] || die "DS_Store layout helper not found: $LAYOUT_HELPER"

if [[ -z "${DMG_PYTHON:-}" ]]; then
    if [[ -x "$ROOT_DIR/work/dmg-inspection-env/bin/python3" ]]; then
        DMG_PYTHON="$ROOT_DIR/work/dmg-inspection-env/bin/python3"
    else
        DMG_PYTHON="$(command -v python3 || true)"
    fi
fi
[[ -n "$DMG_PYTHON" ]] || die "Python 3 not found"
"$DMG_PYTHON" -c 'import ds_store, mac_alias' >/dev/null 2>&1 \
    || die "install DS_Store dependencies with: uv venv work/dmg-inspection-env && uv pip install --python work/dmg-inspection-env/bin/python3 -r script/requirements-dmg.txt"

APP_EXECUTABLE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP_INFO")" \
    || die "could not read CFBundleExecutable from $APP_INFO"
APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_INFO")" \
    || die "could not read CFBundleShortVersionString from $APP_INFO"
[[ "$APP_EXECUTABLE" == "Fanline" ]] || die "expected app executable Fanline, found $APP_EXECUTABLE"
[[ -n "$APP_VERSION" ]] || die "CFBundleShortVersionString is empty"
[[ -x "$APP_BUNDLE/Contents/MacOS/$APP_EXECUTABLE" ]] \
    || die "app executable is missing or not executable: $APP_BUNDLE/Contents/MacOS/$APP_EXECUTABLE"

ARCHS="$(lipo -archs "$APP_BUNDLE/Contents/MacOS/$APP_EXECUTABLE")" \
    || die "could not inspect app executable architectures"
[[ " $ARCHS " == *" arm64 "* ]] || die "arm64 executable required; found: $ARCHS"

OUTPUT_DMG="$ROOT_DIR/dist/Fannic-${APP_VERSION}-arm64.dmg"

mkdir -p "$WORK_DIR" "$ROOT_DIR/dist"
STAGING_DIR="$(mktemp -d "$WORK_DIR/staging.XXXXXX")"
MOUNT_POINT="$(mktemp -d "$WORK_DIR/mount.XXXXXX")"
READ_WRITE_DMG="$WORK_DIR/Fannic-${APP_VERSION}-arm64-$$-rw.dmg"
TEMP_DMG="$WORK_DIR/Fannic-${APP_VERSION}-arm64-$$.dmg"
MOUNT_ATTEMPTED=0

cleanup() {
    local exit_status=$?
    trap - EXIT INT TERM
    if [[ "$MOUNT_ATTEMPTED" == "1" ]]; then
        hdiutil detach "$MOUNT_POINT" -quiet >/dev/null 2>&1 || true
    fi
    rm -rf -- "$STAGING_DIR"
    rmdir "$MOUNT_POINT" >/dev/null 2>&1 || true
    rm -f -- "$READ_WRITE_DMG" "$TEMP_DMG"
    exit "$exit_status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

ditto --rsrc --extattr --acl "$APP_BUNDLE" "$STAGING_DIR/Fannic.app"
mkdir -p "$STAGING_DIR/.background"
ditto --rsrc --extattr --acl "$BACKGROUND_TIFF" "$STAGING_DIR/.background/background.tiff"
ln -s /Applications "$STAGING_DIR/Applications"

hdiutil create \
    -srcfolder "$STAGING_DIR" \
    -volname "$VOLUME_NAME" \
    -fs HFS+ \
    -format UDRW \
    "$READ_WRITE_DMG"

MOUNT_ATTEMPTED=1
hdiutil attach \
    -quiet \
    -readwrite \
    -noverify \
    -nobrowse \
    -mountpoint "$MOUNT_POINT" \
    "$READ_WRITE_DMG"

chflags hidden "$MOUNT_POINT/.background"
"$DMG_PYTHON" "$LAYOUT_HELPER" "$MOUNT_POINT"
cp "$MOUNT_POINT/.DS_Store" "$WORK_DIR/last-layout.DS_Store"

sync
DETACHED=0
for attempt in 1 2 3 4 5; do
    if hdiutil detach "$MOUNT_POINT" -quiet; then
        DETACHED=1
        break
    fi
    sleep 1
done
if [[ "$DETACHED" != "1" ]]; then
    hdiutil detach "$MOUNT_POINT" -force -quiet
fi
MOUNT_ATTEMPTED=0

if [[ "$LAYOUT_ONLY" == "1" ]]; then
    hdiutil convert "$READ_WRITE_DMG" -format UDZO -o "$TEMP_DMG"
    hdiutil verify "$TEMP_DMG"
    echo "Layout verified; temporary DMG will be removed."
    exit 0
fi

hdiutil convert "$READ_WRITE_DMG" -format UDZO -o "$TEMP_DMG"
hdiutil verify "$TEMP_DMG"
mv -f -- "$TEMP_DMG" "$OUTPUT_DMG"

if [[ -n "$SIGN_IDENTITY" && "$SIGN_IDENTITY" != "-" ]]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$OUTPUT_DMG"
    codesign --verify --verbose=2 "$OUTPUT_DMG"
fi

echo "Created: $OUTPUT_DMG"
