#!/bin/bash
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
check_contains() { if printf '%s' "$2" | grep -qF "$3"; then echo "ok   $1"; else echo "FAIL $1: missing '$3'"; fail=1; fi; }

# 1. finish-disk-image.sh and ps5-first-boot agree on 1 GB VRAM (0x40000000)
fdi_vram=$(grep -E 'echo 0x[0-9a-fA-F]+ > .*vram\.txt' "$ROOT/bootc/tools/finish-disk-image.sh" | grep -oE '0x[0-9a-fA-F]+' | head -1)
fb_vram=$(grep -E 'echo 0x[0-9a-fA-F]+ > .*vram\.txt' "$ROOT/bootc/system_files/usr/bin/ps5-first-boot" | grep -oE '0x[0-9a-fA-F]+' | head -1)
check "finish-disk-image.sh writes 1 GB vram.txt" "$fdi_vram" "0x40000000"
check "finish-disk-image.sh matches ps5-first-boot" "$fdi_vram" "$fb_vram"

# 2. 10-ps5.toml parses as valid TOML and retains ttm.pages_limit while pins.env pins pre-patch kernel
toml_ok=$(python3 - "$ROOT/bootc/system_files/usr/lib/bootc/kargs.d/10-ps5.toml" << 'PY'
import sys, tomllib
data = tomllib.load(open(sys.argv[1], "rb"))
print("ok" if isinstance(data.get("kargs"), list) and "ttm.pages_limit=2621440" in data["kargs"] else "bad")
PY
)
check "10-ps5.toml valid TOML keeping beta-safe ttm.pages_limit" "$toml_ok" "ok"

# 3. Kernel dynamic GTT patch wired into patches/series and guarded by CONFIG_X86_PS5
check_contains "patches/series wires ps5-dynamic-gtt.patch" "$(cat "$ROOT/patches/series")" "ps5-dynamic-gtt.patch"
ttm_patch=$(cat "$ROOT/patches/ps5-dynamic-gtt.patch")
check_contains "ps5-dynamic-gtt.patch touches ttm_device.c" "$ttm_patch" "drivers/gpu/drm/ttm/ttm_device.c"
check_contains "ps5-dynamic-gtt.patch guarded by CONFIG_X86_PS5" "$ttm_patch" "#ifdef CONFIG_X86_PS5"
check_contains "ps5-dynamic-gtt.patch reserves max(3.5 GiB, total_ram / 4)" "$ttm_patch" "7UL << (29 - PAGE_SHIFT)"

# 4. Both system RADV (26.3.1) and DirectMesh (26.2.1) carry the PS5 unified heap + HOST_CACHED patch
for p in "$ROOT/bootc/mesa/patches/0006-radv-ps5-unified-heap.patch" \
         "$ROOT/bootc/mesa/directmesh/0002-radv-ps5-unified-heap.patch"; do
    txt=$(cat "$p")
    base=$(basename "$p")
    check_contains "$base exposes RADV_PS5_UNIFIED_HEAP toggle" "$txt" "RADV_PS5_UNIFIED_HEAP"
    check_contains "$base gates HOST_CACHED hunk on radv_ps5_unified_heap" "$txt" "else if (radv_ps5_unified_heap(pdev) && visible_vram_index >= 0)"
    check_contains "$base preserves HOST_CACHED readback types" "$txt" "VK_MEMORY_PROPERTY_HOST_CACHED_BIT"
    check_contains "$base keys budget on RADV_HEAP_VRAM_VIS" "$txt" "pdev->heaps == RADV_HEAP_VRAM_VIS"
done

# 5. Shell syntax checks & ps5-report dynamic GTT parsing
check "finish-disk-image.sh passes bash -n" "$(bash -n "$ROOT/bootc/tools/finish-disk-image.sh" && echo ok || echo fail)" "ok"
check "ps5-report.sh passes bash -n" "$(bash -n "$ROOT/tools/ps5-report.sh" && echo ok || echo fail)" "ok"
check_contains "ps5-report.sh reads mem_info_gtt_total" "$(cat "$ROOT/tools/ps5-report.sh")" "mem_info_gtt_total"

exit $fail
