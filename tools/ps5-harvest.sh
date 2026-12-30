#!/bin/bash
# ps5-harvest: one archive of what the project still needs to know about this console, mainly from the Slim and the
# Pro, to post with a bug report or when asked. Read-only: it changes no setting and writes only the archive.
# One command, no questions, about 2 minutes:  sudo ps5-harvest  (best after the console has slept and woken once)
#   --firmware X.XX  add the PS5 system software version (optional)
#   --quick          skip the 60 s idle sample and the controller sample
# Output: ps5-harvest-<model>-<UTC time>.tar.gz in the home folder (and on the Desktop if there is one),
# network and Bluetooth addresses masked as in ps5-report.
set -uo pipefail
[ "$(id -u)" = 0 ] || { echo "run it with sudo: sudo ps5-harvest"; exit 1; }
FW="" QUICK=0
while [ $# -gt 0 ]; do
    case "$1" in
        --firmware) FW=${2:-}; shift ;;
        --quick) QUICK=1 ;;
        *) echo "usage: sudo ps5-harvest [--firmware X.XX] [--quick]"; exit 2 ;;
    esac
    shift
done
U=${SUDO_USER:-$(id -un)}
H=$(getent passwd "$U" | cut -d: -f6)
MODEL=$(cat /sys/firmware/ps5/model 2>/dev/null || echo unknown)
NAME=ps5-harvest-$MODEL-$(date -u +%Y%m%dT%H%M%SZ)
W=$(mktemp -d); D=$W/$NAME; mkdir -p "$D"
trap 'rm -rf "$W"' EXIT
mask() { if command -v ps5-report >/dev/null; then ps5-report --mask; else cat; fi; }
klog() { journalctl -k -b "${1:-0}" --no-pager -o short-monotonic 2>/dev/null; }
section() { printf '\n== %s\n' "$1"; }
echo "ps5-harvest: collecting (about 2 minutes). Please leave the console alone until it says Done."
[ "$QUICK" = 0 ] && echo "A window with a spinning cube opens for a few seconds: that measures the GPU clock under load."

# The original console's ACPI tables under GameOS 13.60: a different hash is worth a look, not an error.
declare -A REF=(
    [FACP]=29ad15bbdf355e270607a6a9da154d3ccd862aca92bd071e22216f38e74f11d7
    [APIC]=32ae6aae06b9abb362912edef128ecbed5ee122264312e179f065cc7b7c490ad
    [DSDT]=cb1de5ab2988b6822cc5fd825312e466c2be75cea79ce1fb1518066b3de8f1b4
    [SSDT]=f28eb3b2db4511bb37bf5fbebc659b2a6c6428ffd3d45d238384f5dd1d916fd8
)

identity() {
    echo "harvest: $NAME"
    echo "kernel: $(uname -r)"
    echo "image: $(rpm-ostree status --booted 2>/dev/null | sed -n 's/^ *Version: //p' | head -1)"
    echo "system software: ${FW:-not given}"
    local f
    for f in /sys/firmware/ps5/*; do [ -f "$f" ] && echo "$(basename "$f"): $(cat "$f")"; done
    echo "cpu: $(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2-) microcode $(grep -m1 microcode /proc/cpuinfo | cut -d: -f2-)"
    echo "cmdline: $(cat /proc/cmdline)"
}

acpi() {
    klog | grep -E "ACPI compatibility|Interpreter enabled|Unable to start the ACPI|SCI \(IRQ9\)|ACPI_MTX|processor limited|ACPI: (FACP|APIC|DSDT|SSDT|CRAT|CDIT|IVRS) " ||
        echo "(no ACPI lines)"
    if [ ! -d /sys/firmware/acpi/tables ]; then
        echo "tables: not available (the ACPI interpreter is not running)"
        return
    fi
    mkdir -p "$D/acpi"
    local t f s
    for t in FACP APIC DSDT SSDT; do
        f=/sys/firmware/acpi/tables/$t
        [ -e "$f" ] || f=/sys/firmware/acpi/tables/${t}1
        [ -e "$f" ] || { echo "$t: missing"; continue; }
        cp "$f" "$D/acpi/$t.bin"
        s=$(sha256sum "$f" | cut -d' ' -f1)
        echo "$t $(stat -c %s "$f") bytes $s $([ "$s" = "${REF[$t]}" ] && echo "same as the original" || echo "differs from the original")"
    done
}

msrs() {
    # the idle and P-state MSRs DEC-IDLE and WP-PROGPU compare between models (read-only)
    modprobe msr 2>/dev/null
    python3 - << 'PYEOF'
import os, struct
regs = [(0xc0010055, "PStateCtl/C1E"), (0xc0010073, "CStateBaseAddr"), (0xc0010294, "CStatePolicy"),
        (0xc0010296, "CStateConfig"), (0xc0010064, "PStateDef0"), (0xc0010065, "PStateDef1"),
        (0xc0010066, "PStateDef2")]
for cpu in (0, 8):
    try:
        fd = os.open(f"/dev/cpu/{cpu}/msr", os.O_RDONLY)
    except OSError as e:
        print(f"cpu{cpu}: {e.strerror}")
        continue
    for reg, name in regs:
        try:
            print(f"cpu{cpu} {reg:#x} {name}: {struct.unpack('<Q', os.pread(fd, 8, reg))[0]:#018x}")
        except OSError as e:
            print(f"cpu{cpu} {reg:#x} {name}: {e.strerror}")
    os.close(fd)
PYEOF
}

idle() {
    local c=/sys/devices/system/cpu s
    echo "driver: $(cat $c/cpuidle/current_driver 2>/dev/null || echo none)"
    [ -d $c/cpu0/cpuidle ] || return
    for s in $c/cpu0/cpuidle/state*; do
        echo "$(basename "$s") $(cat "$s/name") latency=$(cat "$s/latency")us disable=$(cat "$s/disable")"
    done
}

idle_sample() {
    local c=/sys/devices/system/cpu s n
    [ -d $c/cpu0/cpuidle ] || { echo "no idle states to sample"; return; }
    snap() { for s in $c/cpu0/cpuidle/state*; do n=$(basename "$s")
        echo "$n $(cat $c/cpu*/cpuidle/"$n"/usage | awk '{s+=$1} END {print s}') $(cat $c/cpu*/cpuidle/"$n"/time | awk '{s+=$1} END {print s}')"; done; }
    snap > "$W/i0"
    echo "  measuring idle for 60 s..." >&2
    sleep 60
    snap > "$W/i1"
    local cpus; cpus=$(nproc)
    join "$W/i0" "$W/i1" | awk -v n="$cpus" '{printf "%s entries=%d share=%.1f%% of %d CPUs x 60 s\n", $1, $4-$2, ($5-$3)/(n*600000), n}'
}

xhci_sample() {
    # Salina xHCI (the internal Bluetooth link) interrupts with a controller connected: MSI only, and a poller on the Pro.
    # A connected controller sends reports all the time, so nobody needs to press anything.
    if [ -z "$(bluetoothctl devices Connected 2>/dev/null)" ]; then
        echo "no Bluetooth device connected: sample skipped"
        return
    fi
    grep -E "xhci|40:00.6" /proc/interrupts | awk '{s=0; for (i=2;i<=NF;i++) if ($i ~ /^[0-9]+$/) s+=$i; else break; print $1, s, $NF}' > "$W/x0"
    echo "  measuring the Bluetooth controller link for 20 s..." >&2
    sleep 20
    grep -E "xhci|40:00.6" /proc/interrupts | awk '{s=0; for (i=2;i<=NF;i++) if ($i ~ /^[0-9]+$/) s+=$i; else break; print $1, s, $NF}' > "$W/x1"
    join "$W/x0" "$W/x1" | awk '{printf "irq %s %s: %d in 20 s\n", $1, $3, $4-$2}'
    cat /sys/module/xhci_hcd/parameters/salina_poll 2>/dev/null | sed 's/^/salina_poll=/'
    # On the Pro a poller runs beside the MSI: "found" counts the events it saw before the MSI had handled them.
    cat /sys/kernel/debug/usb/xhci/*/ps5_salina_poller 2>/dev/null | sed 's/^/poller /'
}

gpu_sample() {
    # one line per amdgpu sensor device: GPU load, GPU clock, memory clock, temperature, and the governor's clock
    local h f v
    for h in /sys/class/hwmon/hwmon*; do
        [ "$(cat "$h/name" 2>/dev/null)" = amdgpu ] || continue
        printf '%s %s busy=%s%%' "$1" "$(basename "$h")" "$(cat "$h/device/gpu_busy_percent" 2>/dev/null || echo '?')"
        for f in freq1_input freq2_input temp1_input; do
            if [ ! -e "$h/$f" ]; then v="not there"; else v=$(cat "$h/$f" 2>/dev/null) || v="no reading"; fi
            printf ' %s=%s' "$f" "$v"
        done
        printf ' governor=%s\n' "$(cat /sys/class/devfreq/*ps5-gpufreq*/cur_freq 2>/dev/null)"
    done
}

gpu_load() {
    # a spinning cube in the desktop session, not held to the display's rate, so that the GPU clock has to rise
    local t
    t=$(command -v vkcube) || { echo "clock under load: vkcube is not in this image"; return; }
    [ -n "${DISPLAY:-}" ] || { echo "clock under load: not run from a terminal on the desktop"; return; }
    runuser -u "$U" -- env XDG_RUNTIME_DIR="/run/user/$(id -u "$U")" timeout -k 2 8 \
        "$t" --present_mode 0 --width 1920 --height 1080 > "$W/cube" 2>&1 &
    local pid=$!
    sleep 2
    for _ in 1 2 3 4 5; do gpu_sample load; sleep 1; done
    wait "$pid"
    # 124 is timeout ending it, as meant; anything else is vkcube giving up by itself
    [ $? = 124 ] || { echo "vkcube stopped by itself:"; tail -3 "$W/cube"; }
}

gpu_clock() {
    # what overlays read, idle and under load; then every clock asked for since boot, and MP1's record on Oberon
    local h f
    for _ in 1 2 3; do gpu_sample idle; sleep 1; done
    for h in /sys/class/hwmon/hwmon*; do
        [ "$(cat "$h/name" 2>/dev/null)" = amdgpu ] || continue
        [ -e "$h/device/pp_dpm_sclk" ] && sed 's/^/pp_dpm_sclk /' "$h/device/pp_dpm_sclk" 2>&1
    done
    [ "$QUICK" = 0 ] && gpu_load
    for f in /sys/class/devfreq/*ps5-gpufreq*/trans_stat; do
        [ -r "$f" ] && { echo "clocks asked for since boot (last column: ms at each):"; cat "$f"; }
    done
    grep -E '^(owner|faulted|gpu_requested_mhz|gfx_clock_)' /sys/kernel/debug/ps5_mp1/clock_policy 2>/dev/null || echo "(no MP1 clock record)"
}

mem_counters() {
    # every memory channel's performance monitor registers, twice, 2 s apart: GameOS puts the memory clock counter at
    # another offset on the Slim (F-051); the word that gains about 1.75 billion a second is it. On the Pro it is known
    # (0xd04, about 2.24 billion a second) and freq2_input above should say the same
    local r=/sys/kernel/debug/ps5_umc/registers h
    for h in /sys/class/hwmon/hwmon*; do
        [ "$(cat "$h/name" 2>/dev/null)" = amdgpu ] && echo "freq2_input $(cat "$h/freq2_input" 2>&1 | tail -1)"
    done
    [ -r $r ] || { echo "(no memory controller registers)"; return; }
    cat $r > "$D/umc-registers-1.txt"; sleep 2; cat $r > "$D/umc-registers-2.txt"
    echo "umc-registers-1.txt and -2.txt: umc, channel, time in ns, then the words from 0xd00 up"
}

rtc() {
    echo "system time (UTC): $(date -u '+%F %T')"
    timedatectl show -p NTPSynchronized 2>/dev/null
    echo "RTC (hwclock -r):  $(hwclock -r --utc 2>&1)"
    cat /sys/class/rtc/rtc0/name 2>/dev/null | sed 's/^/rtc0: /'
    klog | grep -iE "ps5_rtc|rtc.*(layout|registry|correction)" || echo "(no RTC lines)"
}

{
    section "identity"; identity
    section "ACPI"; acpi
    section "CPU idle"; idle
    section "MSRs"; msrs
    section "BAPM, MP1 and telemetry"
    klog | grep -E "mp1: |BAPM|PS5: SMU firmware|CPU clock control|ps5-gpufreq|cpufreq" | head -40
    section "GPU"
    klog | grep -E "CG harvest|PS5 GFX CG|GFX CG trial|CG profile|Viola|PS5 Pro|WGPs|RLC reinit|SMU is initialized" | head -80
    echo "ring and reset problems:"
    klog | grep -E "ring .* timeout|GPU reset|soft recover|page fault" | head -20 | grep . || echo "none"
    section "GPU clock"; gpu_clock
    section "Memory clock and counters"; mem_counters
    section "PCI host bridge windows and BARs"
    klog | grep -E "host bridge window|PS5: .*window|BAR [0-9]+: (no space|failed)|can't claim|resource .* conflict" | head -60
    section "Wi-Fi and Bluetooth"
    lspci -nn | grep -iE "network|wireless"
    lsusb 2>/dev/null | grep -viE "hub"
    for u in ps5-stage-firmware ps5-wifi-repair ps5-bt-revive ps5-bt-pro-addr; do
        echo "$u: $(systemctl show -p ActiveState,Result,ConditionResult --value "$u.service" 2>/dev/null | paste -sd' ')"
    done
    nmcli -t -f DEVICE,TYPE,STATE device 2>/dev/null
    rfkill list 2>/dev/null
    klog | grep -iE "bluetooth|btusb|mt79|moal|wlan" | tail -30
    section "RTC"; rtc
    section "sleep (this boot)"
    klog | grep -iE "PM: suspend|s2idle|PM: resume" | tail -20 | grep . || echo "(this console has not slept since it started)"
    section "machine checks"
    klog | grep -iE "mce|machine check|hardware error" | tail -20
    section "problems this boot"
    klog | grep -iE "error|fail|warn|bug:|oops|call trace" | grep -vE "overlayfs|kdeconnect|SysFail" | tail -60
} > "$D/summary.txt" 2>&1

if [ "$QUICK" = 0 ]; then
    { section "idle sample"; idle_sample; section "Salina xHCI sample"; xhci_sample; } >> "$D/summary.txt" 2>&1
fi
echo "  saving logs and the ps5-report..."
klog 0 > "$D/kernel.log"
klog -1 > "$D/kernel-previous-boot.log"
[ -s "$D/kernel-previous-boot.log" ] || rm -f "$D/kernel-previous-boot.log"
lspci -nnk > "$D/lspci.txt" 2>&1
lspci -nnvv 2>/dev/null | grep -v "Serial Number" > "$D/lspci-vv.txt"
grep -E "xhci|40:00|amdgpu|nvme|mt79|moal" /proc/interrupts > "$D/interrupts.txt"
cat /proc/iomem > "$D/iomem.txt"
command -v ps5-report >/dev/null && ps5-report > "$D/ps5-report.txt" 2>&1 < /dev/null

for f in "$D"/*.txt "$D"/*.log; do [ -f "$f" ] && mask < "$f" > "$f.m" && mv "$f.m" "$f"; done
OUT=$H/$NAME.tar.gz
tar -C "$W" -czf "$OUT" "$NAME" && chown "$U": "$OUT" || { echo "could not save the archive in $H"; exit 1; }
if [ -d "$H/Desktop" ]; then cp "$OUT" "$H/Desktop/" && chown "$U": "$H/Desktop/$NAME.tar.gz"; fi
echo
echo "Done. Saved $OUT"
[ -d "$H/Desktop" ] && echo "     (a copy is on the Desktop: $NAME.tar.gz)"
echo "Send that one file to whoever asked for it. Network and Bluetooth addresses in it are masked."
