#!/bin/bash
# Stop only the exact process observed in the current acceptance run.
set -eu
pid="$1"
path="$2/Contents/MacOS/VoiceBar"
test "$(ps -p "$pid" -o comm=)" = "$path"
kill -TERM "$pid"
for n in {1..30}; do
  if ! kill -0 "$pid" 2>/dev/null; then exit 0; fi
  sleep .1
done
exit 1
