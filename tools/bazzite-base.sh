#!/bin/bash
# Bazzite's image under the two channels (image/pins.env): Stable gets what Beta has had for a week, Beta gets NEWEST.
# Usage, from the repository root: tools/bazzite-base.sh sha256:NEWEST [YYYY-MM-DD]   (the date defaults to today)
set -euo pipefail
P=image/pins.env
NEWEST=$1 TODAY=${2:-$(date -u +%F)}
[[ "$NEWEST" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "not a digest: $NEWEST"; exit 1; }
. "$P"
pin() { sed -i "s|^$1=.*|$1=$2|" "$P"; }
if [ $(( $(date -ud "$TODAY" +%s) - $(date -ud "$BETA_BASE_SINCE" +%s) )) -ge $((7 * 86400)) ]; then
  pin BASE_DIGEST "$BETA_BASE_DIGEST"
fi
if [ "$NEWEST" != "$BETA_BASE_DIGEST" ]; then
  pin BETA_BASE_DIGEST "$NEWEST"
  pin BETA_BASE_SINCE "$TODAY"
fi
