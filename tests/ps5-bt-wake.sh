#!/bin/bash
set -uo pipefail
S=$(cd "$(dirname "$0")/.." && pwd)/image/features/bluetooth/files/usr/bin/ps5-bt-wake
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
T=$(mktemp -d); export T; trap 'rm -rf "$T"' EXIT
D=$T/sys/bus/hid/drivers/playstation/0005:054C:0CE6.0008
mkdir -p "$T/bin" "$T/dev" "$D/hidraw/hidraw4"; echo HID_UNIQ=aa:bb:cc:dd:ee:ff > "$D/uevent"
cat > "$T/bin/sleep" << 'B'
#!/bin/sh
echo x >> "$T/rounds"
[ "$(wc -l < "$T/rounds")" = "${WAKES_AT:-0}" ] && echo 1 > "$T/dev/hidraw4"
exit 0
B
cat > "$T/bin/bluetoothctl" << 'B'
#!/bin/sh
echo "$*" >> "$T/log"; echo 1 > "$T/dev/hidraw4"
B
chmod +x "$T/bin/"*
run() { printf '%s' "$1" > "$T/dev/hidraw4"; : > "$T/log"; : > "$T/rounds"
        WAKES_AT=${2:-0} PS5_ROOT=$T PATH=$T/bin:$PATH bash "$S" >/dev/null; cat "$T/log"; }
check "a controller that sends reports is left alone" "$(run 1)" ""
check "a controller that starts a moment later is left alone" "$(run "" 2)" ""
check "a silent controller is disconnected once" "$(run "")" "disconnect aa:bb:cc:dd:ee:ff"
exit $fail
