#!/bin/bash
set -eu
app=build/VoiceBar.app
dmg=dist/VoiceBar-local-arm64.dmg
test ! -e "$dmg"
codesign --verify --strict --deep --verbose=2 "$app"
mkdir -p dist
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
ditto "$app" "$stage/VoiceBar.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname VoiceBar -srcfolder "$stage" -format UDZO "$dmg"
codesign --sign - "$dmg"
codesign --verify "$dmg"
hdiutil verify "$dmg"
shasum -a 256 "$dmg" | tee "$dmg.sha256"
