#!/usr/bin/env bash
set -euo pipefail
SYNC=$(cd "$(dirname "$0")/.." && pwd)/image/system_files/usr/bin/ps5-bootc-sync
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
B=$T/boot E=$T/esp
mkdir -p "$B/loader/entries" "$E"

deployment() {
    local h; h=$(printf "$1%.0s" {1..64})
    mkdir -p "$B/ostree/default-$h"
    echo "kernel-$1" > "$B/ostree/default-$h/vmlinuz-7.3"
    echo "initrd-$1" > "$B/ostree/default-$h/initramfs-7.3.img"
    cat > "$B/loader/entries/ostree-$1.conf" <<E
title Bazzite $1
version $2
options root=UUID=r rw ostree=/ostree/boot.0/default/$h/0 ${3:-}
linux /ostree/default-$h/vmlinuz-7.3
initrd /ostree/default-$h/initramfs-7.3.img
E
}
sync() { python3 -I "$SYNC" --boot "$B" --esp "$E" >/dev/null; }
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$3', got '$2'"; exit 1; fi; }

deployment a 1; sync
check "fresh install boots a" "$(cat "$E/bzImage")" kernel-a
check "no rollback target yet" "$(ls "$E/ostree" 2>/dev/null | wc -l)" 0

echo " amdgpu.ps5_cu_unlock=3" >> "$E/cmdline.txt"; sed -i ':a;N;s/\n//;ba' "$E/cmdline.txt"
echo extra >> "$E/initrd.img"; sync
check "user option kept" "$(grep -c ps5_cu_unlock "$E/cmdline.txt")" 1
check "initrd.img not rewritten while the default is unchanged" "$(tail -1 "$E/initrd.img")" extra

deployment b 2 newkarg=1; sync
check "upgrade boots b" "$(cat "$E/bzImage")" kernel-b
check "upgrade replaces initrd" "$(cat "$E/initrd.img")" initrd-b
check "new karg added" "$(grep -c newkarg=1 "$E/cmdline.txt")" 1
check "user option survives upgrade" "$(grep -c ps5_cu_unlock "$E/cmdline.txt")" 1
check "a kept for rollback" "$(cat "$E"/ostree/aaaa*/vmlinuz)" kernel-a

rm "$B/loader/entries/ostree-a.conf"; sed -i 's/^version 2/version 1/' "$B/loader/entries/ostree-b.conf"
deployment c 2; sync
check "second upgrade boots c" "$(cat "$E/bzImage")" kernel-c
check "karg dropped by the image is gone" "$(grep -c newkarg "$E/cmdline.txt" || true)" 0
check "a pruned, b kept" "$(ls "$E/ostree")" bbbbbbbbbbbb

grep -o 'ostree=[^ ]*' "$B/loader/entries/ostree-b.conf" > "$T/cmdline"
check "warns when booted from an older entry" \
    "$(python3 -I "$SYNC" --boot "$B" --esp "$E" --cmdline "$T/cmdline" | grep -c 'older deployment')" 1
grep -o 'ostree=[^ ]*' "$B/loader/entries/ostree-c.conf" > "$T/cmdline"
check "quiet when booted from the default" \
    "$(python3 -I "$SYNC" --boot "$B" --esp "$E" --cmdline "$T/cmdline" | grep -c 'older deployment' || true)" 0

# --is-current: what the warm-reboot unit asks before loading the boot partition's kernel
cur() { python3 -I "$SYNC" --boot "$B" --esp "$E" --is-current && echo yes || echo no; }
check "boot partition current after a sync" "$(cur)" yes
sed -i 's/^version 1/version 3/' "$B/loader/entries/ostree-b.conf"   # bootc rollback: b is the default again
check "not current after a rollback, until the sync has run" "$(cur)" no
sync
check "rollback boots b" "$(cat "$E/bzImage")" kernel-b
check "current again after the sync" "$(cur)" yes
sed -i 's/^version 3/version 1/' "$B/loader/entries/ostree-b.conf"; sync
check "back on c" "$(cat "$E/bzImage")" kernel-c
sed -i 's/^options \(.*\)$/options \1 quiet/' "$B/loader/entries/ostree-c.conf"   # rpm-ostree kargs
check "not current after new kernel arguments" "$(cur)" no
sync
check "current once they are written" "$(cur)" yes

touch "$E/path-override.txt"; deployment d 3; sync
check "hands off during a manual rollback" "$(cat "$E/bzImage")" kernel-c
check "not current during a manual rollback" "$(cur)" no

# ps5_autoloader (#77): the default deployment's loader, found through its ostree= path under --sysroot
rm -f "$E/path-override.txt"; rm -rf "${B:?}/loader/entries"/* "${E:?}"/*; Y=$T/sysroot
deployment e 5; sync
L="$Y/ostree/boot.0/default/$(printf 'e%.0s' {1..64})/0/usr/share/ps5-bazzite-deck/loader"
async() { python3 -I "$SYNC" --boot "$B" --esp "$E" --sysroot "$Y" >/dev/null; }
async; check "no loader in the image: no autoloader folder" "$([ -e "$E/ps5_autoloader" ] && echo yes || echo no)" no
mkdir -p "$L"; echo elf-v3.3 > "$L/bazzite-bootc-loader-v3.3.elf"; async
check "a loader in the image but no folder on the boot partition: none is created" "$([ -e "$E/ps5_autoloader" ] && echo yes || echo no)" no
mkdir "$E/ps5_autoloader"; async
check "an existing folder gets the image's loader" "$(cat "$E/ps5_autoloader/bazzite-bootc-loader-v3.3.elf")" elf-v3.3
check "autoload.txt names it" "$(cat "$E/ps5_autoloader/autoload.txt")" bazzite-bootc-loader-v3.3.elf
rm "$L/bazzite-bootc-loader-v3.3.elf"; echo elf-v3.3.1 > "$L/bazzite-bootc-loader-v3.3.1.elf"; printf 'ftpsrv.elf\nbazzite-bootc-loader-v3.3.elf\n' > "$E/ps5_autoloader/autoload.txt"; async
check "update: the new loader is there" "$(cat "$E/ps5_autoloader/bazzite-bootc-loader-v3.3.1.elf")" elf-v3.3.1
check "update: the old loader is gone" "$([ -e "$E/ps5_autoloader/bazzite-bootc-loader-v3.3.elf" ] && echo yes || echo no)" no
check "update: only our line changes, the user's other payload stays" "$(tr '\n' ' ' < "$E/ps5_autoloader/autoload.txt")" "ftpsrv.elf bazzite-bootc-loader-v3.3.1.elf "
printf 'ftpsrv.elf\n' > "$E/ps5_autoloader/autoload.txt"; rm "$E/ps5_autoloader/bazzite-bootc-loader-v3.3.1.elf"; async
check "a user's own autoloader setup without our loader is left alone" "$(cat "$E/ps5_autoloader/autoload.txt")/$(find "$E/ps5_autoloader" -name 'bazzite-*' | wc -l)" "ftpsrv.elf/0"

# missing boot partition (e.g. M.2 install with boot USB drive unplugged)
deployment f 6
grep -o 'ostree=[^ ]*' "$B/loader/entries/ostree-e.conf" > "$T/cmdline-old"
OUT=$(python3 -I "$SYNC" --boot "$B" --esp "$T/missing" --cmdline "$T/cmdline-old" 2>&1 || true)
RC=0; python3 -I "$SYNC" --boot "$B" --esp "$T/missing" >/dev/null 2>&1 || RC=$?
check "missing boot partition exits non-zero" "$RC" 1
check "missing boot partition tells user to plug in USB and sync" "$(grep -c 'plug in the boot USB drive' <<< "$OUT")" 1
check "missing boot partition still warns when booted from an older entry" "$(grep -c 'older deployment' <<< "$OUT")" 1
RC=0; OUT=$(python3 -I "$SYNC" --boot "$B" --esp "$T/missing" --is-current 2>&1) || RC=$?
check "missing boot partition: --is-current exits non-zero quietly" "$RC/$(printf '%s' "$OUT" | wc -c)" "1/0"
