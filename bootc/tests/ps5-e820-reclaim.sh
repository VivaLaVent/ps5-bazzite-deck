#!/bin/bash
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
BIN="$ROOT/bootc/system_files/usr/bin/ps5-lowmem-reclaim"
PATCH="$ROOT/patches/ps5-e820-reclaim.patch"
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
check_contains() { if printf '%s' "$2" | grep -qF "$3"; then echo "ok   $1"; else echo "FAIL $1: '$2' missing '$3'"; fail=1; fi; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/proc" "$T/sys/bus/pci/devices/0000:20:00.0"
echo "0x1002" > "$T/sys/bus/pci/devices/0000:20:00.0/vendor"
echo "0x13fb" > "$T/sys/bus/pci/devices/0000:20:00.0/device"

# 1. Kernel patch & series checks
check_contains "patches/series wires ps5-e820-reclaim.patch" "$(cat "$ROOT/patches/series")" "ps5-e820-reclaim.patch"
ptxt=$(cat "$PATCH")
check_contains "patch uses standard a/ b/ diff headers" "$ptxt" "diff --git a/arch/x86/platform/ps5/ps5.c b/arch/x86/platform/ps5/ps5.c"
check_contains "patch adds opt-in early_param ps5_reclaim_lowmem" "$ptxt" 'early_param("ps5_reclaim_lowmem"'
check_contains "patch applies reclaim in x86_init.oem.arch_setup" "$ptxt" "x86_init.oem.arch_setup = ps5_arch_setup;"
check_contains "patch checks e820__mapped_all before converting" "$ptxt" "e820__mapped_all("
check_contains "patch syncs e820_table_kexec" "$ptxt" "e820_table_kexec"
check_contains "patch preserves lower 48 MiB starting at 0x04000000" "$ptxt" "0x04000000ULL"

# 2. Status when 0x04000000-0x3fffffff is reserved (stock base PS5)
cat > "$T/proc/iomem" << 'EOF'
00001000-0006ffff : System RAM
00100000-00ffffff : System RAM
40000000-5fffffff : System RAM
100000000-3efffffff : System RAM
EOF
echo "rootwait quiet" > "$T/proc/cmdline"
printf 'MemTotal:       13229056 kB\nMemAvailable:   9000000 kB\n' > "$T/proc/meminfo"
out=$(PS5_PROC_ROOT="$T/proc" PS5_SYS_ROOT="$T/sys" python3 "$BIN" status)
check_contains "reports reserved on stock base PS5" "$out" "reserved (960 MiB reclaimable"

# 3. Partial coverage (only upper 512 MiB) is NOT reported as full 960 MiB reclaim
cat > "$T/proc/iomem" << 'EOF'
00100000-00ffffff : System RAM
20000000-5fffffff : System RAM
EOF
out=$(PS5_PROC_ROOT="$T/proc" PS5_SYS_ROOT="$T/sys" python3 "$BIN" status)
check_contains "partial 512 MiB coverage still reports reserved" "$out" "reserved (960 MiB reclaimable"

# 4. Adjacent split intervals covering 0x04000000-0x3fffffff merge cleanly; last-wins & uppercase kstrtobool
cat > "$T/proc/iomem" << 'EOF'
04000000-1fffffff : System RAM
20000000-5fffffff : System RAM
100000000-3efffffff : System RAM
EOF
echo "rootwait ps5_reclaim_lowmem=0 ps5_reclaim_lowmem=YES" > "$T/proc/cmdline"
printf 'MemTotal:       14197760 kB\nMemAvailable:   10000000 kB\n' > "$T/proc/meminfo"
out=$(PS5_PROC_ROOT="$T/proc" PS5_SYS_ROOT="$T/sys" python3 "$BIN" status)
check_contains "split intervals + uppercase YES last-wins reports active" "$out" "active (+960 MiB"

echo "rootwait memmap=960M%64M-2+1" > "$T/proc/cmdline"
out=$(PS5_PROC_ROOT="$T/proc" PS5_SYS_ROOT="$T/sys" python3 "$BIN" status)
check_contains "memmap=960M%64M-2+1 reports active" "$out" "active (+960 MiB"

echo "rootwait ps5_reclaim_lowmem=1 ps5_reclaim_lowmem=0" > "$T/proc/cmdline"
out=$(PS5_PROC_ROOT="$T/proc" PS5_SYS_ROOT="$T/sys" python3 "$BIN" status)
check_contains "last-wins =0 reports already RAM rather than active" "$out" "already RAM (loader/PS5 Pro"

# 5. PS5 Pro with ps5_reclaim_lowmem=1 cleanly reports no-op
echo "0x13da" > "$T/sys/bus/pci/devices/0000:20:00.0/device"
echo "rootwait ps5_reclaim_lowmem=1" > "$T/proc/cmdline"
out=$(PS5_PROC_ROOT="$T/proc" PS5_SYS_ROOT="$T/sys" python3 "$BIN" status)
check_contains "PS5 Pro reports already RAM and no-op" "$out" "already RAM (PS5 Pro; ps5_reclaim_lowmem is a no-op"
echo "0x13fb" > "$T/sys/bus/pci/devices/0000:20:00.0/device"

# 6. Masked non-root /proc/iomem and missing /proc/iomem report unknown
cat > "$T/proc/iomem" << 'EOF'
00000000-00000000 : System RAM
00000000-00000000 : System RAM
EOF
out=$(PS5_PROC_ROOT="$T/proc" PS5_SYS_ROOT="$T/sys" python3 "$BIN" status)
check_contains "masked non-root /proc/iomem reports unknown" "$out" "unknown (run with sudo"
rm -f "$T/proc/iomem"
out=$(PS5_PROC_ROOT="$T/proc" PS5_SYS_ROOT="$T/sys" python3 "$BIN" status)
check_contains "missing /proc/iomem reports unknown" "$out" "unknown (run with sudo"

# 7. Verify exact non-multiple-of-32 size (35 MiB), >85% guard, invalid args, and bad subcommand rc=2
vout=$(PS5_PROC_ROOT="$T/proc" PS5_SYS_ROOT="$T/sys" python3 "$BIN" verify 35)
check_contains "verify 35 MiB checks all 35 MiB without truncation" "$vout" "35 MiB (8960 pages) checked, errors=0"

if PS5_PROC_ROOT="$T/proc" PS5_SYS_ROOT="$T/sys" python3 "$BIN" verify 9500 >/dev/null 2>&1; then
    echo "FAIL verify >85% MemAvailable should fail"; fail=1
else
    echo "ok   verify >85% MemAvailable refused"
fi

rc=0; PS5_PROC_ROOT="$T/proc" python3 "$BIN" verify 0 >/dev/null 2>&1 || rc=$?
check "verify 0 exits with code 2" "$rc" "2"
rc=0; PS5_PROC_ROOT="$T/proc" python3 "$BIN" verify abc >/dev/null 2>&1 || rc=$?
check "verify non-integer exits with code 2" "$rc" "2"
rc=0; PS5_PROC_ROOT="$T/proc" python3 "$BIN" bogus >/dev/null 2>&1 || rc=$?
check "bad subcommand exits with code 2" "$rc" "2"

# 8. ps5-report.sh syntax & non-interactive sudo -n hook
check "ps5-report.sh passes bash -n" "$(bash -n "$ROOT/tools/ps5-report.sh" && echo ok || echo fail)" "ok"
check_contains "ps5-report.sh uses sudo -n for ps5-lowmem-reclaim" "$(cat "$ROOT/tools/ps5-report.sh")" "sudo -n ps5-lowmem-reclaim status"

exit $fail
