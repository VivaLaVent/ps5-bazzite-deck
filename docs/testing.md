# Test matrix

Every pre-release needs one tester per row of the hardware table, and each of them runs the release checks. A result is
`ps5-report`'s SUMMARY line plus pass or fail per check, posted in the pre-release's Discord thread.
Testers on a Slim (revised) or a Pro also post the archive `sudo ps5-harvest` saves (about 2 minutes, read-only):
it collects what is still unknown on those models (ACPI tables and CPU idle, BAPM, GPU clock gating and clocks, PCI
windows, Salina xHCI interrupts, the RTC against network time, Wi-Fi and Bluetooth chips). Run it from a terminal on
the desktop, after the console has slept and woken once: a cube spins for a few seconds to raise the GPU clock.

## Hardware

| Slot | Model | HDMI chip | Wi-Fi/Bluetooth | Firmware | Boot drive | Display |
| --- | --- | --- | --- | --- | --- | --- |
| A | Original PS5 | FLAVA3 | IW620 | 3.xx–7.xx | USB SSD | HDMI 2.1 TV (4K120, VRR) |
| B | Original PS5 | FLAVA3 | IW620 | 10.xx–13.xx | M.2 | 1440p monitor (100/120 Hz) |
| C | Original PS5 (late) | VERDE | IW620 or MediaTek | any | USB stick | 4K60 TV |
| D | Slim | FLAVA3 | MediaTek MT7961 | 11.xx–13.xx | USB SSD | HDMI 2.1 TV |
| E | Slim | VERDE | MediaTek MT7961 | any | M.2 | 1080p monitor |
| F | Pro | FLAVA3 | MediaTek MT7925 | 11.xx or 12.xx | USB SSD | HDMI 2.1 TV |
| G | Pro | FLAVA3 | MediaTek MT7925 | 13.20–13.60 | M.2 | 4K60 TV or monitor |

Each slot covers one fresh bootc install from the disk image, and between them at least one update from the previous
release through Steam's Beta channel (or `sudo bootc upgrade`).

## Release checks

| Area | Check |
| --- | --- |
| Install | Image extracted with 7-Zip, `.img` checksum matches, flashed with balenaEtcher, first start reaches the desktop |
| Update | Beta channel or `bootc switch` reaches the release; `sudo bootc rollback` and a power off bring the previous one back; with `ps5-warm-reboot on`, a restart after the rollback goes through the PS5 system instead of straight back into Linux |
| Automatic rollback | With one folder in `/boot/efi/ostree`: on a PC, change one character of `root=UUID=` in the boot partition's `cmdline.txt`. First start: emergency shell, `ps5-rollback:` says the next failure goes back. Second start: the previous deployment starts (by itself, or after running the loader again); `journalctl -b -u ps5-boot-success` shows `bootc rollback`, `path-override.txt` and `ps5-auto-rollback.txt` are gone, Wi-Fi and Bluetooth work (a previous deployment older than v3.4.10 leaves both files: the steps in `ps5-auto-rollback.txt` finish it). `sudo bootc rollback` and a power off bring the newest back |
| Start | 10 cold starts, none black; `ps5-report` says high-resolution timers on, and shows whether the kernel had to switch the display off and on |
| Display | Desktop and Game Mode at the display's best mode; on FLAVA3 a change of resolution and of refresh rate in both, and HDR on and off, with the picture back each time (#97); 4K120 over FRL where offered; VRR in a game; 100 Hz modes on 100 Hz displays; VERDE 1440p100/120; on FLAVA3 a non-standard EDID mode (e.g. 1080p144, ultrawide) |
| GPU | A D3D12 game (Dragon's Dogma 2), a D3D9 game, a Vulkan game for 30 minutes each; `active_cu_number` 36, or 60 on a Pro; on a Pro, FSR4 INT8 through OptiScaler, with and without `RADV_VIOLA_ML=0` |
| Memory | `vram.txt` 2 GB in the log (`VRAM: 2048M`), on a fresh install from its first start; a browser and a game together without OOM |
| Fan | Idle, game, sleep and shutdown without ramps or cycling; `pwm1_enable` 3 after boot; PS5 Hardware Control curve, full speed and Thermal Guard apply, and the mode survives sleep; `ps5-fan curve` is still on after a restart, `ps5-fan auto` ends it, `ps5-fan target 70` shows in `ps5-fan` after a start with the loader; the PS5 OS fan behaves as before after a Linux session |
| Input | DualSense pairs once and reconnects after switching between the PS5 OS and Linux; sleep and wake |
| Network | Wi-Fi connects and survives sleep; a hidden network; Ethernet; `firewall-cmd --state` says `running`; a warm reboot (`ps5-warm-reboot on`) keeps Wi-Fi and Bluetooth |
| Session | A fresh install starts in Game Mode; Switch to Desktop and back; Steam's own startup video when Game Mode starts; Steam's Settings, System offers an update when the channel has one, installs it, and the next start with the loader runs it; without the boot USB drive it finds nothing |
| M.2 | `ps5-m2-install`, start from the M.2, `--back`; `--boot`, then a start without the USB drive; `ps5-m2-gpt.bin`, `ps5-m2-gpt-backup.bin` and `M2-RECOVERY.txt` in `/var/lib/ps5-m2` after the first start; `sudo ps5-m2-install --restore-steps` names them; `--restore-table` is for a lost table only (test on a disk image, never by damaging a real drive) |

## VERDE switches

HDR, the RGB range, deep colour, 4K above 60 Hz and VRR on consoles with the VERDE HDMI chip (`ps5-report` names the chip on its first lines), from the official ps5-linux-patches #81. All on in the kernel except `vrr` (`sudo rpm-ostree kargs --append=hdmi.<switch>=0` switches one off, `=1` on). With them off VERDE gets exactly what it got before v3.0. They go on the kernel command line (`cmdline.txt`); the one marked live can also be changed at runtime with `echo 1 | sudo tee /sys/module/hdmi/parameters/<switch>`, from the next mode set.

| Switch | What it does | Test with it on |
|---|---|---|
| `verde_infoframes` (live) | AVI with the stream's format, BT.2020 and RGB range, the HDR InfoFrame, and HDR offered (the EDID keeps its HDR block) | Steam's HDR switch; the TV's signal info says HDR; an HDR game is not washed out; HDR off again |
| `verde_deep_colour` | HDR never at 8 bpc: 12 bpc YCbCr 4:2:2 over TMDS (1440p120, 2160p60 and below). SDR stays 8 bpc RGB (the driver holds max bpc at 8) | `dmesg \| grep 'setup:'` with HDR on at 1440p120 and 2160p60 says `12 bpc YCbCr 4:2:2`; the TV says HDR; a gradient without bands |
| `frl_4k120` (was `verde_frl`) | 2160p100/120 over HDMI 2.1 FRL in YCbCr 4:2:2: 10 bpc with HDR, 8 bpc in SDR | 2160p120 from Steam's display settings; `dmesg` says `over VERDE FRL (VIC 118, format 2, 10-bit)` with HDR and "VERDE FRL link up"; picture and sound; a TV that can't do it falls back to 2160p60 |
| `vrr` (was `verde_vrr`) | VRR for TVs with HDMI VRR and a FreeSync range; off by default on VERDE since v3.5.21, not yet seen working | on an LG C6 the TV drops the picture about 2 s after every VRR setup; over TMDS the screen stays black until Steam's VRR is off. Reports from other TVs: the mode, SDR or HDR, and `dmesg \| grep -E 'VRR\|notify: 0x0[13]'` (the notify lines need `dyndbg="file drivers/ps5/hdmi* +p"` on the command line) |

Report per switch: console, TV model and its HDMI input, the mode, what the TV's signal info shows, and `ps5-report`'s SUMMARY line.

Game Mode follows the resolution and refresh rate chosen in Steam's display settings. A `-W`, `-H` or `-r` in `GAMESCOPECMD` (`~/.config/environment.d/`) overrides that choice, so 2160p120 can't be picked with one there.

## PS5 pairings in Linux

With a DualSense paired in the PS5 system and the loader of the release:
- Original PS5 and Slim (Linux-only address off by default): the controller connects in Linux without pairing, and in the PS5 system afterwards; `journalctl -b -u ps5-bt-import` reports the pairings.
- Pro (Linux-only address on by default, #73): the import is skipped, `ps5-bt-sync.json` is gone from the boot partition, a controller paired in Linux on its own profile reconnects.
- Original PS5 or Slim: `ps5-bt-address on` refuses (the Linux-only address is for the Pro only from v3.0).

DirectMesh (original PS5 and Slim, the session's Vulkan driver from v3.0): `ps5-directmesh status` says `on`; in Game Mode `sudo grep -h libvulkan_radeon /proc/$(pgrep -x gamescope-wl | head -1)/maps` names the system driver, `/usr/lib64/libvulkan_radeon.so`, because gamescope runs without DirectMesh; a D3D12 game that needs Mesh shaders starts; games that ran before still run. `vulkaninfo | grep -i mesh_shader` lists `VK_EXT_mesh_shader`; with `ps5-directmesh --system` in front it doesn't. A game that fails: try it with `ps5-directmesh --system %command%` and report both results. On a PS5 Pro nothing changes. A hang: `sudo dmesg | grep -iE "amdgpu|ring|timeout" | tail -20`.

What the loader dumps reaches Linux through the initrd: `ps5-report` lists it under Wi-Fi as
"from the loader via the initrd (/run/ps5)", the Wi-Fi firmware and, until it is imported, `ps5-bt-sync.json`. A PS5 Pro
shows 60 compute units on the first start after installing or updating.
