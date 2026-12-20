#!/bin/sh
set -eu

device=${1:?Pass a booted iPhone Simulator device ID}
project=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/tova-voice-test.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
app="$scratch/WakeTest.app"
mkdir "$app"
cd "$project"
cp Sources/EnglishWake.bin "$app/"
for word in Tova Towa; do
  say -v Samantha -r 185 -o "$app/$word.wav" --data-format=LEI16@16000 "$word"
done
cp -R Sources/Prompts "$app/Prompts"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.tova.voice-regression</string>
<key>CFBundleExecutable</key><string>WakeTest</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST

arch=$(uname -m)
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -D TOVA_VOICE_TEST \
  -target "$arch-apple-ios17.0-simulator" -sdk "$sdk" \
  Sources/Voice.swift Sources/EnglishWake.swift Sources/SpeechConditioner.swift Sources/WakeLanguageModel.swift Sources/Command.swift Sources/GuideAudio.swift \
  Sources/SpeechOutput.swift Sources/CloudVoice.swift Sources/CloudListening.swift \
  Sources/GuardHaptics.swift Sources/TouchGuard.swift Sources/VisualStyle.swift \
  Sources/SpatialBackend.swift Sources/FrameFingerprint.swift Tests/VoicePlayback/main.swift \
  -o "$app/WakeTest"
xcrun simctl spawn "$device" "$app/WakeTest"
