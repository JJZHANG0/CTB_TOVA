#!/bin/sh
set -eu
device=${1:?Pass a booted iPhone Simulator device ID}
cd "$(dirname "$0")/../.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/tova-attention-test.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
app="$scratch/AttentionChecks.app"
mkdir "$app"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.tova.attention-regression</string>
<key>CFBundleExecutable</key><string>AttentionChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
arch=$(uname -m)
xcrun --sdk iphonesimulator swiftc -target "$arch-apple-ios17.0-simulator" -sdk "$sdk" \
    Sources/AttentionDetector.swift Tests/AttentionDetector/Checks.swift -o "$app/AttentionChecks"
shift
if [ "$#" -eq 0 ]; then
    cp -R Tests/AttentionDetector/Fixtures "$scratch/Fixtures"
    set -- "$scratch/Fixtures"
fi
xcrun simctl spawn "$device" "$app/AttentionChecks" "$@"
