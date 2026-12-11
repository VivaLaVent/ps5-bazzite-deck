#!/usr/bin/env bash
# Builds ps5-kexec-load and checks it re-appends the loader's PS5 Pro GPU firmware to the initrd as a valid newc
# archive (what a warm-kexec rollback hands the previous deployment). Skips cleanly without gcc or cpio.
set -uo pipefail
SRC=$(cd "$(dirname "$0")/.." && pwd)/image/kmods/ps5-kexec-load.c
command -v gcc >/dev/null || { echo "skip ps5-kexec-load: no gcc"; exit 0; }
command -v cpio >/dev/null || { echo "skip ps5-kexec-load: no cpio"; exit 0; }
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }

gcc -O2 -Wall -Wextra -o "$D/kxl" "$SRC" 2>"$D/cc.log"; check "compiles cleanly" "$? $(wc -l <"$D/cc.log")" "0 0"

mkdir -p "$D/fw/lib/firmware/amdgpu"
for p in ce me mec mec2 pfp rlc sdma sdma1; do printf 'FW-%s\n' "$p" > "$D/fw/lib/firmware/amdgpu/viola_$p.bin"; done
printf 'BASEINITRD13X' > "$D/base.img"   # 13 bytes: exercises base padding to a 4-byte boundary
printf 'root=UUID=aaa rw prev\n' > "$D/cmdline.txt"

PS5_KEXEC_DUMP=$D/out.img "$D/kxl" /bin/true "$D/base.img" "$D/cmdline.txt" "$D/fw"
check "dump mode exits 0 without kexec" "$?" 0
# base (13) + 3 pad = 16 bytes, then the appended cpio
mkdir -p "$D/ex"; ( cd "$D/ex" && dd if="$D/out.img" bs=1 skip=16 2>/dev/null | cpio -idm --quiet )
check "firmware present in the append" "$([ -f "$D/ex/usr/lib/firmware/amdgpu/viola_mec2.bin" ] && echo yes)" yes
check "firmware content round-trips" "$(cat "$D/ex/usr/lib/firmware/amdgpu/viola_sdma1.bin")" "FW-sdma1"
check "all eight firmware files appended" "$(find "$D/ex/usr/lib/firmware/amdgpu" -type f | wc -l)" 8
check "base initrd preserved at the front" "$(head -c 13 "$D/out.img")" "BASEINITRD13X"

# Missing firmware: no append, initrd handed through unchanged (no dump written, kexec would run).
rm "$D/fw/lib/firmware/amdgpu/viola_ce.bin"
PS5_KEXEC_DUMP=$D/out2.img "$D/kxl" /bin/true "$D/base.img" "$D/cmdline.txt" "$D/fw" 2>/dev/null
check "incomplete firmware: no append path taken (no dump)" "$([ -e "$D/out2.img" ] && echo wrote || echo none)" none

exit $fail
