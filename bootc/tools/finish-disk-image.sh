#!/usr/bin/env bash
# Put the kernel, initramfs and cmdline.txt on a bootc-image-builder disk's EFI partition,
# where the PS5 loader needs them for the first start (docs/loader-contract.md).
#   sudo tools/finish-disk-image.sh disk.raw
set -euo pipefail
IMG=${1:?usage: finish-disk-image.sh disk.raw}
HERE=$(cd "$(dirname "$0")/.." && pwd)
# bootc-image-builder writes a GPT with first usable LBA 2048, which PS5 system software 4.x can't read
# ("unknown format", and the loader finds no bzImage): 34, as in the Legacy images
python3 "$HERE/tools/gpt-first-lba.py" "$IMG" --apply
LOOP=$(losetup -fP --show "$IMG")
M=$(mktemp -d)
mkdir "$M/esp" "$M/boot" "$M/root"
trap 'umount -q "$M/esp" "$M/boot" "$M/root" || true; losetup -d "$LOOP"; rm -rf "$M"' EXIT

ESP=''
BOOT=''
ROOT=''
for p in "$LOOP"p*; do
    case $(blkid -o value -s TYPE "$p" || true) in
        vfat) ESP=$p ;;
        ext4|xfs)
            mount -o ro "$p" "$M/root"
            if [ -d "$M/root/loader/entries" ]; then BOOT=$p
            elif [ -d "$M/root/ostree/deploy" ]; then ROOT=$p; fi
            umount "$M/root" ;;
    esac
done
[ -n "$ESP" ] && [ -n "$BOOT" ] || { echo "no EFI or /boot partition in $IMG" >&2; exit 1; }
mount -o ro "$BOOT" "$M/boot"
# the deployment's own loader for ps5_autoloader/ (#77): without --sysroot, ps5-bootc-sync looks in this
# machine's /sysroot and /, where there is none, and the image gets no autoloader folder
if [ -n "$ROOT" ]; then mount -o ro "$ROOT" "$M/root"; else echo "no root partition in $IMG: no ps5_autoloader folder" >&2; fi

fatlabel "$ESP" boot   # LABEL=boot: ps5-kexec, ps5-m2-install and /dev/ps5-boot find it by it
mount "$ESP" "$M/esp"
"$HERE/system_files/usr/bin/ps5-bootc-sync" --boot "$M/boot" --esp "$M/esp" --sysroot "$M/root"
echo 0x180000000 > "$M/esp/vram.txt"
ls -l "$M/esp"
cat "$M/esp/cmdline.txt"
