#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
temp=$(mktemp -d /private/tmp/tova-english.XXXXXX)
trap 'rm -rf "$temp"' EXIT
for rate in 150 185; do
  index=0
  for word in 'Tova' 'Towa' 'Tava' 'Tuba' 'Nova' 'Tofu' 'Toba' 'Tova called' 'T. O. V. A.' 'Tora'; do
    say -v Samantha -r "$rate" -o "$temp/Samantha-$rate-$index.wav" --data-format=LEI16@16000 "$word"
    index=$((index+1))
  done
done
swiftc -O Sources/SpeechConditioner.swift Sources/EnglishWake.swift Tests/EnglishWake/main.swift -o "$temp/check"
"$temp/check" "$temp"
