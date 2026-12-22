#!/bin/bash
set -eu
app=/Applications/VoiceBar.app
codesign --verify --deep --strict --verbose=2 "$app"
spctl --assess --type execute --verbose=4 "$app" || echo "未通过分发评估，未更改安全设置"
open "$app"
sleep 3
open "$app"
sleep 1
pid="$(pgrep -x VoiceBar)"
test "$(ps -p "$pid" -o comm=)" = "$app/Contents/MacOS/VoiceBar"
ps -o pid,etime,%cpu,rss,command -p "$pid"
