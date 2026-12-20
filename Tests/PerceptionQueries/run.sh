#!/bin/sh
set -eu
device=${1:?Pass a booted iPhone Simulator device ID}
case ${2:-all} in
  all) orientations='landscape-right landscape-left portrait portrait-upside-down' ;;
  up) orientations=landscape-right ;;
  landscape-right|landscape-left|portrait|portrait-upside-down) orientations=$2 ;;
  *) echo 'Expected up, all or one interface orientation' >&2; exit 2 ;;
esac
root=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/tova-perception-query.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
app="$scratch/PerceptionChecks.app"
mkdir "$app"
cd "$root"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.tova.perception-regression</string>
<key>CFBundleExecutable</key><string>PerceptionChecks</string>
<key>CFBundleName</key><string>PerceptionChecks</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
for sign in red17 red14 green17 bus ticket; do
  cp "Tests/AttentionDetector/Fixtures/$sign.png" "$app/"
done
cp Sources/CloseWarning.wav "$app/"
xcrun coremlcompiler compile Sources/yolov8n.mlpackage "$app" --platform iOS --deployment-target 17.0
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -D DEBUG -target "$(uname -m)-apple-ios17.0-simulator" -sdk "$sdk" \
  -module-cache-path "$scratch/modules" \
  Sources/RearRanging.swift Sources/TrailSurvey.swift Sources/TrailMap.swift Sources/TOVA.swift Sources/Companion.swift Sources/SpatialBackend.swift Sources/FrameFingerprint.swift \
  Sources/DevelopmentPairing.swift Sources/ObjectDetector.swift Sources/AttentionDetector.swift Sources/CameraPreview.swift \
  Sources/CenterDepth.swift Sources/CloseObstacle.swift Sources/DepthMap.swift Sources/WalkingProfile.swift Sources/DoorDistance.swift Sources/DepthEstimate.swift Sources/SceneEvidence.swift Sources/Command.swift \
  Sources/SpeechOutput.swift Sources/GuideAudio.swift Sources/CloudVoice.swift Tests/PerceptionQueries/Checks.swift \
  Tests/PerceptionQueries/OrientationChecks.swift Tests/PerceptionQueries/AttentionChecks.swift \
  -o "$app/PerceptionChecks"
xcrun simctl install "$device" "$app"
for orientation in $orientations; do
  set -- --check-command-clip --check-scene-fixture "--fixture-$orientation"
  if [ "$orientation" = landscape-right ]; then set -- "$@" --check-changing-signal; fi
  if ! xcrun simctl launch --console --terminate-running-process "$device" com.tova.perception-regression \
    "$@" > "$scratch/result.log" 2>&1; then
    cat "$scratch/result.log"
    exit 1
  fi
  echo "$orientation"
  cat "$scratch/result.log"
  grep -q '^Perception query checks passed:' "$scratch/result.log"
  if [ "$orientation" = landscape-right ]; then
    grep -q '^Proactive attention checks passed:' "$scratch/result.log"
  fi
done
