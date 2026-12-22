#!/bin/sh
# Runs every test inside the BSD virtual machines, which have Ruby but not the
# gems of the Gemfile.

PATH="$PATH:/usr/local/bin:/usr/pkg/bin:/usr/X11R6/bin:/usr/X11R7/bin"
export PATH DISPLAY=:99

log=$(mktemp)
Xvfb "$DISPLAY" -screen 0 1280x800x24 +extension GLX -noreset >"$log" 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null; rm -f "$log"' EXIT

tries=0
until [ -S /tmp/.X11-unix/X99 ]; do
  tries=$((tries + 1))
  if [ "$tries" -gt 30 ]; then
    cat "$log"
    exit 1
  fi
  sleep 1
done

ruby -v
status=0
for file in $(find test -name "*_test.rb"); do
  echo "== $file"
  ruby -Itest "$file" || status=1
done
exit "$status"
