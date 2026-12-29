# Kernel base: rmux's PS5 patch set

The kernel is Linux (`KERNEL_TAG` in `kernel/build.sh`) plus `kernel/patches/series`, which starts with rmux's
PS5 patch set: his `linux.patch`, split by part of the console into the six `rmux-*.patch` files (`rmux-platform`,
`rmux-salina`, `rmux-mp1`, `rmux-gpu`, `rmux-display`, `rmux-bluetooth`). Each file's section of his patch is in
exactly one of them, byte for byte, except the six files `00-base/ps5-rmux.patch` re-anchors for Linux 7.3.11
(btusb.c, vcn_v2_0.c, amdgpu_dm.c, amdgpu_dm_connector.c, xhci-ring.c, amdgpu_ucode.c). `kernel/scripts/rmux-verify.sh` checks
this against his original, which `kernel/scripts/rmux-base.sh` fetches and checks against its sha256 below; the
Kernel check workflow runs it. Its author, rmux, withdrew the
repository from GitHub in November 2026. The copy here keeps the build independent of
any mirror, and only a reviewed commit to this directory can change what the kernel is
built from.

| File | What it is | Source |
|---|---|---|
| `config` | rmux's kernel config; `kernel/build.sh` applies its own options on top | `.config` |
| `vcn-firmware.sh` | builds `ps5_vcn.bin`, the VCN firmware the config builds into the kernel | see below |

Source: rmux's `ps5-linux-patches`, branch `shitshow`, commit
`8de2aff32314686792fb69b05ff2ebf8c120f67e` (3 November 2026), from the mirror
https://github.com/VivaLaVent/ps5-linux-patches-rmux. `linux.patch` there (it targets Linux 7.3.1) has sha256
`473ac5f1a6f4eb8fe0b2ec252ccefb4e5b3afd41780ae872381c7bfaf9f08726`. `SHA256SUMS` holds the checksum of `config`
as it is at that commit; `tests/kernel-base.sh` checks it.

The base builds on ps5-linux/ps5-linux-patches by Andy Nguyen and its contributors, up to
their commit `53809a3` (#66). Credit for the PS5 support it adds belongs to them and to
rmux, Armandas Kvietkus, Slip and the other authors named in that history. rmux asks that
anyone using this work credit it, and that it is not renamed and passed off as someone
else's kernel. The kernel this repository builds says where it comes from: here, in
`kernel/LICENSE.md` and in the README.

## Changing the base

The base changes only on purpose, in a commit of its own:

1. Point `rmux-base.sh` at the new upstream commit and sha256, and replace `config` (regenerate `SHA256SUMS`
   with `sha256sum config > SHA256SUMS`).
2. Regenerate the `rmux-*.patch` files from the new `linux.patch` (one file's section in one patch, as now) and
   re-anchor in `00-base/ps5-rmux.patch` any file the stable kernel changed under it; `rmux-verify.sh` must pass.
3. Run `kernel/scripts/check.sh`.

Fixes to the base go in `kernel/patches/` as patches of our own, never as edits to the `rmux-*.patch` files.

## VCN firmware

`config` builds `amdgpu/ps5_vcn.bin` into the kernel (`CONFIG_EXTRA_FIRMWARE`). It comes
from `CONFIG_EXTRA_FIRMWARE_DIR` (`../ps5-linux-patches/firmware`, next to the kernel source in
`kernel/build.sh`'s work directory). The firmware is AMD's Navi 10 VCN firmware, `navi10_vcn.bin` rev 9 from
linux-firmware, with two instructions changed so it does not wait for the PS5's SMU, which
never answers. rmux found these changes and published them with a patched binary. This
repository does not carry the binary. `vcn-firmware.sh` downloads the unmodified file from
linux-firmware, applies the two changes and checks that the result is byte-identical to
rmux's `ps5_vcn.bin` (sha256 `bbd15ab6…e596`). The firmware stays under AMD's
redistribution licence, `LICENSE.amdgpu` in linux-firmware.
