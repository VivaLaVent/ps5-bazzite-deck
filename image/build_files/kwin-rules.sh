#!/bin/bash
# A KWin window rule of our own next to Bazzite's (Steam's keyboard). Spectacle covers the screen while you choose
# what to capture. KWin counts that as a full-screen app and switches VRR on and off for it, and on the PS5 each switch
# can set the display up again: two black moments of 4 s per screenshot at 4K120 (sargntpi, Pro).
set -euo pipefail
f=${1:-/etc/xdg/kwinrulesrc}
get() { kreadconfig6 --file "$f" --group General --key "$1" --default "$2"; }
put() { kwriteconfig6 --file "$f" --group "$1" --key "$2" "$3"; }

# KWin reads only the groups in this list. An older file has a count instead, and groups named 1, 2, ...
rules=$(get rules '')
[ -n "$rules" ] || rules=$(seq -s, "$(get count 0)")
rules=${rules:+$rules,}ps5-spectacle
put General rules "$rules"
put General count "$(tr ',' '\n' <<< "$rules" | wc -l)"
put ps5-spectacle Description 'No VRR for screenshots'
put ps5-spectacle wmclass org.kde.spectacle
put ps5-spectacle wmclassmatch 1
put ps5-spectacle adaptivesync false
put ps5-spectacle adaptivesyncrule 2
echo "kwinrulesrc: rules $rules"
