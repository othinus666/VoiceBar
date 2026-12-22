#!/bin/bash
set -eu
python3 Packaging/tones.py
app=build/Integration.app
fixture="$app/Contents/Helpers/Fixture.app"
for target in "$app" "$fixture"; do
  name="$(basename "$target" .app)"
  mkdir -p "$target/Contents/MacOS"
  plist="$target/Contents/Info.plist"
  cp Packaging/Info.plist "$plist"
  plutil -replace CFBundleExecutable -string "$name" "$plist"
  plutil -replace CFBundleName -string "$name" "$plist"
  plutil -replace CFBundleIdentifier -string "local.voicebar.VoiceBar.$name" "$plist"
done
plutil -replace LSUIElement -bool false "$fixture/Contents/Info.plist"
mkdir -p "$app/Contents/Resources"
cp -R build/A build/B "$app/Contents/Resources/"
swiftc -O -module-cache-path .build/cache Integration/Fixture.swift -o "$fixture/Contents/MacOS/Fixture"
swiftc -D INTEGRATION -swift-version 6 -O -whole-module-optimization -module-cache-path .build/cache Sources/VoiceBar/{Library,Model,Watch,Output,Controller,Panel,Bridge,Banners,Subscriptions}.swift Integration/Run.swift -o "$app/Contents/MacOS/Integration"
bash Packaging/observer.sh "$app" INTEGRATION
for target in "$fixture" "$app"; do
  codesign --force --options runtime --sign - --entitlements Packaging/Release.entitlements "$target"
done
codesign --verify --deep --strict "$app"
