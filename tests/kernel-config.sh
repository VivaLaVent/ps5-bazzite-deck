#!/bin/bash
# kernel/config/ps5.config applied to a config like rmux's: kexec handover must not reserve memory at boot by default.
# The default sets aside about 1.6 GiB of movable-only CMA scratch that GPU buffers in system memory cannot use.
set -u
K=$(cd "$(dirname "$0")/.." && pwd)/kernel
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
C=$T/.config
printf '%s\n' CONFIG_KEXEC=y CONFIG_KEXEC_FILE=y CONFIG_KEXEC_HANDOVER=y CONFIG_KEXEC_HANDOVER_ENABLE_DEFAULT=y > "$C"
# shellcheck source=kernel/scripts/config.sh
. "$K/scripts/config.sh"
cfg_file "$K/config/ps5.config"
check "handover memory is not reserved by default" "$(grep -c '^CONFIG_KEXEC_HANDOVER_ENABLE_DEFAULT=y' "$C")" 0
check "the option is recorded as not set" "$(grep -c '^# CONFIG_KEXEC_HANDOVER_ENABLE_DEFAULT is not set$' "$C")" 1
check "kexec file loading stays on for ps5-kexec" "$(grep -c '^CONFIG_KEXEC_FILE=y' "$C")" 1
exit $fail
