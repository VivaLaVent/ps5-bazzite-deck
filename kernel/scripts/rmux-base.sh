#!/bin/bash
# rmux's linux.patch as published at the commit kernel/base/PROVENANCE.md names, checked against its sha256.
# The kernel no longer applies it: its sections are the rmux-*.patch files in the series (rmux-verify.sh checks).
# Usage: kernel/scripts/rmux-base.sh FILE   (RMUX_URL overrides where it is fetched from)
set -euo pipefail
OUT=${1:?usage: rmux-base.sh FILE}
COMMIT=8de2aff32314686792fb69b05ff2ebf8c120f67e
SHA256=473ac5f1a6f4eb8fe0b2ec252ccefb4e5b3afd41780ae872381c7bfaf9f08726
curl -fsSL -o "$OUT" "${RMUX_URL:-https://raw.githubusercontent.com/VivaLaVent/ps5-linux-patches-rmux/$COMMIT/linux.patch}"
echo "$SHA256  $OUT" | sha256sum -c --quiet || { echo "$OUT is not rmux's linux.patch at $COMMIT"; rm -f "$OUT"; exit 1; }
