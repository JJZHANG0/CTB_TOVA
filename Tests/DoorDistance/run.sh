#!/bin/sh
set -eu
device=${1:?Pass a booted iPhone Simulator device ID}
cd "$(dirname "$0")/../.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/tova-door-test.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
arch=$(uname -m)
xcrun --sdk iphonesimulator swiftc -target "$arch-apple-ios17.0-simulator" -sdk "$sdk" \
    Sources/DepthEstimate.swift Sources/CenterDepth.swift Sources/WalkingProfile.swift Sources/DoorDistance.swift \
    Tests/DoorDistance/Checks.swift -o "$scratch/DoorChecks"
xcrun simctl spawn "$device" "$scratch/DoorChecks"
