# The M.2 install is gone: bringing the partition table back

Use this when the console no longer starts from the M.2 and the drive's partition has disappeared, while its files may still be there. Nothing here writes to the drive until the last command, which asks you to type `yes`.

## First: what the console tries by itself

From v3.4.10, with the boot USB drive plugged in: the second start in a row that ends in the emergency shell goes back to the previous version (a `ps5-rollback:` line says so). If that version ends in the emergency shell as well, the update is not the cause, the rollback is undone, and the lines point here: the partition table is the likely reason.

## Why a normal tool shows nothing

The PS5 uses the first 65536 sectors of the M.2 for its own data. The Linux kernel for the PS5 reads the partition table from sector 65536 and the filesystem starts at sector 67584. `sfdisk`, `fdisk` and `gparted` look at sector 0, so on a working M.2 they report no table.

## What is saved

At every start and after `ps5-m2-install`, the system copies the table (primary and backup, with the drive's size and serial) to the boot partition and to `/var/lib/ps5-m2` on the M.2. Without a boot USB drive, the only copy is on the M.2's own filesystem.

## Steps

1. Put the M.2 drive in a Linux PC (an adapter or a spare slot). Nothing on it may be mounted. Find its name with `lsblk -o NAME,SIZE,MODEL,SERIAL`; below it is `/dev/nvme1n1`.
2. Get `ps5-m2-install.sh` from <https://github.com/VivaLaVent/ps5-bazzite-deck/blob/main/tools/ps5-m2-install.sh>.
3. Read the saved copy out of the drive, where the filesystem starts at sector 67584. This mounts nothing and writes nothing:
   `sudo NVME_DISK=/dev/nvme1n1 bash ps5-m2-install.sh --fetch-copy ./m2copy`
   If the copy is on a boot USB drive instead, use its folder (`ps5-m2-gpt.bin`, `ps5-m2-gpt-backup.bin` and `ps5-m2-gpt.meta`) and skip this step.
4. Restore:
   `sudo NVME_DISK=/dev/nvme1n1 bash ps5-m2-install.sh --restore-table ./m2copy`
   It stops unless the drive has the same size and serial as when the copy was made, the table is missing or damaged, and nothing is mounted. It shows what it will write, saves what is there first, asks for `yes`, and writes only the table's own sectors, never below sector 65536.
5. Put the drive back in the console and start with the loader. `sudo blkid /dev/nvme0n1p1` should say `LABEL="bazzite-bootc-m2"`.

If step 3 finds no copy, the system there never saved one or its filesystem is damaged. Do not run `m2_init` or `ps5-m2-install`: both erase the partition. (`ps5-m2-install --prepare` stops by itself when it finds an install that lost its table.) Ask for help with the drive's files first.
