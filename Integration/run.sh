#!/bin/bash
set -eu
app=build/Integration.app
log="$(mktemp "$PWD/build/integration.XXXXXX")"
echo "$log"
"$app/Contents/MacOS/Integration" >"$log" &
runner=$!
for test in A B off meeting presentation; do
  for i in {1..240}; do
    if grep -q "READY $test " "$log"; then break; fi
    sleep .1
  done
  grep -q "READY $test " "$log" || { cat "$log"; exit 1; }
  open -g -W "$app/Contents/Helpers/Fixture.app"
done
wait "$runner"
cat "$log"
for test in A B; do
  grep -q "EVENT $test app.launch .*playing=true .* $test" "$log"
  grep -q "RESULT $test launches=1 quits=1" "$log"
done
for test in off meeting presentation; do grep -q "RESULT $test launches=0 quits=0" "$log"; done
grep -q "MEETING stopped=true" "$log"
grep -q 'CLEAR roles=0 policy=false' "$log"
