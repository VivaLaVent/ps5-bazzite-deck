#!/usr/bin/env bash
set -euo pipefail
KEXEC=$(cd "$(dirname "$0")/.." && pwd)/image/features/reboot/files/usr/bin/ps5-kexec
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
B=$T/boot E=$T/esp
mkdir -p "$B/loader/entries" "$E"

check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$3', got '$2'"; exit 1; fi; }

deployment() {
    local h; h=$(printf "$1%.0s" {1..64})
    mkdir -p "$B/ostree/default-$h"
    echo "kernel-$1" > "$B/ostree/default-$h/vmlinuz-7.3"
    echo "initrd-$1" > "$B/ostree/default-$h/initramfs-7.3.img"
    cat > "$B/loader/entries/ostree-$1.conf" <<EOF
title Bazzite $1
version $2
options root=UUID=r rw ostree=/ostree/boot.1/default/$h/0 ${3:-}
linux ${4:-/boot}/ostree/default-$h/vmlinuz-7.3
initrd ${4:-/boot}/ostree/default-$h/initramfs-7.3.img
EOF
}

# 1. Missing both ESP and BLS entries -> normal reboot
OUT=$(python3 -I "$KEXEC" load --esp "$T/missing" --boot "$B" --reboot-flag "$T/no-flag" --dry-run)
check "no ESP and no BLS: falls back to normal reboot" "$(grep -c 'normal reboot' <<< "$OUT")" 1

# 2. M.2-only (no USB boot partition): resolves highest-version BLS entry
deployment a 1 "karg=old" "/boot"
deployment b 2 "karg=new" ""
OUT=$(python3 -I "$KEXEC" load --esp "$T/missing" --boot "$B" --reboot-flag "$T/no-flag" --dry-run)
check "M.2-only: picks highest version BLS kernel" "$(grep -c "default-bbbb" <<< "$OUT")" 1
check "M.2-only: uses BLS options as cmdline" "$(grep -c "karg=new" <<< "$OUT")" 1

# 3. Rollback (higher version on a): picks rolled-back entry with /boot/ prefix stripped
sed -i 's/^version 1/version 3/' "$B/loader/entries/ostree-a.conf"
OUT=$(python3 -I "$KEXEC" load --esp "$T/missing" --boot "$B" --reboot-flag "$T/no-flag" --dry-run)
check "M.2-only rollback: picks version 3 (/boot/ prefix)" "$(grep -c "default-aaaa" <<< "$OUT")" 1
check "M.2-only rollback: uses rolled-back options" "$(grep -c "karg=old" <<< "$OUT")" 1

# 4. Missing kernel file on top entry falls back to next valid BLS entry
rm "$B/ostree/default-$(printf 'a%.0s' {1..64})/vmlinuz-7.3"
OUT=$(python3 -I "$KEXEC" load --esp "$T/missing" --boot "$B" --reboot-flag "$T/no-flag" --dry-run)
check "M.2-only: skips broken top entry to valid fallback" "$(grep -c "default-bbbb" <<< "$OUT")" 1

# 4b. Non-integer version field does not crash BLS parsing
deployment c not-a-number "karg=weird" ""
OUT=$(python3 -I "$KEXEC" load --esp "$T/missing" --boot "$B" --reboot-flag "$T/no-flag" --dry-run)
check "M.2-only: handles non-integer version cleanly" "$(grep -c "default-bbbb" <<< "$OUT")" 1

# 5. USB boot partition present: prefers ESP bzImage/initrd.img/cmdline.txt
echo "esp-kernel" > "$E/bzImage"
echo "esp-initrd" > "$E/initrd.img"
echo "root=UUID=r rw esp_opt=1" > "$E/cmdline.txt"
OUT=$(python3 -I "$KEXEC" load --esp "$E" --boot "$B" --reboot-flag "$T/no-flag" --dry-run)
check "ESP present: prefers ESP bzImage" "$(grep -c "$E/bzImage" <<< "$OUT")" 1
check "ESP present: reads ESP cmdline.txt" "$(grep -c "esp_opt=1" <<< "$OUT")" 1

# 6. Reboot-to-PS5 flag present: refuses to load kernel
touch "$T/reboot-to-ps5"
OUT=$(python3 -I "$KEXEC" load --esp "$E" --boot "$B" --reboot-flag "$T/reboot-to-ps5" --dry-run)
check "reboot-to-ps5 flag: skips kexec load" "$(grep -c 'not loading a kernel' <<< "$OUT")" 1
