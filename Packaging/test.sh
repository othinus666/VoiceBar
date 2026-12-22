#!/bin/bash
set -eu
api="$(xcode-select -p)/usr/lib/swift/pm/ManifestAPI/PackageDescription.swiftmodule/arm64-apple-macos"
if [[ -f "$api.private.swiftinterface" ]] && grep -q 'enum SwiftVersion' "$api.private.swiftinterface" && grep -q 'enum SwiftLanguageMode' "$api.swiftinterface"; then
  mkdir -p .build
  echo "{ \"version\":0, \"roots\":[{\"type\":\"file\", \"name\":\"$api.private.swiftinterface\", \"external-contents\":\"$api.swiftinterface\"}]}" > .build/manifest-overlay.json
  swift test -Xbuild-tools-swiftc -module-cache-path -Xbuild-tools-swiftc "$PWD/.build/manifestcache" -Xbuild-tools-swiftc -vfsoverlay -Xbuild-tools-swiftc "$PWD/.build/manifest-overlay.json"
else
  swift test
fi
