# Kernel base: rmux's PS5 patch set

The kernel is Linux (`KERNEL_TAG` in `kernel/build.sh`) plus this base plus `kernel/patches/series`.
The base is rmux's PS5 patch set, kept here unchanged. Its author, rmux, withdrew the
repository from GitHub in November 2026. The copy here keeps the build independent of
any mirror, and only a reviewed commit to this directory can change what the kernel is
built from.

| File | What it is | Source |
|---|---|---|
| `linux.patch` | rmux's PS5 kernel patch (targets Linux 7.3.1) | `linux.patch` |
| `config` | rmux's kernel config; `kernel/build.sh` applies its own options on top | `.config` |
| `vcn-firmware.sh` | builds `ps5_vcn.bin`, the VCN firmware the config builds into the kernel | see below |

Source: rmux's `ps5-linux-patches`, branch `shitshow`, commit
`8de2aff32314686792fb69b05ff2ebf8c120f67e` (3 November 2026). The copy was taken from the mirror
https://github.com/VivaLaVent/ps5-linux-patches-rmux. `SHA256SUMS` holds the checksums of both
files as they are at that commit. `tests/kernel-base.sh` checks them.

The base builds on ps5-linux/ps5-linux-patches by Andy Nguyen and its contributors, up to
their commit `53809a3` (#66). Credit for the PS5 support it adds belongs to them and to
rmux, Armandas Kvietkus, Slip and the other authors named in that history. rmux asks that
anyone using this work credit it, and that it is not renamed and passed off as someone
else's kernel. The kernel this repository builds says where it comes from: here, in
`kernel/LICENSE.md` and in the README.

## Changing the base

The base changes only on purpose, in a commit of its own:

1. Replace `linux.patch` and/or `config` with the new upstream files.
2. Update the source commit above and regenerate `SHA256SUMS` (`sha256sum linux.patch config > SHA256SUMS`).
3. Update the `--exclude` list in `kernel/build.sh` if the new patch touches files that the stable
   kernel changed, then run `kernel/scripts/check.sh`.

Fixes to the base go in `kernel/patches/` as patches of our own, never as edits to `linux.patch`.

## VCN firmware

`config` builds `amdgpu/ps5_vcn.bin` into the kernel (`CONFIG_EXTRA_FIRMWARE`). It comes
from `CONFIG_EXTRA_FIRMWARE_DIR` (`../ps5-linux-patches/firmware`, the directory the image
builder mounts). The firmware is AMD's Navi 10 VCN firmware, `navi10_vcn.bin` rev 9 from
linux-firmware, with two instructions changed so it does not wait for the PS5's SMU, which
never answers. rmux found these changes and published them with a patched binary. This
repository does not carry the binary. `vcn-firmware.sh` downloads the unmodified file from
linux-firmware, applies the two changes and checks that the result is byte-identical to
rmux's `ps5_vcn.bin` (sha256 `bbd15ab6…e596`). The firmware stays under AMD's
redistribution licence, `LICENSE.amdgpu` in linux-firmware.
