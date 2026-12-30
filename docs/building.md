# How PS5 Bazzite Deck is built

The goal: Bazzite Deck as it ships, plus what the PS5's hardware and its controller need and the optimizations that
make games run well on it. Everything not listed under [What the image changes](#what-the-image-changes) is
Bazzite Deck's own.

## Outputs

| Output | Built from | By |
|---|---|---|
| Kernel RPM `linux-ps5-*.rpm` | `kernel/build.sh`, `kernel/patches/` | `release.yml`, on the self-hosted runner |
| Loader `bazzite-bootc-loader-vX.elf` | `loader/` | `release.yml` |
| Image `ghcr.io/vivalavent/ps5-bazzite-bootc` (`:stable`, `:beta`, `:vX`) | `image/` and the kernel RPM | `image.yml`: each release, and every Monday through `bazzite-base.yml` |
| Disk image `ps5-bazzite-deck-bootc-vX.img.7z.*` | the `:vX` image, `image/disk/` | `disk-image.yml` |
| Release pages | `docs/release-notes/vX.md`, `tools/release_notes.py` | `release.yml` |
| Wiki | [VivaLaVent/wiki.ps5-linux.eu](https://github.com/VivaLaVent/wiki.ps5-linux.eu) | updated with each release |

## How it boots

The PS5 Linux loader knows nothing about bootc. It loads `bzImage`, `initrd.img` and `cmdline.txt` from the USB
drive's FAT partition, as it always has. bootc writes its boot entries to `/boot/loader/entries`, as on any Fedora
system. `ps5-bootc-sync` copies the default entry's kernel and initramfs to the FAT partition and writes
`cmdline.txt` from its options, at every start (so a `bootc rollback` takes effect) and at shutdown, after ostree
has written the entry for a staged update. Options added to `cmdline.txt` by hand are kept. The previous deployment
stays under `ostree/`, with `ROLLBACK.txt` for starting it from a PC. After two starts in a row that end in the
initramfs emergency shell, `ps5-rollback` does that by itself (below). The files and who writes them:
[loader-contract.md](loader-contract.md).

## What the image changes

`image/build_files/build.sh` makes these changes to `ghcr.io/ublue-os/bazzite-deck:stable`, then lays each
`image/features/*/files/` over it and enables the units its `units` file lists ([features](../image/features/README.md)).

### PS5 hardware

- **Kernel**: the PS5 kernel replaces Bazzite's, with the same packages removed and the initramfs built as Bazzite
  builds it, plus three dracut modules: `ps5-dumps` (the firmware and pairings the loader puts in the initrd, to
  `/run/ps5`), `ps5-ostree-path` (a deployment under the other `boot.N` on M.2 installs) and `ps5-rollback` (the
  automatic rollback, from the emergency hook). Bazzite's out-of-tree
  drivers went with its kernel; `image/kmods/` builds every one of them again for ours (`modules.list`). SELinux and
  composefs as on Bazzite, with `ps5-selinux-relabel` labelling what images without SELinux (up to v3.4.6) wrote. The
  GPU's `cyan_skillfish` firmware is stored unpacked, because amdgpu writes into it on the PS5.
- **Automatic rollback** (#114): bootc has no bootloader to count failed starts with on the PS5 (greenboot is
  off, below), and the emergency shell has no `bootc`. `ps5-rollback` runs only when a start has ended in that
  shell: the second time in a row it points the loader at the previous deployment as `ROLLBACK.txt` describes and
  starts it with kexec (`ps5-kexec-load`, built with the drivers because the image has no compiler).
  `ps5-boot-success` (`ps5-bootc-sync --confirm-boot`) then makes the running deployment the default. If the
  previous deployment fails as well, the rollback is undone. A previous deployment older than v3.4.10 has no
  `--confirm-boot`: the console stays on it until the last step of `ROLLBACK.txt` is done by hand, which
  `ps5-auto-rollback.txt` says.
- **Boot partition**: `ps5-bootc-sync`, `boot-efi.mount` and the `/dev/ps5-boot` rule; `ps5-kargs-restore` (the
  image's kernel options after `rpm-ostree upgrade`); `ps5-first-boot` (2 GB VRAM); `ps5-grow-root` with
  `cloud-utils-growpart`, the one package added.
- **Wi-Fi and Bluetooth**: wpa_supplicant instead of iwd (the IW620 driver sees no networks with iwd), the IW620's
  NetworkManager and driver settings, `ps5-wifi-repair` and `ps5-bt-revive` after a warm reboot, the MediaTek chip's
  phantom interfaces off, USB power and wake rules, the PS5 Pro's own Bluetooth address (`ps5-bt-address`),
  `ps5-bt-connectable`.
- **The controller**: pairings from the PS5 system (`ps5-bt-import` with upstream's `ps5-bt-sync`), BlueZ settings
  for the DualSense (`bt-mainconf.sh`), the Bluetooth HID module loaded at start, waking with the PS button.
- **The kernel package's firmware staging**, without `ps5-stage-gpu-firmware` (it writes to `/usr`; the loader
  brings the Pro's GPU firmware in the initrd).
- **Steam's automount** leaves a mounted partition alone (`automount-skip-mounted.sh`, #126).
- **MangoHud** shows the fan's duty in percent: the PS5 has no fan speed sensor that we know of, and it read 0%
  (`image/mangohud/README.md`).
- **Tools**: `ps5-report`, `ps5-harvest`, `ps5-m2-install`.

### Optimizations for games

- **RADV** rebuilt from Bazzite's Mesa version with Bazzite's own patches (`image/mesa/patches/0001` to `0003`) and
  four more: the Pro's int8 matrix instructions and compute queue, the compute queue on the original PS5 and Slim,
  GFX1013 tuning, and a fix for GPU page faults at the start of Game Mode. Details: [image/mesa/patches/README.md](../image/mesa/patches/README.md).
- **DirectMesh**, a second RADV with Mesh shaders, as the session's Vulkan driver on the original PS5 and Slim
  (`ps5-directmesh`, `60-ps5-directmesh`), and the Game Mode hook that keeps it off gamescope and restarts Game Mode
  after a gamescope crash.
- **Kernel options** (`kargs.d/10-ps5.toml`, each with its reason there), [**PS5 power management**](oberon-power-management.md)
  (`ps5-perf` and `ps5-clockgate-check`), **`ps5-fan`** for the fan, **`ps5-swapfile`** below zram, **warm reboot** (`ps5-kexec`, `ps5-warm-reboot`, the reboot units, and a
  `kexec` stand-in when kexec-tools isn't installed).

### Bazzite parts that don't fit the PS5

- Off: `bazzite-hardware-setup` (x86 kernel options), `bootloader-update` and greenboot (GRUB),
  `bazzite-rollback-helper` (it rebases to images without the PS5 kernel).
- Steam's update button works as on Bazzite (`uupd`, which runs `bootc upgrade`), but offers nothing while the boot
  partition is missing: an M.2 install without its boot USB drive would start the old kernel on the new system.
- Steam's OS Update Channel switches between this image's `:stable` and `:beta` (`os-branch-select`).
- Identity: `os-release` and `image-info.json` name this image, its channel and where to get help.
- The emergency and rescue shells open without a root password; SSH and the text consoles on tty2 to tty6 are on.
- `ps5-bootc-channel` moves an install that follows a fixed release tag to `:stable`.

## Pinned inputs

What the image is made of is pinned, and CI fails when a download doesn't match its checksum. Only the compilers, the
libraries the drivers are built against and `cloud-utils-growpart` are what Fedora's repositories have that day.

| Pin | File |
|---|---|
| Bazzite's image and the kernel RPM, each for Stable and Beta; bootc-image-builder | `image/pins.env` |
| Mesa version and commit, DirectMesh | `image/mesa/pins.env` |
| MangoHud version and commit | `image/mangohud/pins.env` |
| Out-of-tree drivers | `image/kmods/modules.list` |
| Pairing importer | `image/build_files/fetch-bt-sync.sh` |
| Loader commit and payload SDK | `loader/pins.env` |
| Kernel tag, Wi-Fi driver (NXP tag, ps5-linux-mwifiex commit) | `kernel/build.sh` |
| rmux's config, VCN firmware source, where his patch set came from | `kernel/base/` (`PROVENANCE.md`, `SHA256SUMS`) |
| Our kernel options | `kernel/config/ps5.config` |
| The kernel's build environment (Debian trixie, pahole 1.31) | `kernel/builder/Dockerfile` |

Promoting a release (`tools/release.sh --promote vX.Y`) runs `pin-kernel.yml`, which pins its kernel RPM. `bazzite-base.yml`
moves the Bazzite pins every Monday ([releasing.md](releasing.md)). Move the bootc-image-builder pin on purpose, in its own commit:

```sh
D=$(skopeo inspect docker://quay.io/centos-bootc/bootc-image-builder:latest --format '{{.Digest}}')
sed -i "s|^BIB_IMAGE=.*|BIB_IMAGE=quay.io/centos-bootc/bootc-image-builder@$D|" image/pins.env
```

## Signing

CI signs every pushed image with cosign when the `SIGNING_SECRET` secret is set. With
`image/features/updates/files/etc/pki/containers/ps5-bazzite-bootc.pub` in place, the image carries a containers policy that
only accepts signed images from this repository, and CI refuses to push unsigned. A console checks signatures once it
switches with `sudo bootc switch --enforce-container-sigpolicy ghcr.io/vivalavent/ps5-bazzite-bootc:stable`.

```sh
cosign generate-key-pair      # empty password; keep cosign.key private and out of git
gh secret set SIGNING_SECRET --repo VivaLaVent/ps5-bazzite-deck < cosign.key
install -Dm644 cosign.pub image/features/updates/files/etc/pki/containers/ps5-bazzite-bootc.pub
```

Push the signing secret first and the public key in a later commit, so the image that starts enforcing is already
signed.

## Building by hand

- Kernel: `bash kernel/build.sh` (git, and Docker or Podman) leaves the RPM in `~/ps5-build-7.3/linux-bin/`; its header
  lists the settings (work directory, compiler cache, version suffix, container engine). It uses Docker when the daemon
  answers and Podman otherwise; rootless Podman needs no administrator rights. It clones the sources on the host and compiles and
  packages them in `kernel/builder`'s container (`builder/build.sh`, `builder/linux-ps5.spec`): everything in
  `/usr/lib/modules/<version>`, nothing in `/boot`, `/etc` or `/usr/local`.
- Image: put that RPM in `image/rpm/`, run `bash image/build_files/fetch-bt-sync.sh`, then from the repository root
  `podman build -f image/Containerfile .`.
- Loader: `bash loader/build.sh` (clang-18, lld-18).

## Working on the kernel patches

`kernel/patches/series` lists every patch in apply order; the folders group them by part of the console (`10-power`,
`20-platform`, `30-salina`, `40-mp1`, `50-gpu`, `60-display`, `70-connectivity`). The series starts with rmux's base,
his patch split into one `rmux-*.patch` per part (`kernel/base/PROVENANCE.md`); `00-base/ps5-rmux.patch` carries his
part of the files the stable kernel changed under it. `patches/mwifiex/series` does the same for the Wi-Fi driver. Each patch is a `git format-patch` mail with its author, date and
message. To change one, work in a git tree and write the result back:

```sh
bash kernel/scripts/tree.sh ~/ps5-kernel          # Linux (tagged ps5-base) + one commit per patch
cd ~/ps5-kernel && git rebase -i ps5-base          # edit, fix up or reorder commits
bash ~/ps5-bazzite-deck/kernel/scripts/refresh.sh ~/ps5-kernel   # the commits back into kernel/patches, in series order
```

A new patch is a new line in `series` (in its folder) and a new commit in the same position.

## Checking kernel changes

`bash kernel/scripts/check.sh [base]` assembles the kernel source as `kernel/build.sh` does, at `base` (default
`origin/main`) and from the working tree, then runs `checkpatch --strict` on the lines the change adds and builds
every object our patches touch with `W=1`, the amdgpu module whole: no checkpatch error or warning, and no compiler
warning in a file we change. The **Kernel check** workflow runs it on every pull request that touches `kernel/`.

`bash kernel/scripts/kunit.sh [workdir]` assembles the same source and runs the PS5 KUnit tests
(`drivers/ps5/.kunitconfig`: the TMR map, identity, the ICC codec, MP1 message classes and mailbox budget,
telemetry decoding, DF profiles, BAPM tables) in an x86_64 QEMU guest, built with `W=1`; it needs
`qemu-system-x86_64` and no console. A second run in the same workdir rebuilds only what changed. The Kernel check
workflow runs it too. Logic that can be tested without a console gets a test in the file's `*_test.c`, built in with
`CONFIG_PS5_KUNIT_TEST`.

## GitHub setup

- Settings → Actions → General → Workflow permissions: *Read and write*.
- Secrets: `SIGNING_SECRET` (cosign key) and two Discord webhooks: `DISCORD_RELEASES_WEBHOOK` (stable releases) and
  `DISCORD_PRERELEASE_WEBHOOK` (pre-releases).
- The image keeps its name, `ghcr.io/vivalavent/ps5-bazzite-bootc`, so consoles keep updating. Its package
  settings → *Manage Actions access* → add ps5-bazzite-deck with the *Write* role.
