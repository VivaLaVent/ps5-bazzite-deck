# Upstream review: ps5-linux/ps5-linux-patches

This kernel is built from rmux's patch set (`8de2aff`, the `rmux-*.patch` files, see `base/PROVENANCE.md`) and the
rest of our `patches/series`. It is
not rebased onto `ps5-linux/ps5-linux-patches`: the two forked from the same commit (`53809a3`, #66, 1 November
2026) and have since gone their own ways in the display stack, the CPU clock driver and most PS5 drivers. Instead,
each upstream commit is reviewed and either ported here as a patch of our own (credited to it), held with a
reason, or recorded as already covered.

The patch names below are the ones up to v3.5.25. Since v3.6 there is one patch per part of the console, and its message
lists the old ones it holds: `grep -l ps5-hpd-late kernel/patches/*/*.patch` finds where one went.

`tools/audit-upstream.sh` lists upstream commits after `UPSTREAM_REVIEWED` (`upstream.env`) every week. Review
them here, then move `UPSTREAM_REVIEWED` forward.

Decisions: **port** (bring the change into our code), **hold** (not now; the reason says when), **have** (our
tree already does it), **n/a** (does not apply to our tree).

| Upstream | Change | Decision | Notes |
|---|---|---|---|
| `fdc3eeb` #67 | HDMI FRL, 4:2:0 fallback, ALLM and bounded recovery on by default | hold | Our display stack is a different one; ALLM, 4:2:0 fallback and recovery policy are candidates for the display work |
| `495ea3d` #68 | Name the PS5 Pro (Viola) CPU | have | `patches/20-platform/ps5-viola-cpu-name.patch` |
| `f683ac4` #71 | MT7921 Bluetooth pairing and kexec; fan probe on all models | have | `ps5-bluetooth.patch`, `ps5-fan.patch` |
| `3c4b1b2` #72 | Automatic USB-C DisplayPort | port / hold | Ported (#251): `extra_device` and the PD vendors it tries (`ps5-usbc-dp-devices.patch`), no RGBA8888 planes (`ps5-no-rgba8888.patch`, gone since v3.6: Linux 7.3.11 can show them). Hold: starting by itself, the vendor search and hiding the empty HDMI output while USB-C is active |
| `5f6b5d3` #74 | VERDE HDMI limited to 8 bpc | have | `ps5-display.patch` keeps every PS5 connector at 8 bpc |
| `c5f999d` #75 | Linux 7.3.1; IW620 Bluetooth fixes | have | `ps5-bluetooth.patch`; we are on 7.3.11 |
| `7842e18` #77 | KFD TLB flush on GFX1013 | have | `ps5-gpu.patch`, `ps5-oberon-gpuvm-kfd-completion.patch` |
| `1496086` #78 | GPU sensors; fan table hand-over; Salina xHCI runtime PM | have / hold | Runtime-PM hold and shutdown hand-over: have. Sensors: hold for the telemetry calibration work. kexec table restore: to check |
| `b33e7c5` #81 | HDMI fixes, full-reset guard, RTC, VERDE switches, 7.3.3 | have / hold | Reset guard and read-only RTC: have. VERDE opt-ins: have (on our stack). HDMI plan fixes: hold with #67 |
| `1472828` #83 | Hangs, panics and error paths | port | ICC replies with IRQs off (power-off, restart), buzzer deadlock, SPCIe bind attributes and power button, xHCI error returns. Ported onto our SPCIe/ICC code |
| `5323246` #84 | MTS: VLAN-tagged receive | have | `patches/30-salina/ps5-mts-vlan-rx.patch` |
| `1f633ab`, `c8fe83a` | VERDE HDCP, hotplug guard, HDR EDID, FRL link check, MSA | have / hold | VERDE switches on our stack; the rest with #67 |
| `0f615dc` #87, `768f934` #90 | New cpufreq driver (core P-states through MP1); Slim model 0x48 | hold | Decided (DEC-CPUFREQ): our driver stays, because it sends through the checked MP1 ownership (HOST/BOOST, no P-state request until a Universal Mode exit is acknowledged, first-ACK defense), feeds the Oberon governor and telemetry, ranks the cores and keeps the Pro out. #87's per-core model (one policy per core, core masks, last-sent cache, every core at P0 before boost) is what GameOS does below Universal Mode and is the reference for per-core control in the governor work. 0x48 we have (`ps5_is_oberon()`). `ps5-core-pstate-query.patch` adds the per-core readout (0x0C) |
| `361baee` #97 | cpufreq: keep the per-core policies over CPU offline/online (rest mode) | n/a | Reviewed with DEC-CPUFREQ: our driver has one policy for all CPUs, so no policy is rebuilt with a sibling missing, and the clock owner forgets the last P-state after every suspend. Applies again with per-core policies |
| `e59a883` #89 | MT7921 firmware power saving off | have | `ps5-mt7921-no-fw-ps.patch` |
| `da36fbe` #92 | Fan hwmon reads from a cache | have | `ps5-fan.patch` |
| `e76b7d2` #95 | Experimental ACPI S3 (rest mode) | hold | Not only opt-in: starts the ACPI interpreter with an unrouted SCI, `acpi_disable_pci()`, keeps HDMI audio in D0, and patches the hypervisor with per-firmware offsets (11.20, 12.00, 13.20). Held until the S3 approach is decided |
| `faffc7a` #96 | S3 improvements, PS-button Bluetooth wake from rest, 13.60 offsets, wake beep and orange light bar in rest, fixes | port / hold | Ported (WP-P4F, `ps5-icc-transport.patch`): a lost ICC interrupt no longer makes every later request time out, and the notification work is always scheduled. Hold with #95 for the S3 decision: rest mode, Bluetooth wake (`icc_power_set_bt_wake`), MP3/PSP resume, the 13.60 offsets. MTS after a failed resume: have (WP-SAL, `ps5-ethernet-recovery.patch`): NAPI is disabled only while the interface is active, and a failed start is retried. Still to review: IW620 Bluetooth surviving idle suspend (Bluetooth program) |
| `1aef99c` #98 | USB-C port switched on again after rest mode | hold | Rest mode only: it belongs with the S3 decision. s2idle leaves the port powered (USB works after s2idle in every kit test), so nothing to do until rest mode |
| `770c0a6` #99 | S3 wake path reworked, fewer firmware offsets | hold | Rest mode only (every changed file is under `drivers/ps5/sleep/`): with #95 for the S3 decision |
| `56904f0` #101 | GPU reset and recovery | hold | Runs after our own reset steps (#118), but our clock gating blocks itself when the GPU hangs, so the reset would stop halfway. Needs forced hangs on a console |
| `88748eb` #102 | Unused hotplug sources at suspend | port | `ps5-hpd-suspend.patch` |
| `ec8fd5c` #103 | Pro front USB ports | port | `ps5-pro-usb-hotplug.patch` |
| `846e182` #104 | Flat picture at 4K on a cold start | port | `ps5-clock-switch-after-setup.patch`; our own fix at the first divider change does the same write, but only once before the first divider change |
| `3704b9d` #105 | Black screen after the screen saver, DPMS or a mode change | port | `ps5-keep-packet4.patch` |
| `4532ab5` #106 | Linux 7.3.8; Wi-Fi power saving off by default (Pro, MT7925: stalls of 0.9 s every 15 s) | have | We are on 7.3.11; the image switches Wi-Fi power saving off in NetworkManager |
| `542db16` #107 | Kexec handover off by default | have | `config/ps5.config` |
| `309a293` #108 | Clock on more system software versions | have | Our driver reads the correction on layouts it doesn't know, `ps5-rtc-two-years.patch` |
| `082b888` #109 | kexec into Linux, or through rest mode on request | port / hold / have | Ported: a display the HDMI chip reports before the GPU sees it (`ps5-hpd-late.patch`). Hold with #95 for the S3 decision: kexec through rest mode, GPU and MP3 setup after it, Bluetooth wake on the Slim. Leaving the RLC on for the SMU: not needed so far, our SMU answers after a warm restart (`ps5-oberon-telemetry-kexec.patch`). HDMI events off before a warm restart: have (#311) |
| `db26713` #110 | GPU clock gating and power readings on the base and the Pro; CPU idle no deeper than C1 | have / port later | Clock gating: have, on both. Power readings: have on the original; #110 shows where the Pro reports its CPU, GPU, SoC and auxiliary rails and how to start the reports, which our driver leaves out there. C1: ours uses C2 (`processor.ps5_c2=0` off); theirs found no saving from it, to be measured on ours |
| `b82746e` #111 | TSC marked reliable; no 1 ms poll of the Bluetooth USB controller; C2 idle allowed | have / hold | TSC: have, with `tsc=nowatchdog` in the image. C2: have since #222, with `moal pmqos=0`, which their base figure (778 to 16 mW of CPU power at idle) needs too; not measured here. Poll: off by default since v3.5.17, except on the Pro, whose Bluetooth was gone in the first release without it (#255). Theirs runs the Pro on the interrupt alone: hold: Delta keeps the poll there and wants it only until a controller is connected, as GameOS does |
| `4a985ce` #112 | Ethernet: receive through GRO | have | `mts_main.c` already uses `napi_gro_receive()` |
| `338ab55` #113 | Pro's Wi-Fi (MT7925): the driver follows the firmware's BlockAck sessions | port | Unchanged, `70-connectivity/ps5-mt7925-blockack.patch`. Compiled, not run here |
