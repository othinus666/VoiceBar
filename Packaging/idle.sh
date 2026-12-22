#!/bin/bash
set -eu
pid="$1"
echo "Preheat $(date) PID $pid"
sleep 60
for ((i=0;i<=120;i++)); do
  printf '%s ' "$(date +%s)"
  ps -p "$pid" -o %cpu=,rss=,time=
  if (( i<120 )); then sleep 5; fi
done
