#!/bin/bash
# kernel/base/config is rmux's config exactly as published at the commit kernel/base/PROVENANCE.md names: our options
# go in kernel/config/ps5.config, never into the vendored file. (kernel/scripts/rmux-verify.sh checks his patch.)
set -u
cd "$(dirname "$0")/../kernel/base" || exit 1
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
check "config matches SHA256SUMS" "$(sha256sum -c --quiet SHA256SUMS >/dev/null 2>&1; echo $?)" 0
check "SHA256SUMS covers config" "$(awk '{print $2}' SHA256SUMS | tr '\n' ' ')" "config "
check "the config builds in the VCN firmware vcn-firmware.sh makes" \
  "$(grep -c '^CONFIG_EXTRA_FIRMWARE="amdgpu/ps5_vcn.bin"$' config)" 1
exit $fail
