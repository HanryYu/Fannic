#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/Fannic.app"
BUILD_CONFIGURATION="${FANLINE_CONFIGURATION:-release}"
SIGN_IDENTITY="${FANLINE_SIGN_IDENTITY:-}"

# Newer SDKs declare @State as a macro whose compiler plugin ships with Xcode
# only. Without the plugin, use the newest installed SDK that still builds.
sdk_needs_swiftui_macros() {
    grep -qs 'StateMacro' "$1"/System/Library/Frameworks/SwiftUICore.framework/Modules/SwiftUICore.swiftmodule/*-macos.swiftinterface
}
if [[ -z "${FANLINE_SDK:-}" ]]; then
    DEVELOPER_PATH="$(xcode-select -p 2>/dev/null || true)"
    DEFAULT_SDK="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
    if [[ "$DEVELOPER_PATH" == *CommandLineTools* ]] && [[ -n "$DEFAULT_SDK" ]] && sdk_needs_swiftui_macros "$DEFAULT_SDK" \
        && ! ls "$DEVELOPER_PATH"/usr/lib/swift/host/plugins/libSwiftUIMacros* \
                "$DEVELOPER_PATH"/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/libSwiftUIMacros* >/dev/null 2>&1; then
        while IFS= read -r candidate; do
            if [[ ! -L "$candidate" ]] && ! sdk_needs_swiftui_macros "$candidate"; then
                FANLINE_SDK="$candidate"
                break
            fi
        done < <(ls -d "$DEVELOPER_PATH"/SDKs/MacOSX[0-9]*.sdk 2>/dev/null | sort -Vr)
        if [[ -z "${FANLINE_SDK:-}" ]]; then
            echo "The selected developer tools cannot build SwiftUI against $DEFAULT_SDK. Install Xcode, or set FANLINE_SDK to an older macOS SDK." >&2
            exit 1
        fi
        echo "SwiftUI macro plugin not found; building against $FANLINE_SDK" >&2
    fi
fi
SWIFT_SDK_ARGS=()
if [[ -n "${FANLINE_SDK:-}" ]]; then SWIFT_SDK_ARGS=(--sdk "$FANLINE_SDK"); fi
if [[ -z "$SIGN_IDENTITY" ]]; then
    if [[ "${FANLINE_RELEASE_SIGN:-0}" == "1" ]]; then
        SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk -F '"' '/Developer ID Application:/ { print $2; exit }')"
    fi
    if [[ -z "$SIGN_IDENTITY" ]]; then
        SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk -F '"' '/Apple Development:|Developer ID Application:/ { print $2; exit }')"
    fi
    if [[ -z "$SIGN_IDENTITY" ]]; then
        echo 'No developer signing identity found. Set FANLINE_SIGN_IDENTITY, or use FANLINE_SIGN_IDENTITY=- for read-only development.' >&2
        exit 1
    fi
fi

CODESIGN_EXTRA_ARGS=()
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    CODESIGN_EXTRA_ARGS=(--timestamp)
fi

case "$MODE" in run|--verify|--build|--install|--logs|--telemetry|--debug|--preview) ;; *) echo "Usage: $0 [--build|--install|--verify|--logs|--telemetry|--debug|--preview]" >&2; exit 2 ;; esac
cd "$ROOT_DIR"
export CLANG_MODULE_CACHE_PATH="$ROOT_DIR/.build/ModuleCache"

# A helper lease survives neither disconnection nor its short heartbeat timeout.
# Do not kill the independently managed service when relaunching the UI.
if [[ "$MODE" != "--build" ]]; then
    pkill -TERM -x Fanline >/dev/null 2>&1 || true
fi
if [[ "$MODE" == "--preview" ]]; then
    APP_BUNDLE="$ROOT_DIR/work/preview/Fannic.app"
    BUILD_CONFIGURATION=debug
    swift build ${SWIFT_SDK_ARGS[@]+"${SWIFT_SDK_ARGS[@]}"} --disable-sandbox --cache-path "$ROOT_DIR/.build/cache" --configuration "$BUILD_CONFIGURATION" --product Fanline
else
    swift build ${SWIFT_SDK_ARGS[@]+"${SWIFT_SDK_ARGS[@]}"} --disable-sandbox --cache-path "$ROOT_DIR/.build/cache" --configuration "$BUILD_CONFIGURATION"
fi
BIN_DIR="$(swift build ${SWIFT_SDK_ARGS[@]+"${SWIFT_SDK_ARGS[@]}"} --disable-sandbox --cache-path "$ROOT_DIR/.build/cache" --configuration "$BUILD_CONFIGURATION" --show-bin-path)"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" \
    "$APP_BUNDLE/Contents/Library/HelperTools" "$APP_BUNDLE/Contents/Library/LaunchDaemons"
cp "$BIN_DIR/Fanline" "$APP_BUNDLE/Contents/MacOS/Fanline"
cp Resources/Info.plist "$APP_BUNDLE/Contents/Info.plist"
if [[ "$MODE" != "--preview" ]]; then
    cp "$BIN_DIR/FanlineHelper" "$APP_BUNDLE/Contents/Library/HelperTools/FanlineHelper"
    cp Resources/io.fanline.helper.plist "$APP_BUNDLE/Contents/Library/LaunchDaemons/"
    codesign --force --options runtime ${CODESIGN_EXTRA_ARGS[@]+"${CODESIGN_EXTRA_ARGS[@]}"} \
        --sign "$SIGN_IDENTITY" --identifier io.fanline.helper \
        "$APP_BUNDLE/Contents/Library/HelperTools/FanlineHelper"
fi

# SwiftPM resource bundles must travel with the app (never rely on .build at runtime).
RESOURCE_BUNDLE="$BIN_DIR/Fanline_FanlineCore.bundle"
rm -rf "$APP_BUNDLE/Contents/Resources/Fanline_FanlineCore.bundle"
cp -R "$RESOURCE_BUNDLE" "$APP_BUNDLE/Contents/Resources/"
cp Resources/PreviewBackdrop.png "$APP_BUNDLE/Contents/Resources/"
rm -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp Resources/Branding/MenuBar/Fannic-MenuBarIcon-18px.png "$APP_BUNDLE/Contents/Resources/FannicMenuBarTemplate.png"
cp Resources/Branding/MenuBar/Fannic-MenuBarIcon-36px.png "$APP_BUNDLE/Contents/Resources/FannicMenuBarTemplate@2x.png"
"$ROOT_DIR/script/compile_icon.sh" "$APP_BUNDLE/Contents/Resources" --optional
if [[ ! -s "$APP_BUNDLE/Contents/Resources/Assets.car" ]]; then
    /usr/libexec/PlistBuddy -c 'Delete :CFBundleIconName' "$APP_BUNDLE/Contents/Info.plist" >/dev/null 2>&1 || true
fi
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    echo "Ad-hoc signing: read-only UI works; the privileged service requires a real signing team."
fi
codesign --force --options runtime ${CODESIGN_EXTRA_ARGS[@]+"${CODESIGN_EXTRA_ARGS[@]}"} \
    --sign "$SIGN_IDENTITY" --identifier io.fanline.app "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

case "$MODE" in
    --build) echo "Built: $APP_BUNDLE" ;;
    --install)
        INSTALLED_APP="/Applications/Fannic.app"
        if [[ -d "$INSTALLED_APP" ]]; then
            BACKUP_DIR="$(mktemp -d "$ROOT_DIR/work/install-backup.XXXXXX")"
            mv "$INSTALLED_APP" "$BACKUP_DIR/Fannic.app"
            echo "Previous installation backed up: $BACKUP_DIR/Fannic.app"
        fi
        ditto "$APP_BUNDLE" "$INSTALLED_APP"
        codesign --verify --deep --strict "$INSTALLED_APP"
        LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        if [[ -d /Applications/Fanline.app ]]; then
            "$LSREGISTER" -u /Applications/Fanline.app
        fi
        "$LSREGISTER" -f "$INSTALLED_APP"
        touch "$INSTALLED_APP"
        open -n "$INSTALLED_APP"
        echo "Installed and launched: $INSTALLED_APP"
        ;;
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
