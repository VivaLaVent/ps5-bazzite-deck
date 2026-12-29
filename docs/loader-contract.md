# What the loader reads from the USB drive

bazzite-bootc-loader ([the official ps5-linux-loader](https://github.com/ps5-linux/ps5-linux-loader) + `loader/patches`) doesn't know about bootc. It looks for
fixed file names on the USB drive's FAT partition (the EFI partition of this image, labelled `boot`), in
`/mnt/usb0/` to `/mnt/usb3/` and their `PS5/Linux/` subfolders, then in `/data/PS5/Linux/` on the console's
own storage. Everything below is written by
`ps5-bootc-sync`, at every start and at every shutdown (after ostree has finished a staged update).
Each release records the loader it was tested with: `loader=` in `/usr/share/ps5-bazzite-bootc/VERSION`
and in the release notes.

| Path | Read by | Contents |
|---|---|---|
| `bzImage` | loader | kernel of the default deployment |
| `initrd.img` | loader | its initramfs. The loader appends what it dumps (below) to it in memory: the PS5 Pro GPU firmware where amdgpu loads it, the Wi-Fi and Bluetooth firmware and the pairing export under `/ps5`. `ps5-dumps` copies all of it to `/run/ps5` before the initramfs ends, in this table's layout; a warm reboot (`ps5-kexec`) appends the GPU firmware from there, since it starts without the loader |
| `cmdline.txt` | loader | one line: the boot entry's options, then any options you added; yours are kept across updates |
| `vram.txt` | loader | VRAM size in hex bytes: 2 GB (`0x80000000`), from the disk image and once on existing installs (`ps5-first-boot`) |
| `ostree/<id>/vmlinuz`, `initramfs.img`, `cmdline.txt` | you, for a manual rollback | the other deployments bootc keeps (normally the previous one); `<id>` is 12 hex characters |
| `path-override.txt` | loader | absent normally. Its presence means a rollback, by hand or automatic: `bzImage=ostree/<id>/vmlinuz` and `initrd.img=ostree/<id>/initramfs.img`, and `ps5-bootc-sync` leaves the partition alone |
| `ROLLBACK.txt` | you | how to start the previous deployment from a PC |
| `ps5-auto-rollback.txt` | `ps5-rollback` (initramfs), `ps5-bootc-sync --confirm-boot` | absent normally. First line: `failed N` (N starts in a row ended in the emergency shell), `rolled-back <id>` (the second one wrote `path-override.txt` and `cmdline.txt.bak` as `ROLLBACK.txt` describes) or `gave-up` (the previous deployment failed too and the rollback was undone). Removed by the next start that reaches the system, which after a rollback also runs `bootc rollback` and removes `path-override.txt`. A deployment older than v3.4.10 does neither: the text below the first line gives the steps, and `rolled-back` without a `path-override.txt` counts as no record. A `path-override.txt` without this file is yours and is never touched |
| `lib/` | Linux, after `/run/ps5` | Wi-Fi, Bluetooth and PS5 Pro GPU firmware the loader dumps next to the `initrd.img` it loaded. The Bluetooth one (`lib/ps5/iw620_bt.bin`) is only used after a reset of the IW620 module and is missing if the loader doesn't find it in the PS5 system's kernel |
| `ps5-bt-sync.json` | `ps5-bt-import`, after `/run/ps5` | written by the loader at every start next to the `initrd.img` it loaded: the PS5 system's active Bluetooth pairings, with their keys. Imported into BlueZ and deleted before Bluetooth starts; deleted without import while the Linux-only Bluetooth address is on |
| `.ps5-bootc-sync.json` | `ps5-bootc-sync` | which deployment the root files belong to, and the options it wrote |

Memory reclamation is handled automatically by the PS5 kernel during early boot.
The loader no longer uses `lowmem_reclaim.txt`; remove that file when testing with an older loader to avoid its legacy opt-in reclaim path. The kernel matches the known retail loader E820 layouts, validates the TMR table before reclaiming eligible memory, and preserves protected regions including those below the base/Slim release window. The Pro DDR5 window uses the same mechanism. On a recognized layout, failure to validate the table retains the conservative window (including 1–16 MiB on base/Slim); unknown layouts are left unchanged without probing. A detected kernel or initrd overlap with protected memory stops boot rather than risking DMA into those pages. Reclaim does not release mixed or already partially reclaimed E820 ranges. Use the conservative loader and no manual `memmap=` or `mem=` overrides when testing.

Two limits of the loader matter here. The standard loader's `path-override.txt` redirects `bzImage` and
`initrd.img` only (bazzite-bootc-loader also `cmdline.txt` and `vram.txt`), so `ROLLBACK.txt` has the
deployment's `cmdline.txt` copied over the root one, which works with both. The firmware is
dumped next to the redirected initrd, under `ostree/<id>/lib/`, and appended to it from there: a manual rollback with
bazzite-bootc-loader starts with it too. With the standard loader, Wi-Fi and the PS5 Pro GPU firmware can be missing
until you're back on the default deployment.

The boot entries stay on `/boot` (ext4), which the loader can't read: this table is the contract.
