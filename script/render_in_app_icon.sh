#!/usr/bin/env bash
# Run after editing AppIcon.icon. Use full-bleed artwork so the existing
# lock and settings layouts keep their size and follow the app appearance.
set -euo pipefail

cd "$(dirname "$0")/.."
ictool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
output=Underpleat/Assets.xcassets/UnderpleatAppIcon.imageset

for appearance in Default Dark; do
    "$ictool" Underpleat/AppIcon.icon --export-image --platform macOS \
        --design-generation 27 --rendition "$appearance" --width 256 --height 256 --scale 1 \
        --output-file "$output/$appearance.png"
done
