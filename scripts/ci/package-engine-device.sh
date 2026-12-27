#!/bin/bash
# OrcaEngine.xcframework for iPhones alone. scripts/package-engine.sh also builds the
# simulator's, which doubles the time and which an IPA does not need.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
"$repo/scripts/engine.sh" --stage engine --platform device --target OrcaEngine
framework="$repo/engine/build/engine-ios-device/OrcaEngine.framework"
output="$repo/slicing/Frameworks/OrcaEngine.xcframework"
rm -rf "$output"
mkdir -p "$(dirname "$output")"
xcodebuild -create-xcframework -framework "$framework" -output "$output"
