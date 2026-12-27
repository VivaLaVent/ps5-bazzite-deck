#!/usr/bin/env bash
# Intent: ps5-led only writes to presets the kernel has, keeps the choice for the next start, and "default" forgets it.
set -uo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
S=$REPO/image/features/light/files/usr/bin/ps5-led
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
has() { if grep -qF -- "$3" <<< "$2"; then echo "ok   $1"; else echo "FAIL $1: '$3' is not in '$2'"; fail=1; fi; }
L=$T/sys/class/leds CONF=$T/etc/ps5-bazzite-deck/led.conf
fresh() {
    rm -rf "${T:?}"/*
    for p in white_dim off purple zoneb_white_pulse; do mkdir -p "$L/ps5:$p:indicator"; echo 0 > "$L/ps5:$p:indicator/brightness"; done
    mkdir -p "$L/input3::capslock"; echo 0 > "$L/input3::capslock/brightness"
}
led() { PS5_ROOT=$T sh "$S" "$@" 2>&1; }
lit() { for d in "$L"/*; do [ "$(cat "$d/brightness")" = 1 ] && basename "$d"; done | xargs; }
dark() { for d in "$L"/*; do echo 0 > "$d/brightness"; done; }

fresh; led purple > /dev/null
check "a preset is lit and kept" "$(lit) $(cat "$CONF")" "ps5:purple:indicator LED=purple"
has "status names it" "$(led)" "at every start: purple"
dark; led boot; check "the next start lights it again" "$? $(lit)" "0 ps5:purple:indicator"
dark; led off > /dev/null; dark; led boot; check "off is a preset too" "$(lit)" "ps5:off:indicator"
dark; led default > /dev/null
check "default: white_dim again, nothing kept" "$(lit) $([ -e "$CONF" ] && echo kept || echo no)" "ps5:white_dim:indicator no"
dark; led boot; check "nothing chosen: a start touches nothing" "$? $(lit)" "0 "
for bad in green ../leds "purple:indicator/../ps5:off" "input3::capslock" "" "pur ple" 'pur*'; do
    fresh; [ -n "$bad" ] || continue
    led "$bad" > /dev/null; check "'$bad' is refused" "$? $(lit) $([ -e "$CONF" ] && echo kept || echo no)" "1  no"
done
fresh; check "list: the kernel's presets, the power button light marked" "$(led list | tr -s ' ' | xargs)" \
    "off purple white_dim zoneb_white_pulse (power button light)"
mkdir -p "${CONF%/*}"; echo LED=gone > "$CONF"
OUT=$(led boot); check "a kept preset the kernel no longer has fails, nothing is lit" "$? $(lit)" "1 "
has "and is named" "$OUT" "no preset 'gone'"
rm -r "$L"; has "no driver: says so" "$(led purple)" "no light bar driver"
# the preset "default" lights is the one the kernel starts with, and it exists
grep -q "PRESET(white_dim)" "$REPO"/kernel/patches/*/*.patch; check "the kernel has white_dim" "$?" 0
exit $fail
