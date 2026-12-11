#!/usr/bin/env bash
set -uo pipefail
B=$(cd "$(dirname "$0")/.." && pwd)/image/system_files/usr
ROLL=$B/lib/dracut/modules.d/90ps5-rollback/ps5-rollback.sh
SUCC=$B/bin/ps5-boot-success
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT; E=$D/esp
NEW=$(printf 'a%.0s' {1..64}); OLD=$(printf 'b%.0s' {1..64})

# A stub for ps5-kexec-load: records its arguments and fails, so the script falls through to a normal reboot
# the way it would when kexec is unavailable on the hardware.
KX=$D/kexec-stub; printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "%s/kexec-args"\nexit 1\n' "$D" > "$KX"; chmod +x "$KX"

# A boot partition with a default deployment at root and, unless told otherwise, one previous deployment under ostree/.
mk() { rm -rf "$E"; mkdir -p "$E"; printf 'bzImage\n' > "$E/bzImage"; printf 'init\n' > "$E/initrd.img"
    printf 'root=UUID=aaa rw default\n' > "$E/cmdline.txt"; }
prev() { mkdir -p "$E/ostree/$1"; printf 'pvmlinuz\n' > "$E/ostree/$1/vmlinuz"
    printf 'pinit\n' > "$E/ostree/$1/initramfs.img"; printf 'root=UUID=aaa rw %s\n' "$1" > "$E/ostree/$1/cmdline.txt"; }
roll() { PS5_ESP=$E PS5_LOG=$D/log PS5_REBOOT="touch $D/rebooted" PS5_ROLLBACK_THRESHOLD=${1:-2} \
    PS5_KEXEC=$KX PS5_KEXEC_DIR=$D/stage sh "$ROLL"; }
succ() { PS5_ESP=$E PS5_LOG=$D/log sh "$SUCC"; }
cnt() { tr -cd 0-9 < "$E/ps5-bootcount" 2>/dev/null || echo missing; }
override() { [ -e "$E/path-override.txt" ] && tr '\n' ' ' < "$E/path-override.txt" || echo none; }
rebooted() { [ -e "$D/rebooted" ] && echo yes || echo no; }
kexeced() { [ -e "$D/kexec-args" ] && echo yes || echo no; }
reset() { rm -f "$D/rebooted" "$D/kexec-args"; rm -rf "$D/stage"; }
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }

# A healthy boot: the module counts the attempt, the system comes up, ps5-boot-success clears it. No rollback, no kexec.
reset; mk; prev "$OLD.0"; roll
check "healthy boot: count reaches 1" "$(cnt)" 1
check "healthy boot: no rollback yet" "$(override)" none
check "healthy boot: no kexec attempt" "$(kexeced)" no
succ; check "multi-user clears the count" "$(cnt)" 0
check "healthy boot: no reboot" "$(rebooted)" no

# Two failed boots in a row (success never runs): the second trips the rollback.
reset; mk; prev "$OLD.0"; roll
check "1st failed boot: count 1, no rollback" "$(cnt) $(override)" "1 none"
check "1st failed boot: no kexec" "$(kexeced)" no
roll
check "2nd failed boot: rolled back, count reset" "$(cnt)" 0
check "2nd failed boot: path-override points at the previous deployment" "$(override)" "bzImage=ostree/$OLD.0/vmlinuz initrd.img=ostree/$OLD.0/initramfs.img "
check "2nd failed boot: default cmdline backed up" "$([ -e "$E/cmdline.txt.bak" ] && echo yes)" yes
check "2nd failed boot: cmdline is the previous deployment's" "$(cat "$E/cmdline.txt")" "root=UUID=aaa rw $OLD.0"
# the automatic path is tried first: the previous deployment is staged off the partition and handed to the helper
check "2nd failed boot: kexec attempted" "$(kexeced)" yes
check "2nd failed boot: staged vmlinuz copied" "$(cat "$D/stage/vmlinuz")" pvmlinuz
check "2nd failed boot: helper got the staged files + /usr firmware root" "$(tr '\n' ' ' < "$D/kexec-args")" "$D/stage/vmlinuz $D/stage/initramfs.img $D/stage/cmdline.txt /usr "
# the helper failed (stub exits 1), so it falls through to a normal reboot for the loader
check "2nd failed boot: fell through to reboot" "$(rebooted)" yes

# A rollback already in place: leave it alone, never loop, never kexec.
reset; roll; roll
check "override already present: not touched" "$(override)" "bzImage=ostree/$OLD.0/vmlinuz initrd.img=ostree/$OLD.0/initramfs.img "
check "override already present: no kexec" "$(kexeced)" no
check "override already present: no reboot" "$(rebooted)" no

# No previous deployment to fall back to: count climbs but no rollback, no kexec.
reset; mk; roll; roll; roll
check "no previous deployment: count climbs" "$(cnt)" 3
check "no previous deployment: no rollback" "$(override)" none
check "no previous deployment: no kexec" "$(kexeced)" no
check "no previous deployment: no reboot" "$(rebooted)" no

# Two previous deployments (ambiguous): refuse to guess.
reset; mk; prev "$OLD.0"; prev "$NEW.0"; roll; roll
check "ambiguous previous deployments: no rollback" "$(override)" none
check "ambiguous previous deployments: no kexec" "$(kexeced)" no

# A previous deployment missing a file is not a valid target.
reset; mk; prev "$OLD.0"; rm "$E/ostree/$OLD.0/initramfs.img"; roll; roll
check "incomplete previous deployment: no rollback" "$(override)" none

# Threshold of 1 rolls back on the first failed boot.
reset; mk; prev "$OLD.0"; roll 1
check "threshold 1: rolls back at once" "$(override)" "bzImage=ostree/$OLD.0/vmlinuz initrd.img=ostree/$OLD.0/initramfs.img "
check "threshold 1: kexec attempted" "$(kexeced)" yes

# ps5-boot-success with no counter file is a harmless no-op.
mk; succ; check "success with no counter: no-op" "$([ -e "$E/ps5-bootcount" ] && echo exists || echo none)" none

exit $fail
