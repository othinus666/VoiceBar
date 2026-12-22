#!/bin/bash
set -eu
app="${BUILD_DIR:-build}/VoiceBar.app"
mkdir -p "$app/Contents/"{MacOS,Resources} .build
swiftc -swift-version 6 -O -whole-module-optimization -target arm64-apple-macos14 -module-cache-path .build/cache Sources/VoiceBar/*.swift -o "$app/Contents/MacOS/VoiceBar"
cp Packaging/Info.plist "$app/Contents/"
asset=Packaging/Assets.xcassets/VoiceBarTemplate.imageset/VoiceBarTemplate.svg
cp "$asset" "$app/Contents/Resources/"
mkdir -p build/VoiceBar.iconset
swiftc -module-cache-path .build/cache Packaging/Icon.swift -o build/Icon
build/Icon build/VoiceBar.iconset
iconutil --convert icns build/VoiceBar.iconset --output "$app/Contents/Resources/VoiceBar.icns"
bash Packaging/observer.sh "$app"
codesign --force --options runtime --sign - --entitlements Packaging/Release.entitlements "$app"
codesign --verify --strict --deep --verbose=2 "$app"
codesign -d --entitlements - "$app"
