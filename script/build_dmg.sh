#!/usr/bin/env bash
set -euo pipefail

skip_build=0
output_dmg=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --skip-build)
            skip_build=1
            shift
            ;;
        --output)
            [[ $# -ge 2 ]] || { echo "Missing path after --output" >&2; exit 2; }
            output_dmg="$2"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 [--skip-build] [--output <path>]"
            exit 0
            ;;
        *)
            echo "Usage: $0 [--skip-build] [--output <path>]" >&2
            exit 2
            ;;
    esac
done

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

products="$root/dist"
mkdir -p "$products"
app="$products/Underpleat.app"
output_dmg="${output_dmg:-$products/Underpleat.dmg}"
vol_name="Underpleat"

signing_identity="${UNDERPLEAT_SIGN_IDENTITY:--}"

if [[ "$skip_build" -eq 0 ]]; then
    echo "Building Universal Release Underpleat.app..."
    xcodebuild -project Underpleat.xcodeproj -scheme Underpleat \
        -configuration Release -destination "generic/platform=macOS" \
        -derivedDataPath "$root/.build/Xcode" CONFIGURATION_BUILD_DIR="$products" \
        ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
        CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$signing_identity" DEVELOPMENT_TEAM= \
        CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO -quiet build
fi

if [[ ! -d "$app" ]]; then
    echo "Missing app bundle at $app" >&2
    exit 1
fi

codesign --verify --deep --strict "$app"

work_dir="$(mktemp -d "${TMPDIR:-/tmp}/underpleat-dmg.XXXXXX")"
mount_dev=""

cleanup() {
    if [[ -n "$mount_dev" ]]; then
        hdiutil detach "$mount_dev" -quiet >/dev/null 2>&1 || hdiutil detach "$mount_dev" -force -quiet >/dev/null 2>&1 || true
    fi
    rm -rf "$work_dir"
}
trap cleanup EXIT

# Detach any pre-existing Underpleat volume so Finder gets a unique disk name.
if [[ -d "/Volumes/$vol_name" ]]; then
    hdiutil detach "/Volumes/$vol_name" -quiet >/dev/null 2>&1 || hdiutil detach "/Volumes/$vol_name" -force -quiet >/dev/null 2>&1 || true
fi

bg_build_dir="$work_dir/bg"
mkdir -p "$bg_build_dir"

echo "Rendering Retina DMG background artwork (660x420 @1x / 1320x840 @2x)..."
swift "$root/script/dmg/render_dmg_background.swift" "$bg_build_dir"

volume_icns="$work_dir/VolumeIcon.icns"
iconset_src="$root/Underpleat/Assets.xcassets/AppIcon.appiconset"
if [[ -d "$iconset_src" ]] && command -v iconutil >/dev/null 2>&1; then
    mkdir -p "$work_dir/VolumeIcon.iconset"
    cp "$iconset_src"/icon_*.png "$work_dir/VolumeIcon.iconset/"
    iconutil -c icns "$work_dir/VolumeIcon.iconset" -o "$volume_icns"
elif [[ -f "$app/Contents/Resources/AppIcon.icns" ]]; then
    cp "$app/Contents/Resources/AppIcon.icns" "$volume_icns"
fi

app_kb="$(du -sk "$app" | awk '{print $1}')"
dmg_mb=$(( (app_kb / 1024) + 36 ))
rw_dmg="$work_dir/Underpleat-rw.dmg"

echo "Creating read-write HFS+ staging image..."
hdiutil create -volname "$vol_name" -fs "HFS+" -type UDIF -megabytes "$dmg_mb" -ov "$rw_dmg" >/dev/null

attach_out="$(hdiutil attach -readwrite -noverify -noautoopen "$rw_dmg")"
mount_dev="$(echo "$attach_out" | awk '/^\/dev\// { print $1; exit }')"
mount_dir="$(echo "$attach_out" | awk -F'\t' '/\/Volumes\// { print $NF; exit }')"

if [[ -z "$mount_dev" || -z "$mount_dir" || ! -d "$mount_dir" ]]; then
    echo "Failed to mount staging DMG." >&2
    exit 1
fi

mounted_vol_name="$(basename "$mount_dir")"

echo "Staging Underpleat.app, Applications alias, and volume icon..."
mkdir -p "$mount_dir/.background"
tiffutil -cathidpicheck "$bg_build_dir/background.png" "$bg_build_dir/background@2x.png" \
    -out "$mount_dir/.background/background.tiff" >/dev/null
ditto "$app" "$mount_dir/Underpleat.app"
ln -s /Applications "$mount_dir/Applications"
/usr/bin/SetFile -a V "$mount_dir/.background"

if [[ -f "$volume_icns" ]]; then
    swift - "$volume_icns" "$mount_dir" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
if let icon = NSImage(contentsOfFile: args[1]) {
    _ = NSWorkspace.shared.setIcon(icon, forFile: args[2], options: [])
}
SWIFT
    /usr/bin/SetFile -a C "$mount_dir"
fi

echo "Applying Finder window layout and icon coordinates..."
/usr/bin/osascript - "$mounted_vol_name" "$mount_dir/.background/background.tiff" <<'APPLESCRIPT'
on run argv
    set volName to item 1 of argv
    set bgPOSIX to item 2 of argv
    set bgFile to (POSIX file bgPOSIX) as alias

    tell application "Finder"
        tell disk volName
            open
            delay 0.6
            set current view of container window to icon view
            set toolbar visible of container window to false
            set statusbar visible of container window to false
            -- 660 x 420 pt content canvas + 32 pt macOS Finder titlebar = 660 x 452 window bounds
            set the bounds of container window to {180, 140, 840, 592}

            set opts to the icon view options of container window
            set arrangement of opts to not arranged
            set icon size of opts to 112
            set text size of opts to 13
            set label position of opts to bottom
            set shows item info of opts to false
            set shows icon preview of opts to true
            set background picture of opts to bgFile

            set position of item "Underpleat.app" of container window to {176, 162}
            set position of item "Applications" of container window to {484, 162}

            -- Park dotfiles off-canvas in case AppleShowAllFiles is active
            repeat with hiddenName in {".background", ".VolumeIcon.icns", ".fseventsd", ".Trashes"}
                try
                    set position of item (contents of hiddenName) of container window to {920, 420}
                end try
            end repeat

            close
            delay 0.4
            open
            update without registering applications
            delay 1.2
            close
        end tell
    end tell
end run
APPLESCRIPT

sync
for _ in 1 2 3 4 5; do
    [[ -s "$mount_dir/.DS_Store" ]] && break
    sleep 0.5
    sync
done

rm -rf "$mount_dir/.fseventsd" "$mount_dir/.Trashes" 2>/dev/null || true
if [[ -f "$volume_icns" ]]; then
    swift - "$volume_icns" "$mount_dir" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
if let icon = NSImage(contentsOfFile: args[1]) {
    _ = NSWorkspace.shared.setIcon(icon, forFile: args[2], options: [])
}
SWIFT
    /usr/bin/SetFile -a C "$mount_dir"
fi
sync

# Finder metadata on the signed app can invalidate strict signature verification.
codesign --verify --deep --strict "$mount_dir/Underpleat.app"

echo "Detaching staging volume and compressing UDZO DMG..."
for attempt in 1 2 3 4 5; do
    if hdiutil detach "$mount_dev" -quiet >/dev/null 2>&1; then
        mount_dev=""
        break
    fi
    sleep 1
done
if [[ -n "$mount_dev" ]]; then
    hdiutil detach "$mount_dev" -force -quiet
    mount_dev=""
fi

mkdir -p "$(dirname "$output_dmg")"
rm -f "$output_dmg" "$output_dmg.sha256"
hdiutil convert "$rw_dmg" -format UDZO -imagekey zlib-level=9 -o "$output_dmg" >/dev/null

hdiutil verify -quiet "$output_dmg"
(
    cd "$(dirname "$output_dmg")"
    shasum -a 256 "$(basename "$output_dmg")" > "$(basename "$output_dmg").sha256"
)

echo "Created $(cd "$(dirname "$output_dmg")" && pwd)/$(basename "$output_dmg")"
cat "$output_dmg.sha256"
