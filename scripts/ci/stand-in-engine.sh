#!/bin/bash
# An OrcaEngine.xcframework with the real headers and an empty library: enough to compile the
# app's Swift against, in minutes. The app does not link with it.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
fw="$work/OrcaEngine.framework"
mkdir -p "$fw/Headers" "$fw/Modules"
for header in $(sed -n 's/^ *header "\(.*\)"/\1/p' "$repo/engine/bridge/module.modulemap"); do
    source="$(find "$repo/engine" "$repo/upstream/android" "$repo/render" -name "$header" | head -1)"
    [ -n "$source" ] || { echo "No $header" >&2; exit 1; }
    cp "$source" "$fw/Headers/"
done
cp "$repo/engine/bridge/module.modulemap" "$fw/Modules/"
cat > "$fw/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>OrcaEngine</string><key>CFBundleIdentifier</key><string>app.orcinus.engine</string><key>CFBundlePackageType</key><string>FMWK</string><key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array><key>MinimumOSVersion</key><string>18.0</string><key>CFBundleShortVersionString</key><string>1.0</string><key>CFBundleVersion</key><string>1</string></dict></plist>
P
echo 'int orca_stand_in(void) { return 0; }' > "$work/empty.c"
xcrun --sdk iphoneos clang -target arm64-apple-ios18.0 -dynamiclib -install_name @rpath/OrcaEngine.framework/OrcaEngine "$work/empty.c" -o "$fw/OrcaEngine"
output="$repo/slicing/Frameworks/OrcaEngine.xcframework"
rm -rf "$output" && mkdir -p "$(dirname "$output")"
xcodebuild -create-xcframework -framework "$fw" -output "$output"
