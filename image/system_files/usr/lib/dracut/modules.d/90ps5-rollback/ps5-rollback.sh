#!/bin/sh
# Automatic rollback when a start ends in the initramfs emergency shell (#114): bootc isn't there, so the previous
# deployment can't be chosen from that shell. This runs from dracut's emergency hook, so only when a start has
# already failed: a start that works never comes here and nothing is written to the boot partition for it.
#
# The record is the first line of ps5-auto-rollback.txt on the boot partition:
#   failed N         N starts in a row ended here. At THRESHOLD the previous deployment is started instead.
#   rolled-back ID   path-override.txt points the loader at ostree/ID (what ROLLBACK.txt describes by hand).
#   gave-up          the previous deployment ended here too, so the deployment isn't the cause: the rollback was
#                    undone and nothing more is tried until a start works.
# A start that reaches the system clears the record, and after a rollback makes the running deployment the default
# (ps5-bootc-sync --confirm-boot). A path-override.txt without that record is a manual rollback and is left alone.
#
# Testable with PS5_ESP (a directory in place of the boot partition), PS5_CMDLINE, PS5_RUN, PS5_LOG, PS5_KEXEC,
# PS5_KEXEC_DIR and PS5_REBOOT.
set -u
THRESHOLD=${PS5_ROLLBACK_THRESHOLD:-2}
say() { echo "ps5-rollback: $*"; echo "ps5-rollback: $*" > "${PS5_LOG:-/dev/kmsg}" 2>/dev/null || true; }
reboot_now() {
    if [ -n "${PS5_REBOOT:-}" ]; then eval "$PS5_REBOOT"; return; fi
    reboot -f 2>/dev/null || systemctl --force reboot 2>/dev/null || {
        echo 1 > /proc/sys/kernel/sysrq 2>/dev/null; echo b > /proc/sysrq-trigger 2>/dev/null; }
}

# rd.break is someone asking for this shell, not a failed start
case " $(cat "${PS5_CMDLINE:-/proc/cmdline}" 2>/dev/null) " in *" rd.break"*) exit 0 ;; esac
# once per start: leaving the emergency shell and landing in it again is still the same failed start
ran=${PS5_RUN:-/run}/ps5-rollback.ran
[ ! -e "$ran" ] || exit 0
: > "$ran" 2>/dev/null || true

esp=${PS5_ESP:-}
mounted=
if [ -z "$esp" ]; then
    esp=/run/ps5-rollback-esp
    mkdir -p "$esp" 2>/dev/null || exit 0
    dev=
    i=0
    while [ "$i" -lt 5 ]; do
        dev=$(blkid -L boot 2>/dev/null) && [ -n "$dev" ] && break
        dev=; i=$((i + 1)); sleep 1
    done
    [ -n "$dev" ] || exit 0
    mount -t vfat -o rw,shortname=winnt "$dev" "$esp" 2>/dev/null || exit 0
    mounted=1
fi
# the partition the loader started from holds its cmdline.txt; anything else labelled boot is not ours to write to
[ -f "$esp/cmdline.txt" ] || { if [ -n "$mounted" ]; then umount "$esp" 2>/dev/null; fi; exit 0; }
cleanup() { if [ -n "$mounted" ]; then sync 2>/dev/null; umount "$esp" 2>/dev/null || true; mounted=; fi; }
trap cleanup EXIT

S="$esp/ps5-auto-rollback.txt"
# The second argument is for whoever opens the file on a PC. A version older than v3.4.10 has no --confirm-boot: after a
# rollback to one, path-override.txt stays until its last step is done by hand, and the file has to say so.
record() {
    printf '%s\n\n%s\n' "$1" "${2:-Written by ps5-rollback after a start that ended in the emergency shell. Cleared by the next start that works. See ROLLBACK.txt.}" > "$S.new" 2>/dev/null &&
        mv "$S.new" "$S" 2>/dev/null
}
state=
[ -f "$S" ] && read -r state < "$S"

case "$state" in
    gave-up)
        say "the previous version did not start either, so nothing more is tried automatically"
        say "an M.2 that is no longer found: https://github.com/VivaLaVent/ps5-bazzite-deck/blob/main/docs/m2-recovery.md"
        exit 0 ;;
    rolled-back*)
        if [ -e "$esp/path-override.txt" ]; then
            # the previous deployment ended here as well: put the default back, so that once the cause is fixed the
            # console starts the newest version again instead of staying on the old one
            [ -f "$esp/cmdline.txt.bak" ] && mv "$esp/cmdline.txt.bak" "$esp/cmdline.txt" 2>/dev/null
            rm -f "$esp/path-override.txt"
            record gave-up
            say "the previous version did not start either: the automatic rollback is undone"
            say "an M.2 that is no longer found: https://github.com/VivaLaVent/ps5-bazzite-deck/blob/main/docs/m2-recovery.md"
            exit 0
        fi
        # path-override.txt is gone: the rollback was finished by hand on a version that doesn't clear this record,
        # so it is the default that failed here, for the first time
        state= ;;
esac

if [ -e "$esp/path-override.txt" ]; then say "a manual rollback is in place (path-override.txt), leaving it alone"; exit 0; fi

n=${state#failed }
case "$n" in ''|*[!0-9]*) n=0 ;; esac
n=$((n + 1))

prev=
count=0
for d in "$esp"/ostree/*/; do
    [ -s "$d/vmlinuz" ] || continue
    [ -s "$d/initramfs.img" ] || continue
    [ -s "$d/cmdline.txt" ] || continue
    prev=${d%/}; count=$((count + 1))
done

if [ "$n" -lt "$THRESHOLD" ] || [ "$count" != 1 ]; then
    record "failed $n" || exit 0
    if [ "$count" != 1 ]; then
        say "this start failed ($n in a row). No automatic rollback: $count previous versions on the boot partition, it takes exactly one"
    else
        say "this start failed. If the next one fails too, the previous version is started automatically"
    fi
    exit 0
fi

id=${prev##*/}
say "$n starts in a row failed: going back to the previous version (ostree/$id)"
# the order ROLLBACK.txt gives; each step leaves a partition the loader can still start
if [ -f "$esp/cmdline.txt" ]; then cp "$esp/cmdline.txt" "$esp/cmdline.txt.bak" || exit 0; fi
record "rolled-back $id" "ps5-rollback started the previous version (ostree/$id) after $n starts in a row ended in the emergency shell.
A version from v3.4.10 on finishes this by itself once it is running. An older one does not, and no update reaches
the loader until you do: sudo bootc rollback, delete path-override.txt, copy cmdline.txt.bak over cmdline.txt,
then sudo ps5-bootc-sync (the last step of ROLLBACK.txt)." || exit 0
printf 'bzImage=ostree/%s/vmlinuz\ninitrd.img=ostree/%s/initramfs.img\n' "$id" "$id" > "$esp/path-override.txt" || exit 0
cp "$prev/cmdline.txt" "$esp/cmdline.txt" || exit 0

# Straight into the previous deployment with kexec, so the console doesn't have to go through its menu and the
# loader again. Its files are copied off the boot partition first, which is then released. Where kexec isn't
# possible the console restarts instead, and the loader starts the previous deployment from path-override.txt.
stage=${PS5_KEXEC_DIR:-/run/ps5-rollback-boot}
staged=
if mkdir -p "$stage" 2>/dev/null && cp "$prev/vmlinuz" "$prev/initramfs.img" "$prev/cmdline.txt" "$stage/" 2>/dev/null; then staged=1; fi
cleanup
if [ -n "$staged" ]; then
    # /usr: where the loader put the PS5 Pro GPU firmware in this initramfs; the next one needs it appended too
    "${PS5_KEXEC:-/usr/bin/ps5-kexec-load}" "$stage/vmlinuz" "$stage/initramfs.img" "$stage/cmdline.txt" "${PS5_FWROOT:-/usr}"
fi
say "restarting: run the loader again and it starts the previous version"
reboot_now
