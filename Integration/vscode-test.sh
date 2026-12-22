#!/bin/bash
set -eu
profile="$(mktemp -d "$PWD/build/vstest.XXXXXX")"
: > build/vscode-smoke.txt
build/Integration.app/Contents/MacOS/Integration --sources --long > build/vb-sources.txt &
client=$!
sleep 2
cat build/vb-sources.txt
mkdir -p "$profile/project" "$profile/user/User"
echo '{"workbench.startupEditor":"none","terminal.integrated.enablePersistentSessions":false}' > "$profile/user/User/settings.json"
code --new-window --disable-workspace-trust "$profile/project" --user-data-dir "$profile/user" --extensions-dir "$profile/extensions" --skip-welcome --skip-release-notes --disable-updates --disable-telemetry --extensionDevelopmentPath="$PWD/VSCode" --extensionTestsPath="$PWD/Integration/vscode-test.js" > "$profile/output.log" 2>&1
cat build/vscode-smoke.txt
cat build/vb-sources.txt
wait "$client"
grep -qx 'true exit=0' build/vscode-smoke.txt
grep -qx 'false exit=1' build/vscode-smoke.txt
test "$(grep -c '^EVENT task.failure$' build/vb-sources.txt)" = 1
