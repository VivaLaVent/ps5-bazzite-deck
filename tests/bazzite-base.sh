#!/bin/bash
# tools/bazzite-base.sh: a new Bazzite reaches Stable only after a week on Beta.
set -euo pipefail
S=$(cd "$(dirname "$0")/.." && pwd)/tools/bazzite-base.sh
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; cd "$W"; mkdir image
d() { printf 'sha256:%064d' "$1"; }
pins() { printf 'BIB_IMAGE=x@sha256:y\nBASE_DIGEST=%s\nBETA_BASE_DIGEST=%s\nBETA_BASE_SINCE=%s\n' "$(d "$1")" "$(d "$2")" "$3"; }
pins 1 1 2026-12-28 > image/pins.env
run() {
  bash "$S" "$(d "$1")" "$2"
  diff <(pins "$3" "$4" "$5") image/pins.env || { echo "FAIL: Bazzite $1 on $2"; exit 1; }
}
run 2 2027-01-04 1 2 2027-01-04   # new on Monday: Beta only
run 2 2027-01-06 1 2 2027-01-04   # run by hand in between: nothing
run 3 2027-01-11 2 3 2027-01-11   # a week later Stable gets what Beta had, not the newest
run 4 2027-01-13 2 4 2027-01-13   # Beta moved early: its week starts again
run 4 2027-01-18 2 4 2027-01-13
run 4 2027-01-20 4 4 2027-01-13   # nothing newer: Stable catches up
if bash "$S" "" 2027-01-25 >/dev/null || bash "$S" "sha256:12" 2027-01-25 >/dev/null; then echo "FAIL: took a bad digest"; exit 1; fi
diff <(pins 4 4 2027-01-13) image/pins.env
echo "bazzite-base: ok"
