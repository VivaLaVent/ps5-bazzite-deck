#!/bin/sh
# Automatic rollback after repeated failed boots (issue #114). When an M.2 install can't boot (root not found, the
# dracut emergency shell with no sudo), `bootc rollback` can't be run. This counts boots that don't reach the system:
# ps5-boot-success clears the count once multi-user is up. On the THRESHOLD-th failed boot in a row it points the
# loader at the previous deployment, exactly as a manual rollback does (ROLLBACK.txt), and reboots.
#
# Fail-safe: any problem (no boot partition, no single good previous deployment, a rollback already in progress) leaves
# the normal emergency shell untouched. It never rolls back more than once (a present path-override.txt stops it), so a
# drive fault can't loop. The reboot returns the PS5 to its menu; relaunch the loader and it boots the previous
# deployment. Testable with PS5_ESP (a directory instead of the boot partition), PS5_REBOOT and PS5_LOG.
set -eu
THRESHOLD=${PS5_ROLLBACK_THRESHOLD:-2}
LOG=${PS5_LOG:-/dev/kmsg}
log() { echo "ps5-rollback: $*" > "$LOG" 2>/dev/null || true; }
# A reboot that does not rely on any one tool being in the initramfs: the path-override.txt is already on disk,
# so getting the console to restart is all that is left. PS5_REBOOT overrides the whole thing for tests.
reboot_now() {
    if [ -n "${PS5_REBOOT:-}" ]; then eval "$PS5_REBOOT"; return; fi
    reboot -f 2>/dev/null || systemctl --force reboot 2>/dev/null || {
        echo 1 > /proc/sys/kernel/sysrq 2>/dev/null || true; echo b > /proc/sysrq-trigger 2>/dev/null || true; }
}

esp=${PS5_ESP:-}
mounted=
if [ -z "$esp" ]; then
    esp=/run/ps5-rollback-esp
    mkdir -p "$esp" 2>/dev/null || exit 0
    dev=
    i=0
    while [ "$i" -lt 10 ]; do
        if [ -e /dev/ps5-boot ]; then dev=/dev/ps5-boot; break; fi
        d=$(blkid -L boot 2>/dev/null) && [ -n "$d" ] && { dev=$d; break; }
        i=$((i + 1)); sleep 1
    done
    [ -n "$dev" ] || exit 0
    mount -t vfat -o rw "$dev" "$esp" 2>/dev/null || exit 0
    mounted=1
fi
cleanup() { if [ -n "$mounted" ]; then umount "$esp" 2>/dev/null || true; fi; }
trap cleanup EXIT

C="$esp/ps5-bootcount"
n=0
if [ -f "$C" ]; then n=$(tr -cd 0-9 < "$C" 2>/dev/null || echo 0); fi
[ -n "$n" ] || n=0
n=$((n + 1))
printf '%s\n' "$n" > "$C" 2>/dev/null || exit 0
sync 2>/dev/null || true
log "boot attempt $n of $THRESHOLD before rollback"
[ "$n" -ge "$THRESHOLD" ] || exit 0

if [ -e "$esp/path-override.txt" ]; then log "a rollback is already in place, staying on it"; exit 0; fi

prev=
count=0
for d in "$esp"/ostree/*/; do
    [ -d "$d" ] || continue
    [ -s "$d/vmlinuz" ] || continue
    [ -s "$d/initramfs.img" ] || continue
    [ -s "$d/cmdline.txt" ] || continue
    prev=$d; count=$((count + 1))
done
if [ "$count" != 1 ]; then log "no single previous deployment to roll back to ($count found), staying put"; exit 0; fi

id=$(basename "$prev")
[ ! -e "$esp/cmdline.txt" ] || cp "$esp/cmdline.txt" "$esp/cmdline.txt.bak" 2>/dev/null || true
printf 'bzImage=ostree/%s/vmlinuz\ninitrd.img=ostree/%s/initramfs.img\n' "$id" "$id" > "$esp/path-override.txt"
cp "$prev/cmdline.txt" "$esp/cmdline.txt"
printf '0\n' > "$C"
sync 2>/dev/null || true
log "rolling back to the previous deployment (ostree/$id) after $n failed boots"

# Prefer an automatic recovery: copy the previous deployment off the boot partition, release the partition, and
# kexec straight into it, so the console does not have to pass back through its menu and the loader. If that is
# unavailable (no helper, kexec_file_load fails, an older kernel), fall through to a normal reboot: the loader
# reads the path-override.txt written just above and boots the previous deployment after one manual relaunch.
# The firmware the loader injected lives at /usr in the initramfs, which ps5-kexec-load re-appends to the initrd.
stage=${PS5_KEXEC_DIR:-/run/ps5-rollback-boot}
if mkdir -p "$stage" 2>/dev/null &&
    cp "$prev/vmlinuz" "$stage/vmlinuz" 2>/dev/null &&
    cp "$prev/initramfs.img" "$stage/initramfs.img" 2>/dev/null &&
    cp "$prev/cmdline.txt" "$stage/cmdline.txt" 2>/dev/null; then
    cleanup; trap - EXIT   # release the boot partition before kexec
    "${PS5_KEXEC:-/usr/bin/ps5-kexec-load}" \
        "$stage/vmlinuz" "$stage/initramfs.img" "$stage/cmdline.txt" "${PS5_FWROOT:-/usr}" || true
    log "automatic kexec unavailable, rebooting for the loader to pick up the rollback"
else
    log "could not stage the previous deployment for kexec, rebooting for the loader to pick it up"
    cleanup; trap - EXIT
fi
reboot_now
