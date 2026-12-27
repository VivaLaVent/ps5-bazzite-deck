#!/usr/bin/env bash
# Intent: ps5-report uploads only with --share, only a report, only filtered, and says so when there is no link.
set -uo pipefail
R=$(cd "$(dirname "$0")/.." && pwd)/tools/ps5-report.sh
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
has() { if grep -qF -- "$3" <<< "$2"; then echo "ok   $1"; else echo "FAIL $1: '$3' is not in '$2'"; fail=1; fi; }
mkdir "$D/bin"; F=$D/ps5-report-1.txt
# stands in for fpaste: keeps what it was given, prints what the real one prints
stub() { printf '#!/bin/sh\ncat > "%s/sent"\necho "Uploading (1.0KiB)..." >&2\n%s\n' "$D" "$1" > "$D/bin/fpaste"; chmod +x "$D/bin/fpaste"; rm -f "$D/sent"; }
share() { PATH=$D/bin:$PATH bash "$R" --share "$@" 2>&1; }
report() { printf 'SUMMARY: stable | PS5\n  addr AA:BB:CC:DD:EE:FF\n' > "$F"; }

report; stub 'echo https://paste.centos.org/view/abc123'
OUT=$(share "$F")
check "a saved report: exit 0" "$?" 0
has "the link is shown" "$OUT" "link to the report: https://paste.centos.org/view/abc123"
has "and how long it works" "$OUT" "24 hours"
check "an address an older ps5-report left in the file isn't uploaded" "$(sed -n 2p "$D/sent")" "  addr AA:BB:CC:xx:xx:xx"
check "the file itself stays as it was" "$(sed -n 2p "$F")" "  addr AA:BB:CC:DD:EE:FF"

stub 'exit 1'; OUT=$(share "$F"); check "a failed upload: exit 1" "$?" 1
has "a failed upload names the file" "$OUT" "The report is in $F"
stub 'echo "<html>502 Bad Gateway</html>"'; OUT=$(share "$F"); check "an answer without a link is a failed upload" "$?" 1
stub 'echo https://paste.centos.org/view/x'
echo 'my passwords' > "$D/other.txt"; share "$D/other.txt" > /dev/null
check "a file that isn't a report is refused and not sent" "$? $([ -e "$D/sent" ] && echo sent || echo no)" "1 no"
share "$D/none.txt" > /dev/null; check "a missing file is refused" "$? $([ -e "$D/sent" ] && echo sent || echo no)" "1 no"
# the filter needs python3: without it nothing may go out unfiltered
printf '#!/bin/sh\nexit 1\n' > "$D/bin/python3"; chmod +x "$D/bin/python3"
printf '#!/bin/sh\ncat > "%s/sent"\n[ -s "%s/sent" ] && echo https://paste.centos.org/view/x\n' "$D" "$D" > "$D/bin/fpaste"
OUT=$(share "$F"); check "a filter that fails sends no report" "$? $(cat "$D/sent")" "1 "
rm "$D/bin/python3"
mkdir "$D/only"; for t in bash grep; do ln -s "$(command -v $t)" "$D/only/$t"; done
OUT=$(PATH=$D/only bash "$R" --share "$F" 2>&1); check "no fpaste: exit 1" "$?" 1
has "no fpaste: says so" "$OUT" "fpaste isn't in this image"
# the release notes run it as bash <(curl ...)
stub 'echo https://paste.centos.org/view/pipe'
has "from a pipe too" "$(PATH=$D/bin:$PATH bash -c 'bash <(cat "$1") --share "$2"' _ "$R" "$F" 2>&1)" "view/pipe"
exit $fail
