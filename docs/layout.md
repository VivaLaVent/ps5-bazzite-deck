# Where things are, and where a change goes

The repository builds three things: the kernel RPM (`kernel/`), the loader (`loader/`) and the image (`image/`).
[building.md](building.md) explains how they are built and released; this page is the map.

## Kernel (`kernel/`, GPL-2.0-only)

```
kernel/
  build.sh              the RPM: clones Linux and the Wi-Fi driver, applies the series, runs the builder
  builder/              the build environment (Dockerfile), the in-container build and the RPM spec
  config/ps5.config     our kernel options over rmux's config (a Kconfig fragment)
  base/                 rmux's config, the VCN firmware recipe, where his patch set came from (PROVENANCE.md)
  patches/series        every kernel patch, in apply order
  patches/<NN-part>/    the patches, as git mails: rmux's base, then one patch per part of the console:
                          00-base  rmux's part of files the stable kernel changed under his patch
                          10-power  suspend, idle        20-platform  x86 platform, PCI, CPU, identity
                          30-salina  southbridge: ICC, SATA, xHCI, Ethernet, RTC, buzzer, LED
                          40-mp1  SMU, telemetry, fan, clocks   50-gpu  amdgpu, amdkfd
                          60-display  DCN, HDMI chip, CEC, USB-C DP   70-connectivity  Bluetooth, Wi-Fi
  patches/mwifiex/      the IW620 Wi-Fi driver's patches and their order (series)
  scripts/              tree.sh / refresh.sh (series <-> git tree), check.sh (the CI gate), kunit.sh (unit tests),
                        config.sh (config edits), rmux-base.sh / rmux-verify.sh (rmux's original, checked)
```

- **A kernel change** is a commit in the tree `scripts/tree.sh` makes, written back with `scripts/refresh.sh`, plus a
  `series` line in the folder of the part it changes: a patch of its own at the end of the series. When the kernel moves
  to a new Linux version, those patches are folded into the ones for their part, with the authors kept in the message.
  `scripts/check.sh` (checkpatch on new lines, W=1) and
  `scripts/kunit.sh` (KUnit) must pass.
- **The HDMI driver** is `drivers/ps5/hdmi.c` (the chip's programs, notifications, start and sleep), with `hdmi-flava3.c`
  and `hdmi-verde.c` for what each chip gets, `hdmi-vrr.c`, `hdmi-bridge.c` (EDID, modes, the order of a mode set) and
  `hdmi-output.c` (asking for a new setup). They share `hdmi.h`.
- **PS5 code in amdgpu** goes in `amdgpu_ps5*.c`, `gfx_v10_0_ps5.c` and `display/amdgpu_dm/amdgpu_dm_ps5*.c`. AMD's own
  files call it through `amdgpu_ps5.h` and `amdgpu_dm_ps5.h`, which hold empty versions for other machines, so a call
  needs no `#ifdef`.
- **A hardware fact** (register, command ID, PCI ID, firmware value) goes in `include/linux/ps5/` (`icc.h`, `ids.h`,
  `salina.h`, `mp1.h`, `soc.h`, `titania.h`, `bootparam.h`, `model.h`), with its uncertainty labelled, even if
  nothing uses it yet. Code names it from there.
- **A difference between consoles** is decided once, by `ps5_identity()` (`ps5_model()`, `ps5_is_oberon()`,
  `ps5_is_pro()`), and published to user space in `/sys/firmware/ps5`.
- **A kernel option** goes in `config/ps5.config`, with a comment line above it saying why.
- rmux's base (`rmux-*.patch`) is never edited: fixes to his code are patches of our own after it.

## Image (`image/`)

```
image/
  Containerfile, build_files/build.sh   Bazzite Deck plus the kernel, drivers, Mesa and the files below
  features/<feature>/files/             laid over / ; features/<feature>/units: units to enable
  features/base/files/usr/libexec/ps5/model.sh   which console this is, for scripts
  kmods/          out-of-tree modules built against the kernel     mesa/   RADV with DirectMesh
  mangohud/       Bazzite's MangoHud with the PS5's fan duty
  disk/           the disk image                                    pins.env   pinned kernel RPMs and tools
```

- **A new PS5 file** goes in the feature it belongs to (`features/README.md` lists them); a service it needs goes in
  that feature's `units`. A new feature is a new folder; `build.sh` needs no change.
- **Model-specific behaviour** checks `ps5_is_oberon` / `ps5_is_pro` from `model.sh` when it runs: one image serves
  every console.

## Loader, tools, tests

- `loader/`: the official ps5-linux-loader with `loader/patches` (`pins.env` pins it).
- `tools/`: what people run themselves (`ps5-report.sh`, `ps5-harvest.sh`, `ps5-m2-install.sh`, `gpt-first-lba.py`; these stay single
  files, since they are also run straight from GitHub), the release scripts, `audit-upstream.sh` and `shellcheck.sh`.
- `tests/*.sh`: script tests, each runs on its own (`bash tests/<name>.sh`). `tests/props/`: property tests
  (`bash tests/props/run.sh`). The Tests workflow runs both and `tools/shellcheck.sh`; the Kernel check workflow
  runs `kernel/scripts/rmux-verify.sh`, `kernel/scripts/check.sh` and `kernel/scripts/kunit.sh` (KUnit, in QEMU).
- **A bug fix** comes with the test that would have caught it, named in the test's docstring or comment.
