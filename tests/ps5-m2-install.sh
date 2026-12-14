#!/bin/bash
set -uo pipefail
S=$(cd "$(dirname "$0")/.." && pwd)/tools/ps5-m2-install.sh
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# shellcheck source=/dev/null
. "$S" --functions-only
set +e   # the script sets -e; this test checks failures itself
OLD=184d9bc7-1d63-4d97-b2b3-50240542dda1; NEW=0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0; OTHER=184d9bc7-1d63-4d97-b2b3-50240542dda2
LINE="root=UUID=$OLD rw boot=UUID=db95cf33-333b-4487-bdb7-ce5c9e0e9ae9 rootwait console=tty0 ostree=/ostree/boot.1/default/a1e0/0 quiet"

printf '%s\n# second line root=UUID=%s\n' "$LINE" "$OLD" > "$T/cmdline.txt"
cmdline_set_root "$T/cmdline.txt" "root=UUID=$NEW"
check "cmdline: root= replaced" "$(head -1 "$T/cmdline.txt")" "${LINE/root=UUID=$OLD/root=UUID=$NEW}"
check "cmdline: only the first line" "$(sed -n 2p "$T/cmdline.txt")" "# second line root=UUID=$OLD"

mkdir -p "$T/entries"
echo "options root=UUID=$OLD rw ostree=/ostree/boot.1/default/a/0" > "$T/entries/a.conf"
echo "options root=UUID=$OTHER rw ostree=/ostree/boot.1/default/b/0" > "$T/entries/b.conf"
bls_set_root "$T/entries" "$OLD" "$NEW"
check "BLS: the old root's entry" "$(cat "$T/entries/a.conf")" "options root=UUID=$NEW rw ostree=/ostree/boot.1/default/a/0"
check "BLS: another root's entry untouched" "$(cat "$T/entries/b.conf")" "options root=UUID=$OTHER rw ostree=/ostree/boot.1/default/b/0"

for d in d1 d2; do
    E="$T/sys/ostree/deploy/default/deploy/$d/etc"; mkdir -p "$E/systemd/system"
    echo "UUID=$OLD / ext4 defaults 0 1" > "$E/fstab"
    printf '[Mount]\nWhat=/dev/disk/by-uuid/%s\n' "$OLD" > "$E/systemd/system/sysroot.mount"
    echo "id=$OLD" > "$E/other.conf"
done
deploy_etc_set_root "$T/sys" "$OLD" "$NEW"
E2="$T/sys/ostree/deploy/default/deploy/d2/etc"
check "deployments: fstab" "$(cat "$E2/fstab")" "UUID=$NEW / ext4 defaults 0 1"
check "deployments: mount unit" "$(sed -n 2p "$E2/systemd/system/sysroot.mount")" "What=/dev/disk/by-uuid/$NEW"
check "deployments: other files untouched" "$(cat "$E2/other.conf")" "id=$OLD"

# The partition table copy (#114: two M.2 installs lost their table after an update), on disk images only. The
# fixture is the layout of a PS5 M.2 as block/partitions/efi.c reads it: protective MBR at sector 65536, primary GPT
# from 65537, one partition from 67584, backup GPT 34224 sectors before the end.
IMG=$T/m2.img; ESP=$T/esp; STATE=$T/state; mkdir -p "$ESP"
mkgpt() {   : GPT with the CRCs computed from the UEFI layout
    python3 -I - "$1" "${2:-65536}" "${3:-bazzite-bootc-m2}" "${4:-32}" <<'PY'
import struct, sys, uuid, zlib
path, base, name, count = sys.argv[1], int(sys.argv[2]), sys.argv[3], int(sys.argv[4])
es = count * 128 // 512
img = open(path, "r+b"); total = img.seek(0, 2) // 512
alt = total - 1 - 34224
ent = struct.pack("<16s16sQQQ72s", uuid.UUID("0fc63daf-8483-4772-8e79-3d69d8477de4").bytes_le, uuid.UUID("11111111-2222-3333-4444-555555555555").bytes_le, base + 2048, alt - 33, 0, name.encode("utf-16-le"))
ents = ent + bytes((count - 1) * 128); ecrc = zlib.crc32(ents)
def hdr(my, other, ent_lba):
    h = bytearray(struct.pack("<8sIIIIQQQQ16sQIII", b"EFI PART", 0x10000, 92, 0, 0, my, other, base + 2048, alt - es - 2, uuid.UUID("22222222-3333-4444-5555-666666666666").bytes_le, ent_lba, count, 128, ecrc))
    struct.pack_into("<I", h, 16, zlib.crc32(bytes(h)))
    return bytes(h).ljust(512, b"\0")
mbr = bytearray(512); mbr[446 + 4] = 0xEE; struct.pack_into("<II", mbr, 446 + 8, base + 1, 0xFFFFFFFF); mbr[510:512] = b"\x55\xaa"
for lba, data in ((base, bytes(mbr)), (base + 1, hdr(base + 1, alt, base + 2)), (base + 2, ents), (alt - es, ents), (alt, hdr(alt, base + 1, alt - es))):
    img.seek(lba * 512); img.write(data)
PY
}
wipe() { dd if=/dev/zero of="$IMG" bs=512 seek=65536 count=10 conv=notrunc status=none; }
sum() { sha256sum "$IMG" | cut -d' ' -f1; }
NVME=/dev/nvme0n1p1; export M2_SERIAL=50026B7686AABBCC
truncate -s 2G "$IMG"
# PS5 data under the table, as on the console: must come out of every step unchanged
dd if=/dev/urandom of="$IMG" bs=512 count=65536 conv=notrunc status=none
mkgpt "$IMG"
head=$(head -c $((65536 * 512)) "$IMG" | sha256sum)

save_table "$IMG" "$ESP" "$STATE"; check "save: succeeds on the shifted layout" "$?" "0"
check "save: primary on the boot partition" "$(cmp <(dd if="$IMG" bs=512 skip=65536 count=10 status=none) "$ESP/$TABLE" && echo same)" "same"
check "save: backup GPT too" "$(cmp <(dd if="$IMG" bs=512 skip=$((4194304 - 1 - 34224 - 8)) count=9 status=none) "$ESP/$BACKUP" && echo same)" "same"
check "save: on the system too" "$(cmp "$ESP/$TABLE" "$STATE/$TABLE" && echo same)" "same"
check "save: size and serial recorded" "$(tr '\n' ' ' < "$ESP/$META")" "sectors=4194304 serial=$M2_SERIAL first=65536 backup_header=$((4194304 - 1 - 34224)) "
check "save: note beside it" "$(grep -c -- '--restore-table' "$ESP/$NOTE")" "3"
before=$(stat -c '%i %Y' "$ESP"/*); save_table "$IMG" "$ESP" "$STATE"
check "save again, nothing changed: no file on the boot partition is rewritten" "$(stat -c '%i %Y' "$ESP"/*)" "$before"

keep=$(sha256sum "$ESP/$TABLE")
wipe; save_table "$IMG" "$ESP" "$STATE"; check "wiped table: save refuses" "$?" "1"
check "wiped table: the good copy stays" "$(sha256sum "$ESP/$TABLE")" "$keep"
mkgpt "$IMG"; printf 'X' | dd of="$IMG" bs=1 seek=$((65537 * 512 + 40)) conv=notrunc status=none   # header CRC no longer holds
save_table "$IMG" "$ESP" "$STATE"; check "damaged header: save refuses" "$?" "1"
check "damaged header: the good copy stays" "$(sha256sum "$ESP/$TABLE")" "$keep"
mkgpt "$IMG"; printf 'X' | dd of="$IMG" bs=1 seek=$((65538 * 512 + 9)) conv=notrunc status=none  # entries CRC no longer holds
save_table "$IMG" "$ESP" "$STATE"; check "damaged entries: save refuses" "$?" "1"
mkgpt "$IMG"
# an ordinary table at sector 0, what this kernel does not read on an M.2
truncate -s 2G "$T/plain.img"; mkgpt "$T/plain.img" 0
save_table "$T/plain.img" "$T/plainesp"; check "ordinary table at sector 0: not saved, the kernel doesn't read it there" "$?" "1"

check "steps: say how, and that nothing is written by them" "$(restore_steps "$IMG" "$ESP" "$STATE" | grep -c 'ps5-m2-install --restore-table')" "1"
check "no copy: says so, tells not to erase" "$(restore_steps "$IMG" "$T/none" | grep -c 'No usable copy')" "1"
check "no drive: no restore advice" "$(restore_steps "$T/missing.img" "$ESP" | grep -c 'restore-table')" "0"

before=$(sum)
echo yes | restore_table "$IMG" "$ESP" >/dev/null; check "intact table: nothing to restore" "$(sum)" "$before"
wipe; dd if=/dev/zero of="$IMG" bs=512 seek=$((4194304 - 1 - 34224 - 8)) count=9 conv=notrunc status=none
check "lost table and backup: both gone" "$(gpt_check primary <(read_sectors "$IMG" 65536 34) 2>&1 | wc -l)" "0"
lost=$(sum)
echo no | restore_table "$IMG" "$ESP" >/dev/null; check "restore: anything but yes writes nothing" "$(sum)" "$lost"
M2_SERIAL=OTHER bash -c '. "$0" --functions-only; set +e; echo yes | restore_table "$1" "$2"' "$S" "$IMG" "$ESP" >/dev/null; check "restore: a drive with another serial writes nothing" "$(sum)" "$lost"
truncate -s 3G "$IMG"; echo yes | restore_table "$IMG" "$ESP" >/dev/null; check "restore: a drive of another size writes nothing" "$(sum)" "$(sum)"
truncate -s 2G "$IMG"
out=$(echo yes | M2_STATE=$T/s2 restore_table "$IMG" "$ESP")
check "restore: reports done" "$(grep -c '^Restored' <<< "$out")" "1"
check "restore: primary back, byte for byte" "$(cmp <(dd if="$IMG" bs=512 skip=65536 count=10 status=none) "$ESP/$TABLE" && echo same)" "same"
check "restore: backup back, byte for byte" "$(cmp <(dd if="$IMG" bs=512 skip=$((4194304 - 1 - 34224 - 8)) count=9 status=none) "$ESP/$BACKUP" && echo same)" "same"
check "restore: the PS5's own first 65536 sectors untouched" "$(head -c $((65536 * 512)) "$IMG" | sha256sum)" "$head"
check "restore: what was there is saved first" "$(ls "$T"/s2/before-restore-*/ | tr '\n' ' ')" "backup.bin primary.bin "
check "restore: the table the kernel reads is valid again" "$(gpt_check primary <(read_sectors "$IMG" 65536 34))" "$((4194304 - 1 - 34224)) 8"
dd if=/dev/urandom of="$IMG" bs=512 seek=65536 count=10 conv=notrunc status=none   # garbage where the table was
echo yes | M2_STATE=$T/s3 restore_table "$IMG" "$ESP" >/dev/null; check "restore: over a damaged table" "$(cmp <(dd if="$IMG" bs=512 skip=65536 count=10 status=none) "$ESP/$TABLE" && echo same)" "same"
mkgpt "$IMG" 65536 other-name   # a valid table that is not the saved one
other=$(sum); echo yes | M2_STATE=$T/s4 restore_table "$IMG" "$ESP" >/dev/null; check "restore: a valid table that differs is never replaced" "$(sum)" "$other"

mkgpt "$IMG" 65536 bazzite-bootc-m2 128   # the usual 128 entries: 32 sectors, not 8
rm -rf "$T/esp128"; save_table "$IMG" "$T/esp128"; check "128 entries: saved whole, primary 34 sectors" "$(wc -c < "$T/esp128/$TABLE") $(wc -c < "$T/esp128/$BACKUP")" "17408 16896"

# The M.2 in a PC, table gone: the copy is read out of the filesystem at its known start, read-only, unmounted.
FS=$T/fs; mkdir -p "$FS/ostree/deploy/default/var/lib/ps5-m2"; cp "$ESP"/ps5-m2-gpt* "$FS/ostree/deploy/default/var/lib/ps5-m2/"
mkgpt "$IMG"; mke2fs -q -t ext4 -F -L bazzite-bootc-m2 -d "$FS" -E offset=$((67584 * 512)) "$IMG" 400M
wipe; dd if=/dev/zero of="$IMG" bs=512 seek=$((4194304 - 1 - 34224 - 8)) count=9 conv=notrunc status=none
lost=$(sum); out=$(fetch_copy "$IMG" "$T/fetched"); check "fetch: reads the copy out of the drive" "$?:$(grep -c '^Copy read' <<< "$out")" "0:1"
check "fetch: leaves the drive as it was" "$(sum)" "$lost"
check "fetch: the fetched table is the saved one" "$(cmp "$T/fetched/$TABLE" "$ESP/$TABLE" && echo same)" "same"
echo yes | M2_STATE=$T/s5 restore_table "$IMG" "$T/fetched" > /dev/null
check "fetch, then restore: the table the kernel reads is back" "$(gpt_check primary <(read_sectors "$IMG" 65536 34) | cut -d' ' -f2)" "8"
dd if=/dev/zero of="$IMG" bs=512 seek=67584 count=64 conv=notrunc status=none   # the filesystem's own start is gone too
fetch_copy "$IMG" "$T/fetched2" > /dev/null; check "fetch: no filesystem there, nothing fetched" "$?" "1"

mke2fs -q -t ext4 -L bazzite-bootc-m2 "$T/ours.img" 16M; mke2fs -q -t ext4 -L data "$T/other.img" 16M
m2_is_ours "$T/ours.img"; check "label: ours is saved" "$?" "0"
m2_is_ours "$T/other.img"; check "label: another drive's partition is not" "$?" "1"

# The copy with SELinux on (srandmaude, v3.4.9): rsync -X can't take the label off the copy of a file that has none
# here, and ended in exit code 23 before the boot files were updated.
B=$T/bin; mkdir -p "$B" "$T/csrc" "$T/cdst"
fake_rsync() {   # <exit code> <stderr line>...
    local rc=$1 l; shift
    { echo '#!/bin/bash'; for l in "$@"; do printf 'echo %q >&2\n' "$l"; done; echo "exit $rc"; } > "$B/rsync"; chmod +x "$B/rsync"
}
copy() { PATH="$B:$PATH" copy_root "$T/csrc" "$T/cdst" 2>&1; }
NOLABEL='rsync_xal_set: fremovexattr("/mnt/ps5-m2-dst/ostree/repo/objects/00/aa.file","security.selinux") failed: Permission denied (13)'
OLDFORM='rsync: [receiver] rsync_xal_set: lremovexattr("/mnt/ps5-m2-dst/etc/x","security.selinux") failed: Permission denied (13)'
END23='rsync error: some files/attrs were not transferred (see previous errors) (code 23) at main.c(1338) [sender=3.5.2]'
IOERR='rsync: [sender] read errors mapping "/mnt/ps5-m2-src/var/x": Input/output error (5)'
KEEP="files without an SELinux label keep the one the M.2's filesystem gave them."
fake_rsync 0; out=$(copy); check "copy: a clean rsync" "$?:$out" "0:"
fake_rsync 23 "$NOLABEL" "$OLDFORM" "$END23"; out=$(copy)
check "copy: only labels that can't be taken off: complete" "$?:$out" "0:2 $KEEP"
fake_rsync 23 "$NOLABEL" "$IOERR" "$END23"; out=$(copy)
check "copy: another error among them stops, and is shown" "$?:$out" "23:$IOERR
$END23
STOP: the copy to the M.2 failed (rsync exit code 23)"
fake_rsync 23 "$END23"; out=$(copy)
check "copy: exit code 23 without a label message stops" "$?:$(echo "$out" | tail -1)" "23:STOP: the copy to the M.2 failed (rsync exit code 23)"
fake_rsync 12 "$NOLABEL"; out=$(copy)
check "copy: another exit code stops" "$?:$out" "12:STOP: the copy to the M.2 failed (rsync exit code 12)"
fake_rsync 23 "$NOLABEL" 'rsync_xal_set: fremovexattr("/mnt/ps5-m2-dst/a","user.comment") failed: Permission denied (13)' "$END23"; out=$(copy)
check "copy: another attribute that can't be removed stops" "$?" "23"

if [ "$EUID" -ne 0 ]; then
    out=$(bash "$S" 2>&1); rc=$?
    check "without root: refuses" "$rc:$out" "1:Run with sudo"
fi
mkdir -p "$T/lk/b" "$T/lk/s/ostree/boot.1.1" "$T/lk/s/ostree/boot.0.1"; ln -s loader.1 "$T/lk/b/loader"
ln -s boot.1.1 "$T/lk/s/ostree/boot.1"
check "--boot: ostree's link for /boot's version" "$(boot_version_linked "$T/lk/b" "$T/lk/s" && echo yes)" "yes"
ln -sfn boot.0.1 "$T/lk/s/ostree/boot.1"
check "--boot: a link to the other version's folder stops" "$(boot_version_linked "$T/lk/b" "$T/lk/s" || echo stop)" "stop"
ln -sfn boot.1.1 "$T/lk/s/ostree/boot.1"; rmdir "$T/lk/s/ostree/boot.1.1"
check "--boot: a dangling link stops" "$(boot_version_linked "$T/lk/b" "$T/lk/s" || echo stop)" "stop"

exit $fail
