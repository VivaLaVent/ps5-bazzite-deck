#!/usr/bin/env bash
set -uo pipefail
ROLL=$(cd "$(dirname "$0")/.." && pwd)/image/features/boot/files/usr/lib/dracut/modules.d/90ps5-rollback/ps5-rollback.sh
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT; E=$D/esp
A=aaaaaaaaaaaa; O=bbbbbbbbbbbb
# stands in for ps5-kexec-load: notes what it was given and fails, as on a console where kexec isn't possible
KX=$D/kexec; printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "%s/kexec-args"\nexit 1\n' "$D" > "$KX"; chmod +x "$KX"

mk() { rm -rf "$E" "$D/rebooted" "$D/kexec-args" "$D/stage"; mkdir -p "$E" "$D/run"; echo bzImage > "$E/bzImage"; echo init > "$E/initrd.img"
    echo "root=UUID=r rw new mine=1" > "$E/cmdline.txt"; echo cmdline > "$D/cmdline"; }
prev() { mkdir -p "$E/ostree/$1"; echo "k$1" > "$E/ostree/$1/vmlinuz"; echo "i$1" > "$E/ostree/$1/initramfs.img"
    echo "root=UUID=r rw $1" > "$E/ostree/$1/cmdline.txt"; }
# one failed start: the emergency hook runs once
fail_start() { rm -f "$D/run/ps5-rollback.ran"
    PS5_ESP=$E PS5_RUN=$D/run PS5_CMDLINE=$D/cmdline PS5_LOG=$D/log PS5_REBOOT="touch $D/rebooted" PS5_KEXEC=$KX \
        PS5_KEXEC_DIR=$D/stage sh "$ROLL" > "$D/out" 2>&1; }
again() { PS5_ESP=$E PS5_RUN=$D/run PS5_CMDLINE=$D/cmdline PS5_LOG=$D/log PS5_REBOOT="touch $D/rebooted" PS5_KEXEC=$KX \
        PS5_KEXEC_DIR=$D/stage sh "$ROLL" > "$D/out" 2>&1; }
state() { head -n1 "$E/ps5-auto-rollback.txt" 2>/dev/null || echo none; }
override() { [ -e "$E/path-override.txt" ] && tr '\n' ' ' < "$E/path-override.txt" || echo none; }
has() { [ -e "$1" ] && echo yes || echo no; }
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
WANT="bzImage=ostree/$O/vmlinuz initrd.img=ostree/$O/initramfs.img "

mk; prev $O; fail_start
check "first failed start: recorded, nothing else" "$(state) $(override) $(has "$D/rebooted") $(has "$D/kexec-args")" "failed 1 none no no"
check "first failed start: says what happens next" "$(grep -c 'started automatically' "$D/out")" 1
check "first failed start: cmdline.txt untouched" "$(cat "$E/cmdline.txt")" "root=UUID=r rw new mine=1"
again
check "the same start landing in the shell again doesn't count twice" "$(state)" "failed 1"

fail_start
check "second failed start in a row: rolled back" "$(state)" "rolled-back $O"
check "path-override.txt as ROLLBACK.txt gives it" "$(override)" "$WANT"
check "cmdline.txt is the previous deployment's" "$(cat "$E/cmdline.txt")" "root=UUID=r rw $O"
check "the default's cmdline.txt kept, with the user's option" "$(cat "$E/cmdline.txt.bak")" "root=UUID=r rw new mine=1"
check "kexec gets the staged copy and the firmware root" "$(tr '\n' ' ' < "$D/kexec-args")" "$D/stage/vmlinuz $D/stage/initramfs.img $D/stage/cmdline.txt /usr "
check "the staged kernel is the previous deployment's" "$(cat "$D/stage/vmlinuz") $(cat "$D/stage/cmdline.txt")" "k$O root=UUID=r rw $O"
check "kexec not possible: the console restarts for the loader" "$(has "$D/rebooted")" yes

rm -f "$D/rebooted" "$D/kexec-args"; fail_start
check "the previous deployment fails too: rollback undone" "$(state) $(override)" "gave-up none"
check "the default's cmdline.txt is back" "$(cat "$E/cmdline.txt") $(has "$E/cmdline.txt.bak")" "root=UUID=r rw new mine=1 no"
check "no restart, no kexec: the shell is what's left" "$(has "$D/rebooted") $(has "$D/kexec-args")" "no no"
fail_start; fail_start
check "after giving up nothing more is tried" "$(state) $(override) $(has "$D/rebooted")" "gave-up none no"

mk; fail_start; fail_start; fail_start
check "no previous deployment: counted, never rolled back" "$(state) $(override) $(has "$D/rebooted")" "failed 3 none no"
mk; prev $O; prev $A; fail_start; fail_start
check "two previous deployments: no guessing" "$(state) $(override)" "failed 2 none"
mk; prev $O; rm "$E/ostree/$O/initramfs.img"; fail_start; fail_start
check "an incomplete copy is not a target" "$(state) $(override)" "failed 2 none"
mk; prev $O; mkdir "$E/ostree/.$A"; cp "$E/ostree/$O"/* "$E/ostree/.$A/"; fail_start; fail_start
check "a copy ps5-bootc-sync was still writing is ignored" "$(state)" "rolled-back $O"

mk; prev $O; touch "$E/path-override.txt"; fail_start; fail_start
check "a manual rollback is left alone" "$(state) $(cat "$E/cmdline.txt")" "none root=UUID=r rw new mine=1"
mk; prev $O; echo "cmdline rd.break" > "$D/cmdline"; fail_start; fail_start
check "rd.break is not a failed start" "$(state)" none
mk; prev $O; rm "$E/cmdline.txt"; fail_start
check "a partition without cmdline.txt is not the loader's" "$(state)" none
mk; prev $O; PS5_ROLLBACK_THRESHOLD=1 fail_start
check "threshold 1: at the first failed start" "$(state)" "rolled-back $O"
mk; prev $O; echo garbage > "$E/ps5-auto-rollback.txt"; fail_start
check "an unreadable record counts from one" "$(state)" "failed 1"
mk; prev $O; fail_start; fail_start
check "the record says what an older version leaves to do" "$(grep -c 'sudo bootc rollback, delete path-override.txt' "$E/ps5-auto-rollback.txt")" 1
rm "$E/path-override.txt"; mv "$E/cmdline.txt.bak" "$E/cmdline.txt"; fail_start
check "a rollback finished by hand, record left behind: counts from one" "$(state) $(override) $(cat "$E/cmdline.txt")" "failed 1 none root=UUID=r rw new mine=1"
fail_start
check "and the next failed start rolls back again" "$(state) $(override)" "rolled-back $O $WANT"
mk; prev $O; chmod a-w "$E"
if [ "$(id -u)" = 0 ]; then chmod -R a+rX "$D"; chmod a+w "$D/run"; rm -f "$D/run/ps5-rollback.ran"
    PS5_ESP=$E PS5_RUN=$D/run PS5_CMDLINE=$D/cmdline PS5_LOG=/dev/null setpriv --reuid 65534 --regid 65534 --clear-groups sh "$ROLL" >/dev/null 2>&1; rc=$?
else fail_start; rc=$?; fi
chmod u+w "$E"
check "a partition it can't write to: exits 0, nothing changed" "$rc $(state) $(override)" "0 none none"
exit $fail
