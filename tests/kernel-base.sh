#!/bin/bash
# kernel/base is rmux's patch set exactly as published at the commit kernel/base/PROVENANCE.md names: fixes go in
# kernel/patches, never into the vendored files.
set -u
cd "$(dirname "$0")/../kernel/base" || exit 1
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
check "linux.patch and config match SHA256SUMS" "$(sha256sum -c --quiet SHA256SUMS >/dev/null 2>&1; echo $?)" 0
check "SHA256SUMS covers both files" "$(awk '{print $2}' SHA256SUMS | sort | tr '\n' ' ')" "config linux.patch "
check "the config builds in the VCN firmware vcn-firmware.sh makes" \
  "$(grep -c '^CONFIG_EXTRA_FIRMWARE="amdgpu/ps5_vcn.bin"$' config)" 1
exit $fail
