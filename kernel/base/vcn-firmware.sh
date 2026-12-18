#!/bin/bash
# ps5_vcn.bin, the VCN firmware built into the kernel (CONFIG_EXTRA_FIRMWARE): AMD's Navi 10 VCN 2.0 firmware with
# two changes, because the PS5's SMU never answers the firmware's power requests and VCN would never come up.
#   0xfd2d   16 fe 0e -> f0 20 00   skip the wait for the SMU at boot
#   0x10977  8c 28    -> 3d f0      return from the runtime SMU helper without sending a request
# then the payload's CRC32 (header offset 0x1c) is recomputed. Only rev 9 (ENC 1.24, DEC 8, linux-firmware 20251125
# to 20260622) has these instructions at these offsets. Usage: vcn-firmware.sh OUTPUT
# The output must be byte-identical to rmux's ps5_vcn.bin; both checksums are checked.
set -euo pipefail
OUT=$1
TAG=20260622
SRC_SHA=ac5f2182b0ddee7a2886bf1239a47b4027becd0c37a1b0b6cac1f335393302c9
OUT_SHA=bbd15ab65e76178c2918e8224b6ab4ab1711f1b59d935ee131ab188a9712e596
T=$(mktemp); trap 'rm -f "$T"' EXIT
curl -fsSL -o "$T" "https://gitlab.com/kernel-firmware/linux-firmware/-/raw/$TAG/amdgpu/navi10_vcn.bin"
echo "$SRC_SHA  $T" | sha256sum -c --quiet - || { echo "navi10_vcn.bin from linux-firmware $TAG has changed"; exit 1; }
mkdir -p "$(dirname "$OUT")"
python3 -I - "$T" "$OUT" << 'PY'
import struct, sys, zlib
fw = bytearray(open(sys.argv[1], "rb").read())
for off, old, new in ((0xFD2D, b"\x16\xfe\x0e", b"\xf0\x20\x00"), (0x10977, b"\x8c\x28", b"\x3d\xf0")):
    assert fw[off:off + len(old)] == old, f"unexpected bytes at {off:#x}"
    fw[off:off + len(old)] = new
size, start = struct.unpack_from("<II", fw, 20)
assert start == 256 and start + size == len(fw), "unexpected payload layout"
struct.pack_into("<I", fw, 28, zlib.crc32(fw[start:]))
open(sys.argv[2], "wb").write(fw)
PY
echo "$OUT_SHA  $OUT" | sha256sum -c --quiet - || { echo "ps5_vcn.bin does not match the expected firmware"; exit 1; }
