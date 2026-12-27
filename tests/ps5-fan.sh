#!/usr/bin/env bash
# Intent: ps5-fan writes what the ps5_fan driver takes (#284), keeps only the curve across starts, and changes one
# option in cmdline.txt without touching the others.
set -uo pipefail
S=$(cd "$(dirname "$0")/.." && pwd)/image/features/power/files/usr/bin/ps5-fan
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
has() { if grep -qF -- "$3" <<< "$2"; then echo "ok   $1"; else echo "FAIL $1: '$3' is not in '$2'"; fail=1; fi; }
H=$T/sys/class/hwmon/hwmon4 CONF=$T/etc/ps5-bazzite-deck/fan.conf E=$T/boot/efi
fresh() {
    rm -rf "${T:?}"/*; mkdir -p "$T/sys/class/hwmon/hwmon1" "$H" "$T/sys/module/ps5_fan/parameters" "$E"
    echo k10temp > "$T/sys/class/hwmon/hwmon1/name"; echo ps5_fan > "$H/name"
    echo 3 > "$H/pwm1_enable"; echo 77 > "$H/pwm1"; echo 61500 > "$H/temp1_input"
    echo 80 > "$T/sys/module/ps5_fan/parameters/target"
    echo "root=UUID=x rw quiet" > "$E/cmdline.txt"
}
fan() { PS5_ROOT=$T sh "$S" "$@" 2>&1; }
cmd() { cat "$E/cmdline.txt"; }

fresh
check "status names the console's own control and its target" "$(fan | head -1)" "Fan: the console's own control, target 80 °C"
check "status shows temperature and speed" "$(fan status | sed -n 2p)" "  now: chip at 61 °C, fan at 30%"
echo 0 > "$T/sys/module/ps5_fan/parameters/target"
check "target 0 is Sony's" "$(fan | head -1)" "Fan: the console's own control, at Sony's target"

fresh; fan speed 50 > /dev/null
check "speed 50: manual mode, half duty" "$(cat "$H/pwm1_enable" "$H/pwm1" | xargs)" "1 128"
fan speed 100% > /dev/null
check "speed 100%: full duty" "$(cat "$H/pwm1")" 255
check "a fixed speed is not kept" "$([ -e "$CONF" ] && echo kept || echo no)" no
for bad in "" 0 050 19 101 1000 -5 5x 30.5 99999999999999999999; do
    fresh; fan speed "$bad" > /dev/null
    check "speed '$bad' is refused and changes nothing" "$? $(cat "$H/pwm1_enable" "$H/pwm1" | xargs)" "1 3 77"
done

fresh; fan curve > /dev/null
check "curve: on now" "$(cat "$H/pwm1_enable")" 2
echo 3 > "$H/pwm1_enable"; fan boot > /dev/null
check "curve: on again at the next start" "$(cat "$H/pwm1_enable")" 2
has "status says the curve is kept" "$(fan)" "at every start: the kernel's curve"
fan auto > /dev/null
check "auto: the console's own control" "$(cat "$H/pwm1_enable")" 3
fan boot > /dev/null; check "auto: the next start leaves it alone" "$? $(cat "$H/pwm1_enable")" "0 3"

fresh; fan target 70 > /dev/null
check "target: added to cmdline.txt" "$(cmd)" "root=UUID=x rw quiet ps5_fan.target=70"
fan target 65 > /dev/null
check "another target replaces it" "$(cmd)" "root=UUID=x rw quiet ps5_fan.target=65"
fan target default > /dev/null
check "default takes it out again" "$(cmd)" "root=UUID=x rw quiet"
printf 'ps5_fan.target=50 a=1 xps5_fan.target=9 ps5_fan.target=60\r\nps5_fan.target=1\n' > "$E/cmdline.txt"; fan target 75 > /dev/null
check "every old value goes, on the first line only, Windows line ending included" "$(cmd)" \
    "a=1 xps5_fan.target=9 ps5_fan.target=75
ps5_fan.target=1"
for bad in "" 39 91 abc "70 init=/bin/sh"; do
    fresh; fan target "$bad" > /dev/null; check "target '$bad' is refused" "$? $(cmd)" "1 root=UUID=x rw quiet"
done
fresh; mkdir -p "$T/boot/loader/entries"; echo "options root=x ps5_fan.target=60 rw" > "$T/boot/loader/entries/a.conf"
has "default with an rpm-ostree option names it" "$(fan target default)" "sudo rpm-ostree kargs --delete=ps5_fan.target=60"
fresh; rm "$E/cmdline.txt"; has "no boot partition: says so" "$(fan target 70)" "plug in the boot USB drive"

fresh; rm -r "$H"; has "no fan driver: says so" "$(fan curve)" "no ps5_fan driver"
check "and nothing is kept" "$([ -e "$CONF" ] && echo kept || echo no)" no
fresh; rm "$H/pwm1_enable"; mkdir "$H/pwm1_enable"; OUT=$(fan curve); RC=$?
check "a refused write fails and is not kept" "$RC $([ -e "$CONF" ] && echo kept || echo no) $OUT" "1 no ps5-fan: the fan driver did not take pwm1_enable=2"
exit $fail
