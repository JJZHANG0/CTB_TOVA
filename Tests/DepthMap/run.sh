#!/bin/sh
set -eu
device=${1:?Pass a booted iPhone Simulator device ID}
cd "$(dirname "$0")/../.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/tova-depth-test.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -target "$(uname -m)-apple-ios17.0-simulator" -sdk "$sdk" \
    Sources/CameraPreview.swift Sources/DepthEstimate.swift Sources/CenterDepth.swift Sources/DepthMap.swift \
    Tests/DepthMap/Checks.swift -o "$scratch/DepthChecks"
xcrun simctl spawn "$device" "$scratch/DepthChecks"
