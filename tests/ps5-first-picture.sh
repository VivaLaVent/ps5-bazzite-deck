#!/bin/bash
# first-picture on a virtual screen, with stand-ins for gamescope and Steam: what does the TV show, and when?
set -uo pipefail
command -v Xvfb >/dev/null || { echo "skip ps5-first-picture: no Xvfb here"; exit 0; }
cd "$(dirname "$0")" || exit 1
T=$(mktemp -d); trap 'kill "$X" 2>/dev/null; rm -rf "$T"' EXIT
Xvfb -noreset -displayfd 3 -screen 0 640x480x24 3> "$T/display" 2>/dev/null & X=$!
for _ in $(seq 100); do [ -s "$T/display" ] && break; sleep 0.1; done
DISPLAY=:$(cat "$T/display") python3 -B test-first-picture.py "$T"
