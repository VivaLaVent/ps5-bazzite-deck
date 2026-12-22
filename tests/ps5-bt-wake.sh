#!/bin/bash
set -uo pipefail
S=$(cd "$(dirname "$0")/.." && pwd)/image/features/bluetooth/files/usr/bin/ps5-bt-wake
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
T=$(mktemp -d); export T; trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"; printf '#!/bin/sh\nexit 0\n' > "$T/bin/sleep"
cat > "$T/bin/bluetoothctl" << 'B'
#!/bin/bash
case $1 in
    devices) [ -e "$T/gone" ] || echo "Device AA:BB:CC:DD:EE:FF DualSense Wireless Controller"; echo "Device 11:22:33:44:55:66 Headphones" ;;
    info) if [ "$2" = AA:BB:CC:DD:EE:FF ]; then echo "	Icon: input-gaming"; else echo "	Icon: audio-headphones"; fi ;;
    connect) echo "connect $2" >> "$T/log"; [ "$CONNECT" = works ] && echo aa:bb:cc:dd:ee:ff > "$T/root/sys/class/input/input7/uniq" ;;
    disconnect) echo "disconnect $2" >> "$T/log"; touch "$T/gone" ;;
esac
B
chmod +x "$T/bin/"*
run() { rm -rf "$T/root" "$T/gone" "$T/log"; mkdir -p "$T/root/sys/class/input/input7"; echo "$1" > "$T/root/sys/class/input/input7/uniq"; touch "$T/log"
        CONNECT=$2 PS5_ROOT=$T/root PATH=$T/bin:$PATH bash "$S" >/dev/null; paste -sd, "$T/log"; }
check "a working controller is left alone" "$(run aa:bb:cc:dd:ee:ff works)" ""
check "a controller without input is connected" "$(run "" works)" "connect AA:BB:CC:DD:EE:FF"
check "still without input: disconnected once" "$(run "" fails)" "connect AA:BB:CC:DD:EE:FF,disconnect AA:BB:CC:DD:EE:FF"
exit $fail
