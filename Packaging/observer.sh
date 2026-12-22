#!/bin/bash
set -eu
service="$1/Contents/XPCServices/Observer.xpc"
mkdir -p "$service/Contents/MacOS"
cp Observer/Info.plist "$service/Contents/"
if [[ "${2:-}" == INTEGRATION ]]; then
  plutil -replace CFBundleIdentifier -string local.voicebar.VoiceBar.Integration.Observer "$service/Contents/Info.plist"
fi
swiftc -D "${2:-RELEASE}" -swift-version 6 -target arm64-apple-macos14 -O -whole-module-optimization -module-cache-path .build/cache Sources/VoiceBar/Bridge.swift Observer/*.swift -o "$service/Contents/MacOS/Observer"
codesign --force --sign - --options runtime "$service"
