# PS5 Low-GDDR6 E820 Reclaim Audit (`0x01000000–0x3fffffff`)

## Background

On Original and Slim PS5 consoles (16 GiB physical GDDR6), `soniciso1/ps5-linux-loader`
marks `0x01000000–0x3fffffff` (**1,008 MiB**) as `E820_TYPE_RESERVED` in
`shellcode_hv/boot_linux.c`, whereas on PS5 Pro the same range is exposed as
`E820_TYPE_RAM`.

On a base PS5 with a 1 GiB or 2 GiB `vram.txt` carveout, this reservation hides ~1 GiB
of physical GDDR6 from Linux (`ZONE_DMA32` is left at 973.6 MiB).

## Hardware Audit (Original PS5, GPU `1002:13fb`, FLAVA3 HDMI, NXP IW620)

Linux registers a 48 MiB RAM buffer resource at the bottom of the reserved window
(`0x01000000–0x03ffffff`). Leaving that lower 48 MiB reserved and reclaiming the upper
**960 MiB** (`0x04000000–0x3fffffff`) via `E820_TYPE_RESERVED -> E820_TYPE_RAM` was
tested incrementally on real hardware:

| Reclaimed Window | Size | `MemTotal` (2 GiB `vram.txt`) | `ZONE_DMA32` Present | Result |
|---|---:|---:|---:|---|
| Baseline (stock loader) | 0 MiB | 12,919 MiB | 973.6 MiB | Baseline |
| `0x20000000–0x3fffffff` | +512 MiB | 13,423 MiB | 1,485.6 MiB | Pass — 0 DMA/MCE/I/O errors; Wi-Fi, HDMI, Gamescope clean |
| `0x04000000–0x3fffffff` | **+960 MiB** | **13,865 MiB** | **1,933.6 MiB** (`495,015` pages) | **Pass** — `9,728 MiB` (`2,490,368` pages) read/write integrity test `errors=0`; NVMe `4,500 MiB/s`, Wi-Fi, HDMI, Gamescope clean, 0 failed units |

With a 1 GiB `vram.txt` (`0x40000000`), this brings usable Linux RAM to ~14.9 GiB
(+1 GiB VRAM = **~15.9 GiB** out of 16 GiB physical GDDR6).

## Safe Opt-In Usage

Because firmware-specific memory layout regressions have occurred in the past (e.g.,
PS5 Pro FW 12.00/13.60 in v3.3.1), `patches/ps5-e820-reclaim.patch` is **strictly opt-in**
(`ps5_reclaim_lowmem=1` on the kernel command line, off by default):

- Automatically checks `hardware_subarch == X86_SUBARCH_PS5` and verifies the entire
  `[0x04000000, 0x40000000)` window is currently `E820_TYPE_RESERVED` before converting
  it (safe no-op on PS5 Pro, where it is already `E820_TYPE_RAM`).
- Keeps `[0x01000000, 0x04000000)` (48 MiB) reserved.
- Verify on your console with `sudo ps5-lowmem-reclaim status` and
  `ps5-lowmem-reclaim verify`.
