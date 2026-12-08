# Changelog

Changes per release. Upstream versions are in each release's `VERSIONS.md`.

## [v3.4.6] – unreleased

- M.2 installs (#114): a copy of the M.2's partition table is kept on the boot partition and in `/var/lib/ps5-m2` at every start and after `ps5-m2-install`, with `M2-RECOVERY.txt` beside it. The PS5 keeps its own data in the first 65536 sectors, so the table is at sector 65536, where `sfdisk` doesn't look; the copy is those sectors and the backup table, saved only when their CRC32s hold, so a damaged table never replaces a good copy. When the install isn't found, `ps5-m2-install` (also `--restore-steps`) shows how to bring it back with `ps5-m2-install --restore-table`, which only starts after you type yes, stops unless the drive has the same size and serial, nothing on it is mounted and its table is missing or damaged, saves what is there first, and never writes below sector 65536. `--fetch-copy` reads the copy out of the M.2 in a PC without mounting it, for installs with no boot USB drive (`docs/m2-recovery.md`). Two installs lost their table after an update; the cause is still unknown

## [v3.4.5] – 2026-12-07
Pre-release.
- Kernel: the clock driver no longer writes the console's registry by default (`patches/ps5-rtc-read-only.patch`, `ps5_rtc.write=1` switches saving back on). It saved a new clock correction into Sony's NVS whenever Linux set the time, which the kernel does every 11 minutes once network time is synced. A PS5 Pro had to be reset after its system database broke following an update (dvelaren, #123); no link to Linux was found, and the driver may not run on a Pro at all, but Linux has no need to change the PS5 system's clock
- Kernel: the console clock is read on original PS5s with system software 10.01 and Slims with 12.20 (jerkiz, loseheaven, #111). Their registry has another header, so the driver registered no clock and the time started at the build date. Its correction is read read-only, only within 31 days of zero, and never saved to. Untested on a console
- Kernel: HEVC hardware encoding on original PS5s and Slims gives a clean picture instead of pink frames from the first P-frame (jzwmvqttmd-svg, #122; reported by katkrstl, #115; `patches/ps5-vcn-hevc-chroma.patch`). The VCN firmware's version check doesn't know VCN 2.0.3 and fell back to Navi 10's layout; one byte of the firmware copy in VRAM is patched at load. WiVRn, Steam Link VR and ffmpeg encode tested by the author
- Kernel: a hung GPU recovers without a full reset, keeping the picture (jzwmvqttmd-svg, #118; `patches/ps5-gpu-soft-reset.patch`): shader soft recovery, a queue reset that can't wedge the KIQ, and a GC-only soft reset that leaves the display and SMU running. Before, a hard hang froze Gamescope until a power cycle. Tested by the author on an original PS5
- Kernel: a DualSense's PS button wakes the console from sleep (jzwmvqttmd-svg, #119; `patches/ps5-s2idle-bt-wake.patch`), with a udev rule that allows wake on the PS5's Bluetooth chips, USB root hubs and wired PlayStation controllers. Tested by the author on an original PS5 (IW620)
- Warm reboot works on M.2 installs started without the boot USB drive (jzwmvqttmd-svg, #120; reported by loseheaven, #113): `ps5-kexec` falls back to the deployment's own boot entries in `/boot`. 7 new tests
- RADV on the PS5's GPU uses the settings for GDDR memory: 32-byte DCC blocks and NGG culling for shaders with up to 12 inputs (jzwmvqttmd-svg, #117; `bootc/mesa/patches/0006-radv-ps5-gfx1013-opt.patch`). DirectMesh already had them, so this mainly changes the Pro
- `ps5-report` lists the image's kernel options missing from the command line, with the command that adds them: an upgrade with `rpm-ostree upgrade` (needed with layered packages) doesn't apply them (jerkiz, #112). The saved file hides the display's serial number and the second half of each Bluetooth or network address (ziernaht, #121)
- From ziernaht's review (#121): the v3.4.3 changelog heading is back (the v3.4.4 entry had replaced it), the image README describes a fresh install as it is now, a disk image is no longer built from `:stable` when the release's own image is missing, failed release-page updates fail the workflow, workflow inputs reach the shell through the environment, and the upstream audit uses the kernel build.sh builds

## [v3.4.4] – 2026-12-04
Pre-release.
- VRAM default back to 2 GB (1 GB since v3.4). With 1 GB some games froze the whole system on v3.4.3 (lorenzovd on a Slim, the same game every time; a second report from crazyracon): the freeze stayed with the scanout segment off and went away at 2 GB. Delta is working on the cause and advised a larger VRAM size until then. `ps5-first-boot` moves an install from 1 GB to 2 GB once and leaves a size the user chose; fresh disk images start with 2 GB
- Kernel: an idle GPU no longer jumps to its top clock whenever the CPU enters or leaves boost (jzwmvqttmd-svg, #108). After a boost change the driver forgets the GPU clock so that it is sent again, reported that as 0 Hz, and the governor's answer to an unknown frequency is the maximum. It now reports the clock last asked for. His measurement on an original PS5: 600 idle spikes to 2230 MHz before, none after
- Kernel: Game Mode offers HDR on a TV whose EDID lists BT.2020 YCC without BT.2020 RGB (TCL P7K; jon-torres, #110; `patches/ps5-hdmi-bt2020-rgb.patch`). Gamescope asks for the RGB bit, the desktop doesn't, so HDR worked there only. For a display with PQ and BT.2020 YCC the driver sets the bit in the EDID Linux sees; `hdmi.bt2020_rgb=0` leaves the EDID alone. Tested on synthetic EDIDs, not on a console
- Kernel: two log lines for open reports, no change in behaviour. The FLAVA3 recovery after event `0x04` gives the result of each step (`patches/ps5-flava3-hdcp-log.patch`): on petewins' console it reported success and the screen stayed black (#97, still open: v3.4.3's HDCP change took effect there and wasn't the cause). The clock driver logs the header of a registry layout it doesn't know (`patches/ps5-rtc-layout-log.patch`): an original PS5 on system software 10.01 has one, and gets no clock (jerkiz, #111)
- `ps5-bootc-sync` with the boot USB drive unplugged, on M.2 installs (jzwmvqttmd-svg, #109): the service no longer fails with "Dependency failed", says that the boot partition wasn't updated and how to do it, still warns when an older deployment is running, and its shutdown sync runs if the drive is back by then. 4 new tests

## [v3.4.3] – 2026-12-02
Stable (promoted after the pre-release).
- Kernel: Linux 7.3.7 (from 7.3.6), the stable update of 30 November: about 1,000 fixes, among them Bluetooth (link keys, L2CAP, MediaTek), xHCI, NVMe, amdgpu and sched_ext (Bazzite's LAVD scheduler). 7.3.7 turned a Bluetooth connection's flags into a bitmap, and one line of rmux's check for a connection request that arrives before encryption no longer compiled: `patches/ps5-rmux-7.3.7.patch` changes it as upstream changed its own. Every file the PS5 patches touch, every file 7.3.7 changed that includes a header they touch, and the IW620 Wi-Fi driver compile without warnings
- Kernel: on FLAVA3, a mode change after boot no longer ends in a black screen where the display fails HDCP (#97, petewins; `patches/ps5-flava3-hdcp.patch`). The chip starts HDCP together with the output unless the 5/1 command turned it off, mutes the picture about 3 s after a failed attempt and announces event `0x04`. rmux's base driver sends "HDCP off" before every setup and, on that event within 5 s of an output start, stops HDCP and unmutes; our display rework had dropped both and read `0x04` as "picture up". Both are back, on by default: `hdmi.flava3_hdcp` (3 as the base's `hdcp_mode`; `-1` is the behaviour before). The window closes when a mode set mutes the output or the display is unplugged, so a wanted mute stays. The HDCP message is byte-identical to the base's. Compiled on the full series; not run on a console
- `tsc=nowatchdog` in the image's kernel arguments, with Delta's fix for the black screens it brought (#103, `patches/ps5-black-screen-fix.patch`). The PS5 has no HPET or ACPI PM timer to check the TSC against, so without the argument there are no high-resolution timers and no tickless idle (Delta: Elden Ring from 39 to 47 fps). v3.3.1 left it out because most starts then came up black. The cause: the loader leaves the display clock divider with a change written but never taken, and the first real change from that state can be lost. The patch completes the pending change before each divider change (`amdgpu.ps5_dentist_kick`, the kick the BC-250 needs after resume) and, 300 ms after a mode set, switches a display that is still underflowing off and on with its clocks written again (`amdgpu.ps5_underflow_recovery`, at most 3 times). Delta's tests on an original PS5: 4 of 4 starts clean with the kick; without it 2 of 2 black, both recovered. Delta expects it to end the 1 or 2 black starts in 50 seen since v2.16 as well
- More huge page sizes (Delta, #102): `thp_anon=16K-2M:inherit` and `thp_shmem=8K-2M:inherit`. The arguments from v3.2 covered 2 MB pages only, every other size stayed at `never`
- Fresh disk images start with 1 GB of VRAM: `finish-disk-image.sh` still wrote 6 GB, which `ps5-first-boot` corrected for the second start only (found by jzwmvqttmd-svg, #105). `ps5-first-boot` no longer announces a change on an image that already has 1 GB; `bootc/docs/loader-contract.md` and `docs/testing.md` say 1 GB
- `ps5-report`: the clocksource and whether high-resolution timers are active, the huge page sizes in use (Delta), the two boot-picture switches with the kernel's lines about them from this start and the one before, and `flava3_hdcp`. The HDMI notify debug line shows up to 16 bytes of an event (4 before)

## [v3.4.2] – 2026-12-01
Pre-release.
- Fresh installs can be logged into again: the disk image carries the `ps5` user (password `ps5`) again (`bootc/bib/config.toml`, as up to v3.3.1). v3.4 removed it for Bazzite's first-run wizard, but Bazzite removes `plasma-setup` from its image: its user comes from its installer, and its autologin logs in UID 1000. A flashed v3.4 or v3.4.1 image had no user and stopped at an empty login screen (Shrek.1521). The wizard drop-in and its test are removed; `bootc/tests/disk-image-user.sh` fails if the image has no usable user. Fresh installs still start in Game Mode, through Bazzite's own autologin. Installs updated from an earlier version were never affected. The v3.4 and v3.4.1 disk images are withdrawn

## [v3.4.1] – 2026-12-01
Pre-release.
- Kernel: Delta's scanout segment v2.1 (`patches/ps5-scanout-segment.patch`, from his review of #96). v1, on by default since v3.4, shielded every resident of the segment from ordinary eviction, so game data that landed there stayed for good; now only idle framebuffers are shielded and game data leaves with the game. v1 could also move an idle framebuffer out of its slot as a last resort, although gamescope may still be drawing into it (with an undersized segment that ended in a GPU page fault and a hung compute queue); a framebuffer is now never moved, and when every slot is taken the new one is pinned anywhere, as without the segment. Nothing is allocated under the manager's lock any more. Tested by Delta on a console at 256 and 160 MiB (every framebuffer placed, 0 failed) and at 64 MiB (no worse than without the segment); compiles without warnings with gcc here and clang there. `ps5-report` shows its three debugfs lines
- `ps5_autoloader` is opt-in: `ps5-bootc-sync` keeps the folder on the installed release's loader only where it exists, and no longer creates it. Created on every console (v3.3.1, v3.4), it made an autoloader start Linux by itself on consoles set up for a payload menu, and it came back when deleted (Siggy). Opt in with `sudo mkdir /boot/efi/ps5_autoloader`, then restart; opt out by deleting the folder

## [v3.4] – 2026-11-30
Pre-release.
- Release fix: `loader/build.sh` is byte-identical to v3.3.1's again. Removing a usage comment from it changed the loader's inputs, so the release tried to rebuild the loader instead of reusing the ELF, and soniciso1's repository no longer serves the pinned `18e3757`
- No opt-in kernel switches (`patches/ps5-defaults-on.patch`): `hdmi.verde_infoframes`, `hdmi.verde_deep_colour`, `hdmi.verde_frl` and `amdgpu.ps5_scanout_segment=256` are the kernel's own defaults instead of image kernel arguments (12 arguments left, none of them a module switch of ours), and `hdmi.verde_vrr` is on. `hdmi.verde_frl_4k60` is removed together with the 2160p60-over-FRL route it opened, which is what took Game Mode's HDMI audio away on VERDE
- bootc only: `ps5-m2-install` loses its Legacy branch (it stops on a system that isn't bootc), `ps5-report` no longer identifies Legacy installs, `tools/update-latest.sh` (the Legacy update stub) is removed, and Legacy is gone from the changelog, the release notes and the repository's docs
- Release pages (`tools/release_notes.py`): only the newest pre-release, while it is newer than the stable one, shows "Known issues" and "What to test"; every other page says it is superseded or not current and links to the current releases through GitHub's version-agnostic links; every page says that I currently have no PS5 to test on, with the Ko-fi link (the README too). The release workflow re-renders all pages, and `bash tools/release.sh --promote vX.Y` promotes and re-renders them
- Code comments: 43 usage lines, restatements and section headers removed across 24 files; what remains says why something is done. `ps5-swapfile`'s explanation rewritten (it still named the VRAM budget)
- Fresh installs set up like Bazzite Deck: the disk image no longer carries a `ps5` user with the password `ps5` (`bootc/bib/config.toml`), and Bazzite's first-run wizard (`plasma-setup`, masked until now) creates the user at the first start. `plasma-setup.service.d/10-ps5-only-without-a-user.conf` lets it run only on a system without a regular user: consoles installed before v3.4 have a user but no `/etc/plasma-setup-done`, and would otherwise get the wizard at their next start. Test for the guard
- Removed, as not needed for the PS5: Desktop Mode as the default session (`ps5-first-boot`, and Steam's login mode in `ps5-user-defaults`). Fresh installs start as Bazzite Deck does, in Game Mode; existing installs keep the settings they have. Steam's own startup and suspend videos in place of Bazzite's stay (`ps5-user-defaults`, now only that)
- Kernel: Delta's scanout segment (#96, `patches/ps5-scanout-segment.patch`), on by default with `amdgpu.ps5_scanout_segment=256` in the image's kernel arguments. The display can only show contiguous VRAM, so a framebuffer pin failed ("Failed to pin framebuffer: -ENOMEM", Game Mode dropping to the desktop) whenever games had fragmented VRAM, however much was free in total. The patch keeps a 256 MiB window at the bottom of VRAM where nothing unmovable stays: other buffers may use it and are moved to system memory only when a framebuffer needs the slot, so no memory is locked away. Tested by Delta on a console: 177,118 pins, 0 failures. `ps5-report` shows the segment and its counters
- Game Mode's VRAM budget (`ps5-dmem`, v3.2) and `ps5-vram-floor` (v3.0.2) removed: the segment fixes the cause they worked around, and Delta, who designed the budget, tested the segment without them. `~/.config/ps5-dmem.conf` is left in place and no longer read
- VRAM 1 GB by default, existing installs included once (2 GB from v3.2), as Delta advised for the segment: games keep most of their memory in system RAM, and black-screen boots he sees independently of this become more frequent below 1 GB. The 10 GiB GTT limit and the swap file stay

## [v3.3.1] – 2026-11-30
Pre-release.
- Loader back to soniciso1's 18e3757 with our four patches, as up to v3.2: on a PS5 Pro the newer 2b6c410 crashed a minute after starting on 13.60 (Micael) and never started on 12.00 (Salmo88). With it go, until that is resolved, the Pro's extra DDR5 RAM on 13.60 and the original PS5's 8.x/9.x support
- `ps5_autoloader` (#77): the configuration file is `autoload.txt`, as the PS5 webkit autoloader documents it. Weekly :stable and :beta builds have no tag and asked for `bazzite-bootc-loader-.elf`; they now take the loader of the release their kernel comes from, and fresh disk images run the sync against their own deployment instead of the CI runner (both ziernaht, #98). Each step of the loader's way now says what it found: the workflow shows `gh`'s error and lists the file, the image build prints the loader it installed or a warning, `ps5-bootc-sync` logs why it creates no folder (found by Max)
- Kernel: `hdmi.verde_hotplug_guard` (on since v3.3) never reset, because this driver's notification handler had no unplug branch: after 5 unchanged EDIDs in 120 s a VERDE TV was not re-armed again, even after a replug. An unplug now clears the count, as upstream (ziernaht, #98, `patches/ps5-hdmi-verde-unplug.patch`)
- Not adopted: `tsc=nowatchdog`. It makes high-resolution timers work (Delta measured Elden Ring from 39 to 47 fps), but it also brings black-screen boots (9 of 10 on Delta's console, Siggy's purple screen), so it stays out until that is understood

## [v3.3] – 2026-11-29
Pre-release.
- HDMI audio regression on VERDE (since v3.0): v3.0 switched `hdmi.verde_frl` on, and from then on every 2160p60 mode with deep colour went over FRL, whose setup (PR #74) mutes audio and sets the audio clock up for FRL. Game Mode, which starts at the TV's native 4K, had no sound on VERDE consoles while the desktop at a lower resolution had (Ignis, #90). 2160p60 is back on the TMDS path it used up to v2.16, HDR through 12-bit YCbCr 4:2:2 (`patches/ps5-verde-4k60-tmds.patch`; `hdmi.verde_frl_4k60=1` for the FRL route). 2160p100/120 keep FRL
- Mesa 26.3.1 (was 26.2.7), the version Bazzite's base ships: Bazzite's three patches apply with shifted context; `0004-radv-viola-ml` re-anchored: Mesa 26.3 added three shader options before its two (padding 19 bits instead of 25), checks that `struct ac_compiler_info`, part of the shader cache key, is exactly 60 bytes (our `has_viola_ml` flag now takes a bit from its `reserved` field instead of growing it), and moved the null-PRT field our two compiler options sit after. The first v3.3 build stopped on the size check; every file the five patches touch now compiles and `0005-radv-ps5-compute-queue` unchanged in content. DirectMesh stays on its own tree
- Kernel: Slip's VERDE work from the official patches (c8fe83a), all five pieces as switches, off by default: `hdmi.verde_hdcp=0..3` (the HDCP mode the PS5 OS sends on VERDE at init and resume; `patches/ps5-hdmi-verde-hdcp.patch`), and `hdmi.verde_hotplug_guard` (at most 4 re-arms for an unchanged EDID in 120 s), `hdmi.verde_hide_hdr` (no HDR in the EDID while VERDE InfoFrames are off) and `hdmi.verde_vrr_msa` (VERDE may ignore MSA timing with VRR), each placed where our driver does the same job (`patches/ps5-hdmi-verde-switches.patch`)
- The fixes that were test switches are on by default (`patches/ps5-hdmi-fixes-on.patch`): `hdmi.rearm_changed` (v3.1), `hdmi.audio_channels=2` (v3.1; the chip set up for stereo, `0` for 5.1/7.1 PCM), `hdmi.verde_hdcp=3` (HDCP off with the 2.2 bit, what the official driver sends on FLAVA3), `hdmi.verde_hotplug_guard`, `hdmi.verde_hide_hdr` and `hdmi.verde_vrr_msa`. Left off: `hdmi.verde_vrr` (a feature that failed on the one TV tested). Slip's FRL link check, a diagnostic, is not carried
- `amdgpu.ps5_scanout_reserve` (v3.0.3) removed: the Game Mode VRAM budget (v3.2) replaced it, and it was never tested. `ps5-report` shows the HDMI fix switches instead
- Kernel: MT7921 firmware power saving off on the PS5 (official ps5-linux-patches e59a883, unchanged; `patches/ps5-mt7921-no-fw-ps.patch`)
- Checked against the other PS5 Linux projects: the official cpufreq change (accepting the Slim's CPU model) isn't needed, our driver has no model check; MastaG's compute-path patches (amdgpu/amdkfd, eight of nine apply) wait for his word on the license
- The console's real-time clock (#91, ziernaht): the official `ps5_rtc` driver (ps5-linux-patches b33e7c5, unchanged) wired into our Salina driver (`patches/ps5-rtc.patch`), with `CONFIG_RTC_HCTOSYS` on rtc0 as in the official configuration. The clock is right from the start of boot instead of a fixed date until network time arrives, so HTTPS and signature checks work at once and `fstrim.timer` no longer trims the whole drive at every boot
- PS5 webkit autoloader (#77): the image carries its release's loader (`/usr/share/ps5-bazzite-deck/loader/`), and `ps5-bootc-sync` keeps `ps5_autoloader/` on the boot partition on the default deployment's loader, with `autoloader.txt` naming it. A folder whose `autoloader.txt` doesn't name our loader is the user's own and is left alone; in ours, only our line changes. The release's image job now waits for the loader; the image build downloads the release's loader (older tags build without it). Tests for creating, updating and leaving alone

## [v3.2.2] – 2026-11-29
Stable (promoted after the pre-release). Everything since v3.0.4 is in v3.1 to v3.2.2 below.
- Game Mode VRAM budget: on the first Game Mode start after a cold boot it failed ("DMEM controller is not available in the shared game slice") and Game Mode ran without it; the next start worked (Max, v3.2.1). Nothing switched the dmem controller on below the user manager: v3.2 had removed `ps5-vram-floor self`, which did. Delta's setup waits for its own parent, the game budget doesn't. The Game Mode hook now switches dmem on in user@UID.service, app.slice and app-ps5.slice (as the user, so the files stay the user's) before his setup and again once the game slice exists; tests for it

## [v3.2.1] – 2026-11-29
Pre-release.
- Linux 7.3.6 (was 7.3.5). 7.3.6 renamed `btusb.c` to `btusb_main.c`, removed `BTUSB_BROKEN_EXT_SCAN` (definition and probe lines) and changed `vcn_v2_0_hw_init()` beside rmux's block, so his patch is applied without those two files and `patches/ps5-rmux-7.3.6.patch` carries his part of them, with the flag the PS5's Bluetooth entries need restored. `ps5-display.patch` and `ps5-bluetooth.patch` re-anchored, same added and removed lines; every file the patches touch compiles (29 objects, no warnings)
- Loader: soniciso1's ps5-linux-loader at 2b6c410: on a PS5 Pro with 13.60 the DDR5 above the GDDR6 window is usable RAM (17.44 GiB instead of 15.47), and system software 8.x/9.x on the original PS5. Our initrd append is upstream there, so `loader/patches` keeps three patches
- Checked and left: the official kernel patches' two new commits (a cpufreq driver, which we have in our own form; firmware power saving off for the MT7921, while our Slim and Pro reports show the MT7925), the image builder's version bumps, payload SDK v0.50 (no loader supports 14.xx yet)

## [v3.2] – 2026-11-29
Pre-release.
- Game Mode VRAM budget, by Delta (`ps5-dmem`, tested by Max: Rift Apart, Returnal, Avowed and Miles Morales without "Failed to pin framebuffer" at VRAM splits of 2 GiB, 1 GiB and 512 MiB, overlay opened repeatedly). gamescope keeps a VRAM floor of its own and every Steam game shares one budget, so a game can no longer take the VRAM gamescope needs for a new buffer. His four scripts unchanged in `/usr/libexec/ps5-dmem`, his services and drop-ins in `/usr/lib/systemd`, his settings in `~/.config/ps5-dmem.conf` (copied from `/usr/share/ps5-bazzite-deck/ps5-dmem.conf` the first time). Our Game Mode hook runs his steps; a failure is logged and Game Mode starts without the budget. `ps5-vram-floor` keeps setting the floor of the three root-owned cgroup levels above the user's, as in the tests; its session part is replaced by his setup
- VRAM 2 GB by default, existing installs included (once, marker `vram-2g`); 10 GiB GTT (`ttm.pages_limit=2621440`)
- Memory: `transparent_hugepage=always`, `transparent_hugepage_shmem=within_size`, `init_on_alloc=0`, from benchmarks shared on Discord (memory set up 48 to 72% faster, GPU buffer import up to 94% faster; steady-state GPU speed unchanged)
- A 10 GiB swap file below zram at `/var/swap/swapfile` (`ps5-swapfile`; `/swapfile` is on the read-only root with bootc), labelled `swapfile_t` for SELinux, created when 20 GiB are free; `/etc/ps5-bazzite-deck/swap-off` switches it off
- `ps5-report` shows the game budget, huge pages, GTT and swap

## [v3.1] – 2026-11-29
Pre-release.
- Kernel: `hdmi.rearm_changed=1`, a test switch, off by default (`patches/ps5-hdmi-rearm-changed.patch`). A Samsung QLED on a Pro re-announced four different EDIDs while starting; each counted as a different display, the re-arm was skipped, DP link training failed and the screen stayed white until the cable was re-plugged. With the switch, a changed EDID from the same TV (same identity bytes) is re-armed as well
- `ps5-report` names a PS5 Slim by its GPU (1002:13db) first: early Slims have the IW620 Wi-Fi chip, so the Wi-Fi-based check called them "PS5 (original)"
- Kernel: `hdmi.audio_channels=<2..8>`, a test switch, off by default (`patches/ps5-hdmi-audio-channels.patch`). amdgpu sets the HDMI chip's audio up once per mode set for the most channels the sink advertises (often 8), whatever is playing; silence in stereo while 7.1 works (#90), noise instead of Dolby Digital (#93), broken audio on a Pro (#79) and silent rear or side speakers fit that mismatch. The switch sets the chip up for N channels instead, to confirm the cause before the setup follows each stream

## [v3.0.4] – 2026-11-23
Stable (promoted after the pre-release). Everything since v3.0 is in v3.0.1 to v3.0.4 below.
- Game Mode VRAM floor: the session's own part reached nothing in v3.0.3 (`ps5-report`: `session 0 MiB`). The kernel gives the files it creates when a controller is switched on to whoever switched it on, and v3.0.3's system part switched dmem on inside the user manager as root, so `app.slice/dmem.min` was root's; the session walk stopped there. The system part now leaves that to the session, so those files are the user's, and the walk skips a level it can't write instead of stopping (the kernel passes protection on through a level whose own floor is 0). Found and traced by a tester with `sh -x`

## [v3.0.3] – 2026-11-23
Pre-release.
- Game Mode VRAM floor: it never reached the Game Mode session in v3.0.2 (Max). A cgroup only gets `dmem.min` once its parent switches the dmem controller on in `cgroup.subtree_control`, and nothing did that along the chain: user-1000.slice and user@1000.service were still at 0 after boot (their files appeared after `ps5-vram-floor` had run), and the session's slice had dmem available but not on, so the session had no floor. `ps5-vram-floor` now switches dmem on at each level from the top down before setting the floor; tests for both findings
- Kernel: `amdgpu.ps5_scanout_reserve=<MiB>`, off by default (`patches/ps5-scanout-reserve.patch`), to test against "Failed to pin framebuffer". VRAM that only a buffer being pinned for scanout may use, the way amdgpu already keeps 8 MiB for kernel buffers; other allocations are turned away from it and go to GTT, so a new framebuffer (the Steam overlay, the Quick Access Menu) finds room without evicting. Writable at runtime; 0 leaves the allocation logic as upstream's. `ps5-report` shows the value
- Correction to v3.0.2: the Game Mode VRAM floor lets games start that failed with "Failed to pin framebuffer", but does not stop the failure after the overlay has been opened several times (Delta). Its notes and the wiki no longer call it a fix

## [v3.0.2] – 2026-11-23
Pre-release.
- Game Mode: gamescope itself no longer runs on DirectMesh, which made it draw a coloured block on screen on the original PS5 (#78, gone with `ps5-directmesh off`). The session hook takes `VK_DRIVER_FILES` out before gamescope starts and `post_gamescope_start` gives it back, so Steam and the games keep DirectMesh
- Game Mode keeps 512 MiB of VRAM for its compositor (device-memory cgroup protection, `dmem.min`, from user.slice down to the Game Mode session): gamescope's scanout buffer was pushed out of VRAM when a game filled it, so gamescope failed to pin it ("Failed to pin framebuffer") and dropped to the desktop. `ps5-vram-floor` (root part from a `user@.service` drop-in, session part from the Game Mode hook); size in `/etc/ps5-bazzite-deck/vram-floor`, 0 switches it off. Found and tested by Delta and Max (Returnal, Rift Apart, Miles Morales, Avowed, Hookshot 3/3 at 4 GiB VRAM or more)
- Pins: image builder 03b59ab to 8a04f65 and Wi-Fi driver 3d81cba to 6e87c85, where upstream applies the TDLS patch itself; our copy (`patches/mwifiex/ps5-iw620-no-tdls.patch`) is removed and our two remaining driver patches are applied after upstream's last one. The resulting driver source is identical
- DirectMesh also on original PS5 consoles reporting GPU 1002:13fc (a later revision, already named in the kernel's display code): its PCI list, the session generator and `ps5-directmesh` only knew 13fb and 13db, so these consoles stayed on the standard driver and `ps5-directmesh status` called them "not an original PS5 or Slim"

## [v3.0.1] – 2026-11-21
Pre-release.
- FLAVA3: every manual timing goes to the HDMI bridge as +H -V, as 1440p already did: modes with +H +V sync (75 Hz monitors, VESA modes such as 800x600 and 1280x1024) stayed black (`patches/ps5-hdmi-manual-sync.patch`; found by PS5-CachyOS)
- Loader: soniciso1's ps5-linux-loader at 18e3757 (the official loader merged, with MastaG's fix: an unreadable registry slot drops only that slot's pairings, not all of them; the official 10.xx fix). Our pairing export and Pro 13.00 offset are upstream now, so `loader/patches` keeps four patches
- The release page describes the loader's `.inputs` file

## [v3.0] – 2026-11-19
Stable. Everything since v2.13.
- DirectMesh is the Vulkan driver of the whole session on the original PS5 and Slim, gamescope included (user environment generator `60-ps5-directmesh`; `ps5-directmesh on|off|status`, `--system` per program); confirmed by VivaLaVent's testing
- VERDE: HDR at 10/12 bpc, the RGB range and 2160p100/120 over FRL, from the official #81 on our display stack (consultoria-deta, #74), on by default (`hdmi.verde_infoframes`, `verde_deep_colour`, `verde_frl` in kargs.d; `=0` appended switches one off; `verde_vrr` stays experimental and off). `hdmi.rgb_range` takes effect on VERDE only with `verde_infoframes`
- PS5 Pro: CPU boost to 3.5 GHz on by default (`ps5-perf pro-boost off`)
- Game Mode restarts after a gamescope crash: when gamescope dies and the session is still there 10 s later, its programs are ended (`/etc/gamescope-session-plus/sessions.d/steam`, also as `ogui-steam`; Moonman)
- `quiet`: kernel messages no longer show on screen at boot or when Game Mode closes
- IW620: the tx power query waits at most the driver's ioctl timeout instead of forever, so a firmware that stops answering no longer freezes all networking (`patches/mwifiex/ps5-iw620-txpower-bounded-wait.patch`, as the remain-on-channel fix of #60; found by PS5-CachyOS)
- InputPlumber on again, as Bazzite ships it (Bazzite Portal switches it off)
- `ps5-report` shows the DirectMesh state; Steam's Force Composite stays a Steam setting
- Linux 7.3.5 (was 7.3.3): rmux's base and the series apply; `ps5-display.patch` re-anchored in `amdgpu_dm_freesync.c`, where 7.3.4/7.3.5 added lines next to ours (same added and removed lines as before)
- Kernel built with pahole 1.31 (built in the kernel builder; Debian trixie's 1.30 wrote BTF that Bazzite's LAVD scheduler couldn't load)
- Bluetooth: the Linux-only address is for the PS5 Pro only; the IW620/MediaTek address script (`ps5-bt-addr`, 177 lines), its service and its warm-reboot guard are gone (`ps5-bt-address on` refuses elsewhere)
- Wi-Fi power saving: NetworkManager's `wifi.powersave=2` stays the default; the 2-minute timer, its service, the dispatcher and `ps5-perf wifi` are gone, so Steam's and the user's setting is no longer overridden
- One run-once unit, `ps5-first-boot` (6 GB VRAM and Desktop Mode, each with its old marker), instead of `ps5-console-defaults` and `ps5-session-defaults`
- Warm reboot: a `reboot.target.d` drop-in orders `ps5-reboot.service` before `systemd-reboot.service`, instead of a copy of systemd's `reboot.target`
- The PS5 files live at their final paths in `bootc/system_files` (no `files.list`, no `/usr/local` rewriting; the image is identical, checked file by file)
- Release: the loader is reused from the last release with the same inputs (pins, build script, patches) instead of rebuilt; an out-of-tree driver that doesn't compile stops the image build (a missing source is still skipped with a warning)
- Tests for `ps5-m2-install`'s boot-file rewriting

## [v2.16.2] – 2026-11-19
Pre-release.
- Bluetooth: the Linux-only address is the default on the PS5 Pro only; the original PS5 shares the PS5's pairing like the Slim (it works there: Delta, Kurosaki). `ps5-bt-address on|off` still chooses
- PS5 Pro: CPU boost as an option, `ps5-perf pro-boost on` (the console's own boost on `/dev/mp1`, as `ps5_control --boost`; off by default, it adds heat; at a start it waits for the GPU driver). On by default from v3.0
- InputPlumber off by default: with a DualSense over Bluetooth it replayed inputs late in Proton (Sween Wolf). Bazzite Portal switches it back on. On again in v3.0
- RADV from Mesa 26.2.7, as Bazzite now ships; `0002-radv-defaults.patch` rebased
- `ps5-report` no longer hangs while bootc holds its lock (20 s timeout), and shows the Wi-Fi radio switch and rfkill state ("unavailable" is also what a switched-off Wi-Fi shows)
- Salina xHCI (the console's Bluetooth): a burst of more than 32 events no longer marks the controller dying until a restart; the poller's "lock busy, rescheduling" is `pr_debug` (official #83; `patches/ps5-salina-xhci.patch`)

## [v2.16.1] – 2026-11-17
Pre-release.
- Bluetooth as in v2.15: the original PS5 and the Pro use the Linux-only address again by default; the Slim keeps shared pairing. On a Pro the imported PS5 pairing didn't connect (#73); shared pairing had only been tested on the Slim
- Removed: the VRAM scanout test (`amdgpu.ps5_scanout_gtt`, `patches/ps5-scanout-fallback.patch`); the `amdgpu.sg_display=1` it needs stops the PS5 from starting (doopz93). The v2.15 and v2.16 notes no longer suggest it

## [v2.16] – 2026-11-15
Pre-release.
- No full GPU reset on the PS5: a hang stops after the per-queue reset, so the display survives (official #81)
- The display's own resolution at 60 Hz is preferred at first start, instead of 1080p60; `amdgpu.force_1080p=1` goes back
- PS5 Pro: GPU firmware on system software 13.00, 60 compute units (official loader #104)
- PS5 Pro: GPU limit 85 °C as on the other models; the old 80 °C equalled the fan target and throttled the GPU
- One DualSense pairing on every console: the Linux-only Bluetooth address is removed (withdrawn in v2.16.1)
- Wi-Fi (IW620): the driver's own regulatory defaults again (no country following)
- Built for our kernel: xone (Xbox Wireless Adapter), xpadneo, new-lg4ff, hid-tmff2, t150, hid-fanatecff, gcadapter-oc, v4l2loopback, openrazer (`bootc/kmods/`)
- Logitech wheels: Bazzite's `hid_logitech` blacklist is kept only together with new-lg4ff
- The VRAM scanout test needs `amdgpu.sg_display=1` as well (removed in v2.16.1)
- `ps5-report`: Bazzite's package versions; skips files tuned and Steam rewrite
- The image builds without DirectMesh or a driver when its source is gone
- Removed: the dead `ps5-stage-viola-fw` drop-in, `ps5-stage-gpu-firmware`, duplicate Bluetooth links and a duplicate USB power rule, obsolete `patches/upstream`
- Release notes claim each fix only where it last happened

## [v2.15] – 2026-11-15
Pre-release. v2.14.1 and v2.14.2 were withdrawn; their changes are here.
- IW620: a remain-on-channel request times out after 20 s instead of hanging the console (#60)
- FLAVA3: 1440p at 100 and 120 Hz uses the mode's own timing; the picture was shifted up (VERDE unchanged)
- Test switch `amdgpu.ps5_scanout_gtt` for games dropping out of Game Mode when VRAM is full (removed in v2.16.1)
- DirectMesh also on GPUs reporting `1002:13db` (#62)
- A root shell in emergency and rescue mode instead of "root account is locked"
- `ps5-report`: a "Changed on this console" section; `/run/ps5` read with sudo; the display line reads the active CRTC
- `ps5-m2-install`: names the `--boot` step and how to prepare the M.2

## [v2.14] – 2026-11-13
Pre-release.
- Mesh shaders per game on the original PS5 and Slim (DirectMesh, experimental): `ps5-directmesh %command%`. The session's driver from v3.0
- The kernel source comes from our mirror of rmux's repository, which was removed from GitHub
- The image's file list is `bootc/build_files/files.list`

## [v2.13] – 2026-11-12
Stable.
- The loader appends what it dumps to the initrd: a PS5 Pro has 60 compute units from the first start; starts without a USB drive get Wi-Fi firmware and pairings
- `ps5-dumps` (dracut) copies them to `/run/ps5`
- Warm reboots keep the PS5 Pro GPU firmware
- `ps5-stage-viola-fw` and `ps5.viola_cp=cs2` are gone

## [v2.12.1] – 2026-11-11
Pre-release.
- 4K120 is no longer withdrawn by a link check still running after a modeset

## [v2.12] – 2026-11-11
Pre-release.
- M.2 installs: no emergency shell after an update (`ps5-ostree-path`)
- Steam's About page: OS Variant `ps5-bazzite-deck`, OS Build with channel and release

## [v2.11] – 2026-11-11
Pre-release.
- Starts on PS5 system software 4.x (GPT first usable LBA fixed; found by fitamix)
- Cooler at idle: CPU clock rate limit, GPU clock after CPU boost
- IW620: no TDLS (a phone opening a direct link killed Wi-Fi)
- Salina xHCI kept out of runtime suspend (Bluetooth was lost)
- Wi-Fi (IW620) follows the access point's country (reverted in v2.16)
- Kernel patches: one per feature
- Fresh installs of a stable release follow Stable

## [v2.10] – 2026-11-10
Stable.
- Display test switches: `hdmi.rearm`, `edid_keep`, `scdc_writes`, `sleep_mute`
- VERDE: HDR no longer offered (it came out washed out)

## [v2.9] – 2026-11-10
Pre-release.
- Controllers paired in the PS5 system connect in Linux: the loader exports the pairings, `ps5-bt-import` imports them (loader #97)
- Compute through KFD (ROCm/HIP, OpenCL): TLB flush fixed (#57, #77)
- Warm reboots after `bootc rollback` start the right deployment

## [v2.8.1] – 2026-11-09
Pre-release.
- Fan: 80 °C target in firmware mode (`ps5_fan.target=`, 0 = Sony's)

## [v2.8] – 2026-11-09
Pre-release.
- Fan: firmware mode no longer forces full speed at 90 °C (the fan cycled)
- Firewall starts again
- Linux 7.3.3
- IW620: Wi-Fi after a warm reboot, hidden networks; Bluetooth pairing and private addresses (#75)
- Display: triple-buffer fix (#72)
- `:stable` is built from the stable release, not from `main`

## [v2.7.3] – 2026-11-08
Pre-release.
- Async compute on the original PS5 and Slim

## [v2.7.2] – 2026-11-08
Pre-release.
- VRR range also read from the HDMI Forum SCDB
- `ps5-report` names the GPU on consoles reporting `1002:13db`

## [v2.7.1] – 2026-11-08
Pre-release.
- FLAVA3: 1440p up to 340 MHz uses the bridge's own timing (it was off-centre)
- VRR on FreeSync-only displays
- IW620 Wi-Fi and Bluetooth on the first start after an update (`firmware_class.path`)

## [v2.7] – 2026-11-07
Stable.
- 100 Hz modes always offered; other EDID timings up to 600 MHz on FLAVA3
- Debug switches and dead code removed from the display driver
- Updates only with `sudo bootc upgrade`; Steam's update check finds none
- Steam's own startup and suspend videos
- The loader also looks in `/data/PS5/Linux/`; `ps5-m2-install --boot`

## [v2.6.3] – 2026-11-06
Pre-release.
- bootc updates stage again (greenboot's rollback trigger shipped as a no-op)

## [v2.6.2] – 2026-11-06
Pre-release.
- `ps5-report`: VRAM in use next to `vram.txt`
- RADV build fixes

## [v2.6.1] – 2026-11-06
Pre-release.
- PS5 Pro: Sony's own GPU microcode again (the substitute hung D3D12 games)
- Loader from soniciso1's fork: PS5 Pro GPU firmware on more system software versions
- Own RADV build: Bazzite's Mesa patches plus the Pro's int8 matrix instructions and compute queue
- 6 GB VRAM on every console
- Desktop Mode at start
- MediaTek Bluetooth: no ISO interface setup (#71)
- `ps5-m2-install` moves the system to the M.2

## [v2.5.1] – 2026-11-05
- Steam's OS Update Channel lists Stable and Beta of this image
- Every bootc console follows `:stable`
- PS5 Pro Bluetooth as in v2.1.x (mfoster978)
- PS5 Pro: `ps5-cpufreq` stays off (the Pro's MP1 doesn't answer P-state requests)

## [v2.5] – 2026-11-04
Stable.
- bootc image; started by bazzite-bootc-loader
- Linux 7.3.1 with rmux's patches; the v1.8.9 display stack on top (4K120 over FRL, VRR, standard modes)
- PS5 Pro: GPU firmware on a 4-byte boundary (it mostly never loaded)
- Builds and releases from GitHub Actions

## [v1.8.9] – 2026-10-30
- Linux-only Bluetooth address on every console (removed in v2.16)
- Force feedback for Logitech wheels
