#!/usr/bin/env bash
# Exercise subscription billing models, legacy "ai" migration, editor, and visual bill rendering in an isolated synthetic app.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$PWD/.build/SubscriptionBillingTests"
mkdir -p "$work"
stage="$(mktemp -d "$work/source.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
cp -R Underpleat Underpleat.xcodeproj Underpleat.xcconfig "$stage/"
cp script/subscription-tests/SubscriptionBillingChecks.swift "$stage/Underpleat/App/UnderpleatApp.swift"
xcodebuild -quiet -project "$stage/Underpleat.xcodeproj" -scheme Underpleat \
    -configuration Debug -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$work/DerivedData" CONFIGURATION_BUILD_DIR="$work/products" \
    PRODUCT_BUNDLE_IDENTIFIER=local.underpleat.subscription-tests CODE_SIGNING_ALLOWED=NO \
    CODE_SIGN_ENTITLEMENTS= ENABLE_APP_SANDBOX=NO build
app="$work/products/Underpleat.app"
codesign --force --deep --sign - "$app"
"$app/Contents/MacOS/Underpleat"
