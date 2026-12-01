#!/bin/bash
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
BIN="$ROOT/bootc/system_files/usr/bin/ps5-stream-check"
CONF="$ROOT/bootc/system_files/usr/lib/environment.d/20-ps5-streaming.conf"
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
has()   { if printf '%s' "$2" | grep -qF "$3"; then echo "ok   $1"; else echo "FAIL $1: missing '$3'"; fail=1; fi; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/sys/block/nvme0n1/queue" "$T/sys/devices/system/clocksource/clocksource0" "$T/proc/sys/kernel" "$T/dev" "$T/bin"
echo "[none] mq-deadline kyber" > "$T/sys/block/nvme0n1/queue/scheduler"
echo "256" > "$T/sys/block/nvme0n1/queue/read_ahead_kb"
echo "tsc" > "$T/sys/devices/system/clocksource/clocksource0/current_clocksource"
echo "0" > "$T/proc/sys/kernel/io_uring_disabled"
touch "$T/dev/ntsync"

run_status() {
    PATH="$T/bin:$PATH" PS5_SYS_ROOT="$T/sys" PS5_PROC_ROOT="$T/proc" PS5_DEV_ROOT="$T/dev" \
        PS5_STREAMING_ENV="$CONF" MESA_SHADER_CACHE_MAX_SIZE="${1:-}" python3 "$BIN" status
}

# Modern vulkaninfo (no _BIT suffix) + CPU/lavapipe GPU that must be ignored
cat > "$T/bin/vulkaninfo" << 'EOF'
#!/bin/sh
cat << 'OUT'
GPU0:
	deviceType = PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU
	VK_EXT_external_memory_host : extension revision 1
	queueProperties[0]:
		queueFlags = QUEUE_GRAPHICS | QUEUE_COMPUTE | QUEUE_TRANSFER
		queueCount = 1
	queueProperties[1]:
		queueFlags = QUEUE_COMPUTE | QUEUE_TRANSFER | QUEUE_SPARSE_BINDING
		queueCount = 4
GPU1:
	deviceType = PHYSICAL_DEVICE_TYPE_CPU
	VK_EXT_external_memory_host : extension revision 1
	queueProperties[0]:
		queueFlags = QUEUE_COMPUTE
		queueCount = 2
OUT
EOF
chmod +x "$T/bin/vulkaninfo"

has "20-ps5-streaming.conf preserves user override" "$(cat "$CONF")" 'MESA_SHADER_CACHE_MAX_SIZE=${MESA_SHADER_CACHE_MAX_SIZE:-8G}'

out=$(run_status "")
has "nvme0n1 none + 256k" "$out" "nvme0n1(sched=none,ra=256k)"
has "ntsync=yes" "$out" "ntsync=yes"
has "io_uring=on" "$out" "io_uring=on"
has "configured shader_cache=8G" "$out" "shader_cache=8G (configured)"
has "4 HW async compute queues (CPU ignored)" "$out" "async_compute_queues=4"
has "VK_EXT_external_memory_host=yes" "$out" "ext_memory_host=yes"
has "clocksource=tsc" "$out" "clocksource=tsc"

echo "1" > "$T/proc/sys/kernel/io_uring_disabled"
out=$(run_status "16G")
has "session env override takes precedence" "$out" "shader_cache=16G,"
has "io_uring=privileged-only" "$out" "io_uring=privileged-only"

# CPU-only (lavapipe) must report 0 / no; failing vulkaninfo must report n/a
printf '#!/bin/sh\nprintf "GPU0:\n\tdeviceType = PHYSICAL_DEVICE_TYPE_CPU\n\tVK_EXT_external_memory_host\n\tqueueProperties[0]:\n\t\tqueueCount = 2\n\t\tqueueFlags = QUEUE_COMPUTE\n"\n' > "$T/bin/vulkaninfo"
out=$(run_status "")
has "CPU-only reports 0 HW queues" "$out" "async_compute_queues=0"
has "CPU-only reports ext_memory_host=no" "$out" "ext_memory_host=no"

printf '#!/bin/sh\nexit 1\n' > "$T/bin/vulkaninfo"
out=$(run_status "")
has "failing vulkaninfo reports n/a queues" "$out" "async_compute_queues=n/a"
has "failing vulkaninfo reports n/a ext_host" "$out" "ext_memory_host=n/a"

# Bench + argument validation + ps5-report integration
brc=0; bout=$(python3 "$BIN" bench "$T" 2>&1) || brc=$?
check "bench exits 0" "$brc" "0"
has "bench reads 64.0 MiB" "$bout" "64.0 MiB seq read in"
rc=0; python3 "$BIN" bench "$T/missing" >/dev/null 2>&1 || rc=$?
check "bench missing dir exits 1" "$rc" "1"
rc=0; python3 "$BIN" --bad >/dev/null 2>&1 || rc=$?
check "bad arg exits 2" "$rc" "2"
rc=0; python3 "$BIN" status extra >/dev/null 2>&1 || rc=$?
check "extra arg exits 2" "$rc" "2"
check "ps5-report.sh passes bash -n" "$(bash -n "$ROOT/tools/ps5-report.sh" && echo ok || echo fail)" "ok"
has "ps5-report.sh calls ps5-stream-check" "$(cat "$ROOT/tools/ps5-report.sh")" "ps5-stream-check status"

exit $fail
