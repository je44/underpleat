#!/usr/bin/env bash
set -euo pipefail

mode="${1:-run}"
case "$mode" in
    run|--verify|--debug|--logs|--telemetry|--build) ;;
    *) echo "Usage: $0 [--build|--verify|--debug|--logs|--telemetry]" >&2; exit 2 ;;
esac

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
configuration=Release
products="$root/dist"
inject_debug_entitlements=NO
if [[ "$mode" == --debug ]]; then
    configuration=Debug
    products="$root/.build/DebugLaunch"
    inject_debug_entitlements=YES
fi
app="$products/Underpleat.app"

if [[ "$mode" != --build ]] && pgrep -x Underpleat >/dev/null; then
    pkill -x Underpleat || true
    for attempt in 1 2 3 4 5; do
        if ! pgrep -x Underpleat >/dev/null; then break; fi
        sleep 1
    done
    if pgrep -x Underpleat >/dev/null; then
        echo "Quit Underpleat before relaunching." >&2
        exit 1
    fi
fi

xcodebuild -project Underpleat.xcodeproj -scheme Underpleat \
    -configuration "$configuration" -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$root/.build/Xcode" CONFIGURATION_BUILD_DIR="$products" \
    CODE_SIGN_STYLE=Manual 'CODE_SIGN_IDENTITY=-' DEVELOPMENT_TEAM= \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS="$inject_debug_entitlements" -quiet build

# Incremental builds can replace icons without updating the bundle timestamp
# that Finder uses to refresh its preview.
if [[ "$app/Contents/Resources/Assets.car" -nt "$app" || "$app/Contents/Resources/AppIcon.icns" -nt "$app" ]]; then
    touch -cm "$app"
fi

if [[ "$mode" == --build ]]; then exit 0; fi

/usr/bin/open -n "$app"
case "$mode" in
    --verify)
        for attempt in 1 2 3 4 5; do
            if pgrep -x Underpleat >/dev/null; then
                echo "Underpleat is running."
                exit 0
            fi
            sleep 1
        done
        echo "Underpleat exited before launch verification." >&2
        exit 1
        ;;
    --debug) exec lldb -n Underpleat ;;
    --logs) exec /usr/bin/log stream --info --style compact --predicate 'process == "Underpleat"' ;;
    --telemetry)
        bundle_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
        exec /usr/bin/log stream --info --style compact --predicate "subsystem == \"$bundle_id\"" ;;
esac
