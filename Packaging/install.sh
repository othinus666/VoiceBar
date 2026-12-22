#!/bin/bash
set -eu
dmg=dist/VoiceBar-local-arm64.dmg
app=/Applications/VoiceBar.app
test ! -e "$app" && test ! -L "$app" || exit 1
if pgrep -x VoiceBar >/dev/null; then echo 'VoiceBar 正在运行'; exit 1; fi
shasum -a 256 -c "$dmg.sha256"
mount="$(mktemp -d)"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$dmg"
trap 'hdiutil detach "$mount"; rmdir "$mount" 2>/dev/null || true' EXIT
test "$(readlink "$mount/Applications")" = /Applications
codesign --verify --strict --deep --verbose=2 "$mount/VoiceBar.app"
diff -qr "$mount/VoiceBar.app" build/VoiceBar.app
mkdir "$app"
ditto "$mount/VoiceBar.app" "$app"
codesign --verify --strict --deep --verbose=2 "$app"
codesign -dv --verbose=3 "$app"
codesign -d --entitlements - "$app"
plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"
