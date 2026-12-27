#!/bin/bash
# Moves the running PS5 Bazzite Deck system onto the M.2; the USB drive keeps the boot partition
# (and on bootc /boot), which the loader always starts from. A new M.2 gets its Linux partition with --prepare first.
set -euo pipefail
NVME=${NVME:-/dev/nvme0n1p1}
SRC=/mnt/ps5-m2-src DST=/mnt/ps5-m2-dst

bls_set_root() {   # <entries dir> <old uuid> <new uuid>
    sed -i "s/\broot=UUID=$2\b/root=UUID=$3/" "$1"/*.conf
}
deploy_etc_set_root() {   # <sysroot> <old uuid> <new uuid>: fstab and mount units of every deployment
    grep -rlZ --include=fstab --include='*.mount' "$2" "$1"/ostree/deploy/*/deploy/*/etc 2>/dev/null |
        xargs -0r sed -i "s/$2/$3/g"
}
cmdline_set_root() {   # <cmdline.txt> <root=...>
    sed -i "1s/\broot=[^ ]*/$2/" "$1"
}

# The M.2's partition table, kept where losing the drive's table doesn't take the copy along (#114): on the boot
# partition (the USB drive) and on the system. The PS5 keeps its own data in the first 65536 sectors of the M.2, so
# the kernel (block/partitions/efi.c) reads the protective MBR from sector 65536 and the primary GPT from 65537 on,
# and the backup GPT from the sector the primary names; sfdisk, which reads sector 0, sees no table. The copies are
# those sectors, raw, checked with the GPT's own CRC32s. Writing them back is only ever done by --restore-table,
# which the user starts and confirms, and a first table by --prepare, the same way: nothing here writes one by itself.
TABLE=ps5-m2-gpt.bin; BACKUP=ps5-m2-gpt-backup.bin; META=ps5-m2-gpt.meta
NOTE=M2-RECOVERY.txt
M2_STATE=${M2_STATE:-/var/lib/ps5-m2}
LABEL=bazzite-bootc-m2
NVME_DISK=${NVME_DISK:-${NVME%p[0-9]*}}
FIRST_LBA=65536     # the PS5's own data is below this; no write may start under it
READ_SECTORS=34     # more than any table needs: protective MBR, header and up to 128 entries

m2_is_ours() {   # <partition>: the filesystem this script made, not some other drive's first partition
    [ "$(blkid -s LABEL -o value "$1" 2>/dev/null)" = "$LABEL" ]
}
disk_sectors() { if [ -b "$1" ]; then blockdev --getsz "$1"; else echo $(( $(stat -c %s "$1") / 512 )); fi; }
disk_serial() { if [ -n "${M2_SERIAL+x}" ]; then echo "$M2_SERIAL"; else lsblk -dno SERIAL "$1" 2>/dev/null | tr -d ' '; fi; }
read_sectors() { dd if="$1" bs=512 skip="$2" count="$3" status=none; }   # <disk> <first> <count>
gpt_check() {   # primary <file> | backup <file> <header sector> <entry sectors>; a good primary prints both of those
    python3 -I - "$@" <<'PY'
import struct, sys, zlib
kind, path = sys.argv[1], sys.argv[2]
first = 65536
d = open(path, "rb").read()
def header(h, my):
    if h[:8] != b"EFI PART" or len(h) < 92: return None
    size, crc = struct.unpack_from("<II", h, 12)
    if not 92 <= size <= 512 or zlib.crc32(h[:16] + b"\0\0\0\0" + h[20:size]) != crc: return None
    mine, alt, _, _, _, ents, n, esz, ecrc = struct.unpack_from("<QQQQ16sQIII", h, 24)
    if mine != my or esz != 128 or not 0 < n <= 128: return None
    return alt, ents, n, esz, ecrc
esect = lambda n: -(-n * 128 // 512)
if kind == "primary":
    if len(d) < 1024 or d[510:512] != b"\x55\xaa": sys.exit(1)
    r = header(d[512:1024], first + 1)
    if r is None or r[1] != first + 2: sys.exit(1)
    alt, ents, n, esz, ecrc = r
    e = d[1024:1024 + n * esz]
    if len(e) != n * esz or zlib.crc32(e) != ecrc or not any(e): sys.exit(1)
    print(alt, esect(n))
else:
    alt, es = int(sys.argv[3]), int(sys.argv[4])
    if len(d) != (es + 1) * 512: sys.exit(1)
    r = header(d[es * 512:], alt)
    if r is None or r[0] != first + 1 or r[1] != alt - es or esect(r[2]) != es: sys.exit(1)
    if zlib.crc32(d[:r[2] * r[3]]) != r[4]: sys.exit(1)
PY
}
save_table() {   # <disk> <dir>...: refuses a drive without a good table there, so a damaged one never replaces a good copy
    local disk=$1 d t b alt es n meta; shift
    t=$(mktemp) b=$(mktemp) || return 1
    read_sectors "$disk" "$FIRST_LBA" "$READ_SECTORS" > "$t"
    read -r alt es < <(gpt_check primary "$t") && [ -n "${es-}" ] || { rm -f "$t" "$b"; return 1; }
    n=$(disk_sectors "$disk")
    [ "$alt" -ge $((FIRST_LBA + 2 + es)) ] && [ "$alt" -lt "$n" ] || { rm -f "$t" "$b"; return 1; }
    head -c $(((2 + es) * 512)) "$t" > "$t.cut" && mv "$t.cut" "$t"
    read_sectors "$disk" $((alt - es)) $((es + 1)) > "$b"
    gpt_check backup "$b" "$alt" "$es" || { echo "the backup GPT at sector $alt is damaged: only the primary is saved" >&2; : > "$b"; }
    meta="sectors=$n
serial=$(disk_serial "$disk")
first=$FIRST_LBA
backup_header=$alt"
    for d in "$@"; do
        mkdir -p "$d" 2>/dev/null || continue
        keep "$t" "$d/$TABLE"; [ ! -s "$b" ] || keep "$b" "$d/$BACKUP"
        [ "$(cat "$d/$META" 2>/dev/null)" = "$meta" ] || printf '%s\n' "$meta" > "$d/$META"
        # only when it changed: this runs at every start, and the boot partition is better left unwritten
        restore_steps "$disk" "$d" > "$t.note" && { cmp -s "$t.note" "$d/$NOTE" ||
            { cp "$t.note" "$d/$NOTE.new" && mv -f "$d/$NOTE.new" "$d/$NOTE"; }; }
    done
    rm -f "$t" "$b" "$t.note"
}
keep() {   # <new> <dest>: replaces dest when it differs, keeping the one before as .prev
    ! { [ -f "$2" ] && cmp -s "$1" "$2"; } || return 0
    [ ! -f "$2" ] || cp -f "$2" "$2.prev"
    cp "$1" "$2.new" && mv -f "$2.new" "$2"
}
meta_get() { sed -n "s/^$2=//p" "$1" | head -1; }
saved_copy() {   # <dir>...: the first folder holding a table copy that still passes its checks
    local d
    for d in "$@"; do
        [ -f "$d/$TABLE" ] && [ -f "$d/$META" ] && gpt_check primary "$d/$TABLE" > /dev/null 2>&1 && { echo "$d"; return 0; }
    done
    return 1
}
restore_table() {   # <disk> <dir>...: after every check and a typed yes, writes back what is missing or damaged
    local disk=$1 d cur alt es n pending='' before ans w src at cnt len; shift
    [ -b "$disk" ] || [ -f "$disk" ] || { echo "STOP: $disk not found"; return 1; }
    d=$(saved_copy "$@") || { echo "STOP: no saved copy of the partition table passes its checks in: $*"; return 1; }
    alt=$(meta_get "$d/$META" backup_header); n=$(disk_sectors "$disk")
    read -r _ es < <(gpt_check primary "$d/$TABLE")
    [ "$(meta_get "$d/$META" first)" = "$FIRST_LBA" ] || { echo "STOP: the copy is for another layout"; return 1; }
    [ "$n" = "$(meta_get "$d/$META" sectors)" ] || { echo "STOP: $disk has $n sectors, the drive the copy was made from had $(meta_get "$d/$META" sectors)"; return 1; }
    [ "$(disk_serial "$disk")" = "$(meta_get "$d/$META" serial)" ] || { echo "STOP: $disk has serial '$(disk_serial "$disk")', the copy's drive had '$(meta_get "$d/$META" serial)'"; return 1; }
    if [ -b "$disk" ] && [ -n "$(lsblk -rno MOUNTPOINTS "$disk" 2>/dev/null | tr -d '\n ')" ]; then
        echo "STOP: something on $disk is mounted; the install must not be running from it"; return 1
    fi
    cur=$(mktemp); read_sectors "$disk" "$FIRST_LBA" "$READ_SECTORS" > "$cur"
    len=$(stat -c %s "$d/$TABLE")
    if gpt_check primary "$cur" > /dev/null 2>&1; then
        if cmp -s -n "$len" "$cur" "$d/$TABLE"; then echo "The primary table on $disk is the saved one already."
        else echo "STOP: $disk has a valid table that differs from the copy; this only replaces a missing or damaged one"; rm -f "$cur"; return 1; fi
    else pending=primary; fi
    if [ -f "$d/$BACKUP" ]; then
        read_sectors "$disk" $((alt - es)) $((es + 1)) > "$cur"
        gpt_check backup "$cur" "$alt" "$es" > /dev/null 2>&1 || pending="$pending backup"
    fi
    rm -f "$cur"
    [ -n "${pending# }" ] || { echo "Nothing to restore."; return 0; }
    echo "Will write ${pending# } of the saved table to $disk ($n sectors, serial '$(disk_serial "$disk")'):"
    echo "  primary: sectors $FIRST_LBA-$((FIRST_LBA + 1 + es))   backup: sectors $((alt - es))-$alt"
    echo "The PS5's own first $FIRST_LBA sectors and the partition's files are not touched. What is there now is saved first."
    read -rp "Type yes to continue: " ans; [ "$ans" = yes ] || { echo "Nothing written."; return 1; }
    before=$M2_STATE/before-restore-$(date +%Y%m%d-%H%M%S); mkdir -p "$before" || { echo "STOP: can't save what is there now"; return 1; }
    read_sectors "$disk" "$FIRST_LBA" $((2 + es)) > "$before/primary.bin"
    read_sectors "$disk" $((alt - es)) $((es + 1)) > "$before/backup.bin"
    for w in $pending; do
        if [ "$w" = primary ]; then src=$d/$TABLE at=$FIRST_LBA; else src=$d/$BACKUP at=$((alt - es)); fi
        cnt=$(( $(stat -c %s "$src") / 512 ))
        [ "$at" -ge "$FIRST_LBA" ] && [ $((at + cnt)) -le "$n" ] || { echo "STOP: $w would be written outside the allowed sectors"; return 1; }
        dd if="$src" of="$disk" bs=512 seek="$at" count="$cnt" conv=notrunc status=none &&
            [ "$(read_sectors "$disk" "$at" "$cnt" | cksum)" = "$(cksum < "$src")" ] || { echo "STOP: writing the $w failed; the old sectors are in $before"; return 1; }
    done
    sync; [ ! -b "$disk" ] || blockdev --rereadpt "$disk" 2>/dev/null || true
    echo "Restored. The sectors that were there are in $before. Next: sudo blkid ${NVME:-$disk}, then power off and start with the loader."
}
PART_LBA=67584   # the partition's first sector on a PS5 M.2: 2048 after the table
END_SECTORS=34224   # the PS5's own data at the end of the drive; the backup GPT's header is the last sector before it
gpt_make() {   # <disk sectors> <primary file> <backup file>: the table m2_init (ps5-linux-tools) writes, byte for byte
    python3 -I - "$@" "$FIRST_LBA" "$PART_LBA" "$END_SECTORS" <<'PY'
import struct, sys, uuid, zlib
total, base, start, tail = (int(sys.argv[i]) for i in (1, 4, 5, 6))
count, es = 32, 8                       # entries, and the sectors they take
alt = total - 1 - tail
first, last = base + 2 + es, alt - es - 1
end = (last + 1) // 2048 * 2048 - 1
if end - start < 2048: sys.exit("the drive is too small")
# m2_init's fixed ids: a drive prepared here is the same as one prepared there
part = struct.pack("<16s16sQQQ72s", uuid.UUID("0fc63daf-8483-4772-8e79-3d69d8477de4").bytes_le, b"\x41" * 16, start, end, 0, b"")
entries = part.ljust(count * 128, b"\0")
def header(my, other, at):
    h = struct.pack("<8sIIIIQQQQ16sQIII", b"EFI PART", 0x10000, 92, 0, 0, my, other, first, last, b"\x42" * 16, at, count, 128, zlib.crc32(entries))
    return (h[:16] + struct.pack("<I", zlib.crc32(h)) + h[20:]).ljust(512, b"\0")
mbr = bytearray(512)
mbr[450] = 0xEE
struct.pack_into("<II", mbr, 454, base + 1, min(alt - base, 0xFFFFFFFF))
mbr[510:] = b"\x55\xaa"
open(sys.argv[2], "wb").write(mbr + header(base + 1, alt, base + 2) + entries)
open(sys.argv[3], "wb").write(entries + header(alt, base + 1, alt - es))
PY
}
nothing_at() { local rc=0; blkid -p -O "$2" "$1" > /dev/null 2>&1 || rc=$?; [ "$rc" = 2 ]; }   # <disk> <byte>: blkid's "found nothing"
prepare_disk() {   # <disk> <dir>...: gives a drive that never had one its Linux partition; refuses everything else
    local disk=$1 d n t alt es at cnt ans before w; shift
    [ -b "$disk" ] || [ -f "$disk" ] || { echo "STOP: $disk not found: is the M.2 drive in its slot?"; return 1; }
    n=$(disk_sectors "$disk")
    if [ -b "$disk" ]; then
        [ "$(blockdev --getss "$disk")" = 512 ] || { echo "STOP: $disk doesn't use sectors of 512 bytes"; return 1; }
        [ -z "$(lsblk -rno MOUNTPOINTS "$disk" 2>/dev/null | tr -d '\n ')" ] || { echo "STOP: something on $disk is mounted"; return 1; }
    fi
    t=$(mktemp -d) || return 1
    gpt_make "$n" "$t/primary" "$t/backup" 2> "$t/err" || { echo "STOP: $(tail -1 "$t/err")"; rm -rf "$t"; return 1; }
    # the same check that guards the saved copies, on what is about to be written
    read -r alt es < <(gpt_check primary "$t/primary") && gpt_check backup "$t/backup" "$alt" "$es" ||
        { echo "STOP: the new table doesn't pass its own check"; rm -rf "$t"; return 1; }
    read_sectors "$disk" "$FIRST_LBA" "$READ_SECTORS" > "$t/now"
    read_sectors "$disk" $((alt - es)) $((es + 1)) > "$t/now-backup"
    if gpt_check primary "$t/now" > /dev/null 2>&1; then
        echo "$disk has its Linux partition already. Next: sudo ps5-m2-install"; rm -rf "$t"; return 1
    fi
    # an install that lost its table (#114) looks empty to every other tool: a new table would be the end of it
    w=
    if gpt_check backup "$t/now-backup" "$alt" "$es" > /dev/null 2>&1; then w="has the backup of a Linux partition table"
    elif ! nothing_at "$disk" $((PART_LBA * 512)); then w="has a filesystem where the Linux partition starts"
    elif d=$(saved_copy "$@") && [ "$(meta_get "$d/$META" serial)" = "$(disk_serial "$disk")" ]; then w="had an install before: its partition table is saved in $d"
    fi
    if [ -n "$w" ]; then
        echo "STOP: $disk $w"
        echo "Its files may still be there. To bring the install back: sudo ps5-m2-install --restore-steps"
        echo "or https://github.com/VivaLaVent/ps5-bazzite-deck/blob/main/docs/m2-recovery.md"
        rm -rf "$t"; return 1
    fi
    # a drive formatted by the PS5 shows nothing here; one from a PC does, and its files reach into the new partition
    nothing_at "$disk" 0 || { echo "STOP: $disk has a partition table or files from a PC. Format it in the PS5 system first:"
        echo "Settings, Storage, M.2 SSD Storage. Everything on it is erased then."; rm -rf "$t"; return 1; }
    echo "Adds a Linux partition of $(( (alt - PART_LBA) / 2097152 )) GiB to $disk:"
    [ ! -b "$disk" ] || lsblk -dno MODEL,SIZE,SERIAL "$disk"
    echo "PS5 games on this drive are lost: move them to the console storage first. The PS5 system can't use the drive"
    echo "for games while Linux is on it. The PS5's own first $FIRST_LBA and last $END_SECTORS sectors are not touched."
    read -rp "Type yes to continue: " ans; [ "$ans" = yes ] || { echo "Nothing written."; rm -rf "$t"; return 1; }
    before=$M2_STATE/before-prepare-$(date +%Y%m%d-%H%M%S)
    mkdir -p "$before" && head -c $(((2 + es) * 512)) "$t/now" > "$before/primary.bin" && cp "$t/now-backup" "$before/backup.bin" ||
        { echo "STOP: can't save what is there now"; rm -rf "$t"; return 1; }
    # the primary last: until it is there, the kernel sees no table at all
    for w in backup primary; do
        if [ "$w" = primary ]; then at=$FIRST_LBA; else at=$((alt - es)); fi
        cnt=$(( $(stat -c %s "$t/$w") / 512 ))
        [ "$at" -ge "$FIRST_LBA" ] && [ $((at + cnt)) -le $((n - END_SECTORS)) ] || { echo "STOP: $w would be written outside the allowed sectors"; return 1; }
        dd if="$t/$w" of="$disk" bs=512 seek="$at" count="$cnt" conv=notrunc,fsync status=none &&
            [ "$(read_sectors "$disk" "$at" "$cnt" | cksum)" = "$(cksum < "$t/$w")" ] || { echo "STOP: writing the $w failed; the old sectors are in $before"; return 1; }
    done
    rm -rf "$t"
    [ ! -b "$disk" ] || { blockdev --rereadpt "$disk" 2>/dev/null || true; udevadm settle -t 10 2>/dev/null || true; }
    if [ -f "$disk" ] || [ -b "${disk}p1" ]; then echo "Done. Next: sudo ps5-m2-install"
    else echo "Done, but ${disk}p1 isn't there yet: power off, start with the loader, then sudo ps5-m2-install"; fi
}
fetch_copy() {   # <disk> <dest>: reads the saved copy out of the system on the drive, mounting nothing and writing nothing to it
    local disk=$1 dest=$2 src off=$((PART_LBA * 512)) name f
    [ "$(blkid -p -O "$off" -s LABEL -o value "$disk" 2>/dev/null)" = "$LABEL" ] ||
        { echo "STOP: no filesystem labelled $LABEL at sector $PART_LBA of $disk"; return 1; }
    src="$disk?offset=$off"
    mkdir -p "$dest" || return 1
    for name in $(debugfs -R 'ls -p /ostree/deploy' "$src" 2>/dev/null | cut -d/ -f6); do
        [ "$name" != . ] && [ "$name" != .. ] && [ -n "$name" ] || continue
        for f in "$TABLE" "$BACKUP" "$META"; do
            debugfs -R "dump /ostree/deploy/$name/var/lib/ps5-m2/$f $dest/$f" "$src" > /dev/null 2>&1 || true
            [ -s "$dest/$f" ] || rm -f "$dest/$f"
        done
        saved_copy "$dest" > /dev/null && { echo "Copy read from the drive into $dest"; return 0; }
    done
    echo "STOP: no saved copy of the table on $disk (the system there never saved one, or the filesystem is damaged)"; return 1
}
restore_steps() {   # <disk> <dir>...: prints what to do when the M.2 install is not found; writes nothing to any drive
    local disk=$1 d; shift
    echo "The M.2 install was not found ($NVME)."
    if [ ! -b "$disk" ] && [ ! -f "$disk" ]; then
        echo "The system doesn't see the drive $disk either: restoring a partition table can't help. Power off, check that the"
        echo "M.2 drive sits firmly in its slot, and start again."
        return 0
    fi
    if ! d=$(saved_copy "$@"); then
        echo "No usable copy of its partition table was saved, so there is nothing to restore it from. If the M.2 had an install,"
        echo "don't run m2_init or ps5-m2-install: both erase the partition. Ask for help with the drive's files first (the PS5 Bazzite Deck"
        echo "Discord or an issue on GitHub); a tool such as testdisk can often find the lost partition."
        return 0
    fi
    echo "A copy of its partition table was saved in $d. The PS5 keeps the table $FIRST_LBA sectors into the drive, where"
    echo "sfdisk and fdisk don't look. If the files are still on the drive, writing the copy back brings the install back."
    echo "Do not run m2_init or ps5-m2-install first: both erase the partition."
    echo "  From the USB system:  sudo ps5-m2-install --restore-table"
    echo "  From another Linux PC with the M.2 in an adapter, nothing mounted, and the folder $d copied to it:"
    echo "     sudo NVME_DISK=/dev/nvmeXn1 bash ps5-m2-install.sh --restore-table /path/to/that/folder"
    echo "     (the script is https://github.com/VivaLaVent/ps5-bazzite-deck/blob/main/tools/ps5-m2-install.sh)"
    echo "  If the M.2 is the only place the copy was saved (no boot USB drive), read it out of the drive first, on that PC:"
    echo "     sudo NVME_DISK=/dev/nvmeXn1 bash ps5-m2-install.sh --fetch-copy ./m2copy   (reads only; nothing is mounted)"
    echo "     then use --restore-table ./m2copy as above. The same steps: https://github.com/VivaLaVent/ps5-bazzite-deck/blob/main/docs/m2-recovery.md"
    echo "It stops unless the drive has the same size and serial as when the copy was made, nothing on it is mounted, and"
    echo "the table is missing or damaged; it saves what is there first, asks you to type yes, and writes only the table's own"
    echo "sectors, never the PS5's first $FIRST_LBA. Then: sudo blkid $NVME should say LABEL=\"$LABEL\"."
}

# SELinux never lets a label be taken off a file, and rsync -X tries exactly that on the copy of a file that has no
# label here (written before v3.4.7, when the kernel had no SELinux): the new file got one from the M.2's filesystem.
# Those messages, and the exit code 23 they alone end in, leave a complete copy. Anything else stops.
copy_root() {   # <source> <destination>
    local log rc=0 nolabel='removexattr\(.*"security\.selinux"\) failed: Permission denied'
    command -v rsync >/dev/null || { cp -a "$1/." "$2/"; return; }
    log=$(mktemp -p /run 2>/dev/null || mktemp)
    rsync -aHAX --numeric-ids --info=progress2 "$1/" "$2/" 2> "$log" || rc=$?
    if [ "$rc" = 23 ] && grep -qE "$nolabel" "$log" &&
        [ -z "$(grep -vE "$nolabel" "$log" | grep -v '^rsync error: some files/attrs were not transferred')" ]; then
        echo "$(grep -cE "$nolabel" "$log") files without an SELinux label keep the one the M.2's filesystem gave them."
        rc=0
    else
        grep -vE "$nolabel" "$log" >&2 || true
    fi
    rm -f "$log"
    [ "$rc" = 0 ] || echo "STOP: the copy to the M.2 failed (rsync exit code $rc)"
    return "$rc"
}

boot_version_linked() {   # <boot> <sysroot>: the sysroot's /ostree/boot.N for the version boot/loader names is ostree's own link to a folder
    local v l
    v=$(readlink "$1/loader") || return 1
    v=${v#loader.}
    l=$(readlink "$2/ostree/boot.$v") || return 1
    case $l in "boot.$v".*) [ -d "$2/ostree/$l" ] ;; *) return 1 ;; esac
}

[ "${1-}" = --functions-only ] && return 0 2>/dev/null
[ "$EUID" -eq 0 ] || { echo "Run with sudo"; exit 1; }
E=; for d in /efi /boot/efi; do [ -f "$d/cmdline.txt" ] && { E=$d; break; }; done
if [ "${1-}" = --save-table ]; then   # at every start (ps5-bootc-sync.service): quiet unless there is a table to save
    [ -b "$NVME" ] && m2_is_ours "$NVME" || exit 0
    save_table "$NVME_DISK" ${E:+"$E"} "$M2_STATE" || echo "ps5-m2-install: no partition table to save from $NVME_DISK"
    exit 0
fi
if [ "${1-}" = --fetch-copy ]; then fetch_copy "$NVME_DISK" "${2:?--fetch-copy needs a folder to put the copy in}"; exit $?; fi
if [ "${1-}" = --restore-table ]; then restore_table "$NVME_DISK" ${2:+"$2"} ${E:+"$E"} "$M2_STATE"; exit $?; fi
if [ "${1-}" = --prepare ]; then prepare_disk "$NVME_DISK" ${E:+"$E"} "$M2_STATE"; exit $?; fi
if [ "${1-}" = --restore-steps ]; then restore_steps "$NVME_DISK" ${E:+"$E"} "$M2_STATE"; exit 0; fi
[ -n "$E" ] || { echo "STOP: no boot partition with cmdline.txt mounted at /efi or /boot/efi"; exit 1; }
STATE=$E/ps5-m2-usb-root.txt
[ -e /run/ostree-booted ] || { echo "STOP: not a bootc install"; exit 1; }
ROOTMP=/sysroot
ROOTDEV=$(findmnt -no SOURCE "$ROOTMP")
BOOT_RO=0

boot_rw() {   # bootc keeps /boot read-only; the boot entries live there
    if grep -qx ro <<< "$(findmnt -no OPTIONS /boot | tr ',' '\n')"; then mount -o remount,rw /boot; BOOT_RO=1; fi
}
cleanup() {
    umount -q "$SRC" "$DST" 2>/dev/null || true
    [ "$BOOT_RO" = 0 ] || mount -o remount,ro /boot 2>/dev/null || true
}
trap cleanup EXIT

boot_files_point_at() {   # <root=...>: cmdline.txt (and on bootc every boot entry) start that root
    local want=$1
    /usr/bin/ps5-bootc-sync >/dev/null
    grep -qw "$want" "$E/cmdline.txt" || { echo "STOP: $E/cmdline.txt doesn't start $want"; return 1; }
    local f; for f in /boot/loader/entries/*.conf; do
        grep -qw "$want" "$f" || { echo "STOP: $f doesn't start $want"; return 1; }
    done
}

if [ "${1-}" = --back ]; then
    [ -s "$STATE" ] || { echo "STOP: no record of the USB system ($STATE)"; exit 1; }
    read -r usb < "$STATE"
    boot_rw
    bls_set_root /boot/loader/entries "$(blkid -s UUID -o value "$ROOTDEV")" "${usb#UUID=}"
    cmdline_set_root "$E/cmdline.txt" "root=$usb"
    boot_files_point_at "root=$usb"; sync
    echo "Back to the USB system ($usb) from the next start: power off and start with the loader."
    exit 0
fi

if [ "${1-}" = --boot ]; then
    [ "$(readlink -f "$ROOTDEV")" = "$(readlink -f "$NVME")" ] || { echo "STOP: the system doesn't run from $NVME; run sudo ps5-m2-install first"; exit 1; }
    BOOTDEV=$(findmnt -no SOURCE /boot)
    [ "$(findmnt -no MAJ:MIN /boot)" != "$(findmnt -no MAJ:MIN /sysroot)" ] || { echo "STOP: /boot is already on $NVME"; exit 1; }
    mkdir -p "$DST"
    # without what is mounted on top: the M.2's own, empty /boot folder
    mount --bind /sysroot "$DST"
    mount -o remount,bind,rw "$DST"
    [ -d "$DST/boot" ] || { echo "STOP: $NVME has no /boot folder"; exit 1; }
    [ ! -e /run/ostree/staged-deployment ] || { echo "STOP: an update waits for the next start; start once, then run this again"; exit 1; }
    boot_version_linked /boot "$DST" || { echo "STOP: /boot names boot version $(readlink /boot/loader), but $NVME has no ostree link for it in /ostree; copying /boot now would leave that link dangling. Ask in #support with: ls -l /boot/loader /ostree/"; exit 1; }
    # an earlier run's copy is replaced; anything else stops
    if [ -n "$(ls -A "$DST/boot")" ]; then
        [ -L "$DST/boot/loader" ] || { echo "STOP: /boot on $NVME isn't an empty folder"; exit 1; }
        find "$DST/boot" -mindepth 1 -delete
    fi
    cp -ax /boot/. "$DST/boot/"
    mkdir -p "$DST/boot/efi"
    [ -L "$DST/boot/loader" ] || { echo "STOP: the copy of /boot has no loader link"; exit 1; }
    # ostree bind-mounts the M.2's /boot once nothing mounts the USB one; the boot partition becomes optional.
    # bootc-image-builder's mount units in /etc name both USB partitions by UUID and override fstab.
    for u in "$DST"/ostree/deploy/*/deploy/*/etc/systemd/system; do
        rm -f "$u"/boot.mount "$u"/boot-efi.mount "$u"/*.wants/boot.mount
        find "$u" -path '*.wants/boot-efi.mount' -lname '/etc/*' -delete
    done
    for f in "$DST"/ostree/deploy/*/deploy/*/etc/fstab; do
        awk '$2 != "/boot"' "$f" > "$f.new"; cat "$f.new" > "$f"; rm -f "$f.new"
        grep -q '[[:space:]]/boot/efi[[:space:]]' "$f" ||
            echo "/dev/ps5-boot /boot/efi vfat umask=0077,shortname=winnt,nofail,x-systemd.device-timeout=5s 0 0" >> "$f"
    done
    sync
    echo "Done: /boot is on the M.2 from the next start ($BOOTDEV is no longer used)."
    echo "Power off and start with the loader; the USB drive still holds the boot partition the loader reads."
    exit 0
fi

[ -b "$NVME" ] || { restore_steps "$NVME_DISK" ${E:+"$E"} "$M2_STATE"; echo; cat << EOF
If the M.2 never had an install, it needs its Linux partition first:
  sudo ps5-m2-install --prepare
It takes the place of m2_init from ps5-linux-tools, and stops when it finds an install that only lost its table.
More: https://wiki.ps5-linux.eu/installation/m2-install
EOF
exit 1; }
[ "$(readlink -f "$ROOTDEV")" != "$(readlink -f "$NVME")" ] || { echo "STOP: the system already runs from $NVME"; exit 1; }
! findmnt -rno TARGET -S "$NVME" >/dev/null || { echo "STOP: $NVME is mounted ($(findmnt -rno TARGET -S "$NVME" | head -1)); unmount it first"; exit 1; }
used=$(df -B1 --output=used "$ROOTMP" | tail -1)
size=$(blockdev --getsize64 "$NVME")
[ "$used" -lt "$size" ] || { echo "STOP: the system ($((used >> 30)) GiB) doesn't fit on $NVME ($((size >> 30)) GiB)"; exit 1; }

echo "Copies this system ($ROOTDEV, $((used >> 30)) GiB) to $NVME ($((size >> 30)) GiB). Everything on $NVME is erased."
read -rp "Type yes to continue: " a; [ "$a" = yes ] || exit 1

mkfs.ext4 -q -F -L "$LABEL" "$NVME"
mkdir -p "$SRC" "$DST"
# a second mount of the root device would have to match its read-write state; a bind mount shows the partition
# without what is mounted on top of it
mount --bind "$ROOTMP" "$SRC"
mount -o remount,bind,ro "$SRC"
mount "$NVME" "$DST"
echo "Copying, 10 to 30 minutes..."
copy_root "$SRC" "$DST"
sync
save_table "$NVME_DISK" "$E" "$M2_STATE" || echo "No partition table to save from $NVME_DISK"

old=$(blkid -s UUID -o value "$ROOTDEV"); new=$(blkid -s UUID -o value "$NVME")
[ -d "$DST/ostree/deploy" ] || { echo "STOP: the copy has no ostree deployments"; exit 1; }
echo "UUID=$old" > "$STATE"
deploy_etc_set_root "$DST" "$old" "$new"
boot_rw
bls_set_root /boot/loader/entries "$old" "$new"
cmdline_set_root "$E/cmdline.txt" "root=UUID=$new"
boot_files_point_at "root=UUID=$new"
sync
echo "Done. Power off and start with the loader: the system now starts from the M.2."
echo "Keep the USB drive plugged in. To go back: sudo ps5-m2-install --back"
echo "Starting without the USB drive needs one more step, sudo ps5-m2-install --boot: https://wiki.ps5-linux.eu/installation/m2-bazzite-deck#usb-free"
