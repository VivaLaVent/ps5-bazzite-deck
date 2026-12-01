#!/bin/bash
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BIN="$ROOT/system_files/usr/bin/ps5-game-isolate"
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
check_contains() { if printf '%s' "$2" | grep -qF "$3"; then echo "ok   $1"; else echo "FAIL $1: '$2' missing '$3'"; fail=1; fi; }

wait_for() {
    local desc=$1 cmd=$2 expect=$3 i
    for i in $(seq 1 40); do
        if [ "$(eval "$cmd")" = "$expect" ]; then
            echo "ok   $desc"
            return 0
        fi
        sleep 0.1
    done
    echo "FAIL $desc: timed out waiting for '$expect' (got '$(eval "$cmd")')"
    fail=1
}

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# Fake sysfs: Zen 2 8C/16T (siblings 0,8 .. 7,15), cpufreq policy0, sched_ext disabled
setup_sys() {
    rm -rf "$T/sys" "$T/proc" "$T/run" "$T/etc" "$T/bin" "$T/scx.log"
    mkdir -p "$T/sys/devices/system/cpu/cpufreq/policy0" "$T/sys/kernel/sched_ext/root" \
             "$T/proc" "$T/run/user/1000" "$T/etc" "$T/bin"
    echo "0-15" > "$T/sys/devices/system/cpu/online"
    for c in $(seq 0 7); do
        s=$((c + 8))
        mkdir -p "$T/sys/devices/system/cpu/cpu$c/topology" "$T/sys/devices/system/cpu/cpu$s/topology"
        echo "$c,$s" > "$T/sys/devices/system/cpu/cpu$c/topology/thread_siblings_list"
        echo "$c,$s" > "$T/sys/devices/system/cpu/cpu$s/topology/thread_siblings_list"
    done
    echo "schedutil" > "$T/sys/devices/system/cpu/cpufreq/policy0/scaling_governor"
    echo "schedutil performance powersave" > "$T/sys/devices/system/cpu/cpufreq/policy0/scaling_available_governors"
    echo "disabled" > "$T/sys/kernel/sched_ext/state"

    cat > "$T/bin/scxctl" << 'EOF'
#!/bin/sh
echo "$@" >> "$MOCK_SCX_LOG"
case "$1" in
    get) echo "${MOCK_SCX_STATE:-no scx scheduler running}" ;;
    start) echo "started" ;;
    stop) echo "stopped" ;;
esac
EOF
    chmod +x "$T/bin/scxctl"
}

add_proc() {
    local pid=$1 comm=$2 uid=$3 cmd=$4 rss=${5:-524288}
    mkdir -p "$T/proc/$pid"
    printf '%s\n' "$comm" > "$T/proc/$pid/comm"
    printf 'Uid:\t%s\t%s\t%s\t%s\nGid:\t%s\t%s\t%s\t%s\nVmRSS:\t%s kB\n' \
        "$uid" "$uid" "$uid" "$uid" "$uid" "$uid" "$uid" "$uid" "$rss" > "$T/proc/$pid/status"
    printf '%s' "$cmd" | tr ' ' '\0' > "$T/proc/$pid/cmdline"
}

run_iso() {
    PATH="$T/bin:$PATH" \
    MOCK_SCX_LOG="$T/scx.log" \
    PS5_GAME_ISOLATE_CONF="$T/etc/game-isolate.conf" \
    PS5_GAME_ISOLATE_OFF="$T/etc/game-isolate-off" \
    PS5_PERF_CONF="$T/etc/perf.conf" \
    PS5_PROC_ROOT="$T/proc" \
    PS5_SYS_ROOT="$T/sys" \
    PS5_RUN_ROOT="$T/run" \
    PS5_GAME_ISOLATE_STATE="$T/run/state" \
    PS5_GAME_ISOLATE_LOCK="$T/run/lock" \
    python3 "$BIN" "$@"
}

# 1. Status & topology discovery (last physical core = 7,15); idle pv-adverb & wineserver do NOT trigger
setup_sys
add_proc 1998 wineserver 1000 "/opt/proton/bin/wineserver"
add_proc 1999 pv-adverb 1000 "/var/home/ps5/.local/share/Steam/pressure-vessel/pv-adverb --srt-logger"
out=$(run_iso status)
check_contains "status shows stopped before daemon starts" "$out" "ps5-game-isolate: on (stopped)"
check_contains "discovers last Zen 2 SMT core 7,15" "$out" "housekeeping CPUs: 7,15"
check_contains "reads governor schedutil" "$out" "governor: schedutil"
run_iso apply >/dev/null
check_contains "pv-adverb and wineserver alone do not trigger game detection" "$(cat "$T/run/state")" '"game": "manual"'
run_iso restore >/dev/null
check_contains "restore resets state to idle" "$(run_iso status)" "ps5-game-isolate: on (idle)"

# 2. Apply & restore with Steam game + steamwebhelper (including non-schedutil saved governor + scxctl stop)
setup_sys
echo "powersave" > "$T/sys/devices/system/cpu/cpufreq/policy0/scaling_governor"
add_proc 2001 steamwebhelper 1000 "/usr/bin/steamwebhelper" 600000
add_proc 2002 steamwebhelper 1000 "/usr/bin/steamwebhelper" 400000
add_proc 3001 reaper 1000 "/home/u/.steam/reaper SteamLaunch AppId=1091500 -- game"
run_iso apply >/dev/null
check "governor switched to performance" "$(cat "$T/sys/devices/system/cpu/cpufreq/policy0/scaling_governor")" "performance"
check_contains "steamwebhelper pinned to 7,15 in state" "$(cat "$T/run/state")" '"pinned_cpus": "7,15"'
check_contains "scxctl started lavd gaming" "$(cat "$T/scx.log")" "start -s lavd -m gaming"
check_contains "state tracks steam appid" "$(cat "$T/run/state")" '"game": "steam:1091500"'

run_iso restore >/dev/null
check "governor restored to exact saved powersave" "$(cat "$T/sys/devices/system/cpu/cpufreq/policy0/scaling_governor")" "powersave"
check_contains "restore stops scxctl" "$(cat "$T/scx.log")" "stop"
check_contains "restore clears pinned_cpus" "$(cat "$T/run/state")" '"pinned_cpus": ""'

# 3. Daemon lifecycle: enter game, reject concurrent apply, debounce exit, restore all state cleanly
setup_sys
printf 'POLL_INTERVAL=0.2 # fast test poll\nEXIT_DEBOUNCE=0.3\n' > "$T/etc/game-isolate.conf"
add_proc 2001 steamwebhelper 1000 "/usr/bin/steamwebhelper" 600000
add_proc 3001 reaper 1000 "/home/u/.steam/reaper SteamLaunch AppId=1245620 -- eldenring"
run_iso daemon >/dev/null &
dpid=$!
wait_for "daemon switches governor on game start" "cat '$T/sys/devices/system/cpu/cpufreq/policy0/scaling_governor'" "performance"
if run_iso apply >/dev/null 2>&1; then
    echo "FAIL manual apply should be refused while daemon holds lock"
    fail=1
else
    echo "ok   manual apply refused while daemon holds lock"
fi
rm -rf "$T/proc/3001"
wait_for "daemon restores governor after game exit" "cat '$T/sys/devices/system/cpu/cpufreq/policy0/scaling_governor'" "schedutil"
check_contains "daemon stops scxctl on game exit" "$(cat "$T/scx.log")" "stop"
kill -TERM "$dpid" 2>/dev/null || true
wait "$dpid" 2>/dev/null || true

# 4. PS5 Pro (no cpufreq) + 15-char wine64-preloade with rewritten Windows argv[0] + pre-existing scx untouched
setup_sys
rm -rf "$T/sys/devices/system/cpu/cpufreq"
echo "enabled" > "$T/sys/kernel/sched_ext/state"
echo "rusty" > "$T/sys/kernel/sched_ext/root/ops"
add_proc 3002 wine64-preloade 1000 'C:\Games\Game\game.exe'
MOCK_SCX_STATE="running rusty" run_iso apply >/dev/null
check_contains "detects 15-char wine64-preloade with rewritten argv[0]" "$(cat "$T/run/state")" '"game": "wine:wine64-preloade"'
check "PS5 Pro status reports firmware governor" "$(run_iso status | grep -o 'governor: n/a (firmware)')" "governor: n/a (firmware)"
check "pre-existing scx scheduler not overridden" "$(grep -c '^start' "$T/scx.log" || true)" "0"

# 5. parse_reclaimable_vmas handles [anon:glibc malloc], [heap], and skips file-backed/shared VMAs
vma_out=$(python3 - "$BIN" << 'PY'
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("ps5_iso", sys.argv[1])
spec = importlib.util.spec_from_loader("ps5_iso", loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)
maps = "\n".join([
    "10000000-10100000 rw-p 00000000 00:00 0",
    "20000000-20020000 rw-p 00000000 00:00 0                          [heap]",
    "30000000-30040000 rw-p 00000000 00:00 0                          [anon:glibc malloc]",
    "40000000-40100000 rw-s 00000000 00:01 1234                       /memfd:shared",
    "50000000-50100000 r--p 00000000 fd:00 99                         /usr/lib64/libc.so.6",
    "60000000-60004000 rw-p 00000000 00:00 0",
])
vmas = mod.parse_reclaimable_vmas(maps)
print(len(vmas), [hex(a) for a, _ in vmas])
PY
)
check "parse_reclaimable_vmas matches anon, heap, and [anon:glibc malloc]" "$vma_out" "3 ['0x10000000', '0x20000000', '0x30000000']"

# 6. Off flag disables isolation
touch "$T/etc/game-isolate-off"
check_contains "off flag reported in status" "$(run_iso status)" "ps5-game-isolate: off"

# 7. Static checks for sysctl, udev, and unit files
check_contains "sysctl disables swap readahead" "$(cat "$ROOT/system_files/usr/lib/sysctl.d/99-ps5-console.conf")" "vm.page-cluster = 0"
check_contains "nvme udev rule matches block subsystem" "$(cat "$ROOT/system_files/usr/lib/udev/rules.d/99-ps5-nvme.rules")" 'SUBSYSTEM=="block"'
check_contains "nvme udev rule sets scheduler none" "$(cat "$ROOT/system_files/usr/lib/udev/rules.d/99-ps5-nvme.rules")" 'ATTR{queue/scheduler}="none"'
check "service has no multi-user.target After= loop" "$(grep -c 'After=.*multi-user.target' "$ROOT/system_files/usr/lib/systemd/system/ps5-game-isolate.service" || true)" "0"

exit $fail
