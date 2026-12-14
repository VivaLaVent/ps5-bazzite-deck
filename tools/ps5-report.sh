#!/bin/bash
# the filters the saved file goes through: functions, because the script is also run as bash <(curl ...), which
# can't be read a second time; --mask, --edid and --kargs run one on its own for tests/props
# Bluetooth and network addresses keep their maker part only (#121), however they are written: aa:bb:..,
# BlueZ's dev_AA_BB_.. and aa-bb-..; also the terminal's colours and icon glyphs
mask() { python3 -c '
import re, sys
t = sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
t = re.sub(r"\x1b\[[0-9;]*m", "", t)
t = re.sub(r"([0-9A-Fa-f]{2}([:_-])[0-9A-Fa-f]{2}\2[0-9A-Fa-f]{2}\2)[0-9A-Fa-f]{2}\2[0-9A-Fa-f]{2}\2[0-9A-Fa-f]{2}",
           lambda m: m.group(1) + "xx" + m.group(2) + "xx" + m.group(2) + "xx", t)
t = re.sub("[-\U000f0000-\U000ffffd] ", "", t)
sys.stdout.buffer.write(t.encode("utf-8", "surrogateescape"))'; }
# the display without its serial number (bytes 12-15 and its serial text), the checksum corrected (#121)
edid() { python3 -c '
import base64, sys
e = bytearray(sys.stdin.buffer.read())
if len(e) >= 128:
    e[12:16] = bytes(4)
    for i in range(54, 126, 18):
        if e[i:i + 3] == bytes(3) and e[i + 3] == 0xff:
            e[i + 5:i + 18] = b"\n" + b" " * 12
    e[127] = -sum(e[:127]) & 0xff
print(base64.b64encode(bytes(e)).decode())'; }
# the kernel options changed on this console. One kargs.d entry can hold several ("quiet rhgb", Bazzite's), and a
# value changed on purpose counts as there, the way ps5-kargs-restore sees it
kargs() { python3 - "$@" << 'PYEOF'
import glob, shlex, sys, tomllib
base = [k for f in sorted(glob.glob(sys.argv[1] + "/*.toml")) for e in tomllib.load(open(f, "rb")).get("kargs", [])
        for k in shlex.split(e)]
cmd = open(sys.argv[2]).read().split()
key = lambda k: k.partition("=")[0]
own = ("root=", "boot=", "ostree=", "console=", "ps5_gpufreq.temp_limit=")
extra = [t for t in cmd if t not in base and t != "rw" and not t.startswith(own)]
print("  kernel options added: " + (" ".join(extra) or "none"))
# an upgrade with rpm-ostree instead of bootc doesn't apply the image's own arguments (#112)
missing = [k for k in dict.fromkeys(base) if k not in cmd
           and not (sum(key(b) == key(k) for b in base) == 1 and any(key(t) == key(k) for t in cmd))]
if missing:
    print("  image kernel options missing: " + " ".join(missing))
    print("    (removed on purpose? if not: sudo rpm-ostree kargs " + " ".join("--append-if-missing=" + k for k in missing) + ")")
PYEOF
}
case "${1:-}" in --mask) mask; exit ;; --edid) edid; exit ;; --kargs) shift; kargs "$@"; exit ;; esac
OUT=~/ps5-report-$(date +%Y%m%d-%H%M).txt
sudo -v < /dev/tty || true
# one source, or every line counts twice: dmesg while it still has the boot's start, else the journal
KLOG=$(sudo dmesg 2>/dev/null)
grep -q 'Linux version' <<< "$KLOG" || KLOG=$(sudo journalctl -k -b --no-pager -o cat 2>/dev/null | grep -v '^-- No entries --$')
k() { printf '%s\n' "$KLOG"; }
last() { sed 's/^\[ *[0-9.]*\] //' | uniq -c | sed 's/^ *1 /  /' | tail -"$1"; }
PCI=$(lspci -n 2>/dev/null); USB=$(lsusb 2>/dev/null)
has() { grep -qi "$2" <<< "$1"; }

if has "$PCI" '1002:13d[ac]'; then MODEL="PS5 Pro"
elif has "$PCI" '1002:13db' || has "$USB" '0e8d:3603' || has "$PCI" '14c3:'; then MODEL="PS5 Slim"
elif has "$USB" '1286:2059' || has "$PCI" '1b4b:2b56'; then MODEL="PS5 (original)"
else MODEL="PS5 (unknown model)"; fi
GPU=$(grep -o -i -m1 '1002:13d[a-c]\|1002:13f[9a-e]\|1002:143f' <<< "$PCI")
HDMI=$(k | grep -o -m1 'HDMI IC Type \[[A-Z0-9]*\]' | tr -d '[]' | awk '{print $4}')
if has "$USB" '1286:2059' || has "$PCI" '1b4b:2b56'; then
  WIRELESS="NXP IW620 (Wi-Fi 1b4b:2b56, Bluetooth 1286:2059)"
else
  WID=$(grep -o -i -m1 '14c3:[0-9a-f]*' <<< "$PCI"); BID=$(grep -o -i -m1 '0e8d:36[0-9a-f]*' <<< "$USB")
  WIRELESS="MediaTek (Wi-Fi ${WID:-?}, Bluetooth ${BID:-?})"
fi
if [ -e /run/ostree-booted ]; then
  # bootc waits for its lock while an update downloads: never longer than this
  IMGREF=$(sudo timeout 20 bootc status --format=json 2>/dev/null | python3 -c 'import json,sys; s=json.load(sys.stdin)["status"]["booted"]["image"]; print(s["image"]["image"])' 2>/dev/null)
  INSTALL="bootc ${IMGREF:-?} ($(grep -m1 '^version=' /usr/share/ps5-bazzite-bootc/VERSION 2>/dev/null | cut -d= -f2))"
else
  INSTALL="not a bootc install: not supported"
fi
CON=$(for c in /sys/class/drm/card*-*; do [ "$(cat "$c/status" 2>/dev/null)" = connected ] && echo "${c##*/}" && break; done)
DNAME=$([ -n "$CON" ] && python3 -c "
e=open('/sys/class/drm/$CON/edid','rb').read()
for i in range(54,126,18):
    if e[i:i+3]==b'\0\0\0' and e[i+3]==0xfc: print(e[i+5:i+18].decode('ascii','replace').strip()); break
" 2>/dev/null)
# the CRTC that shows a picture: the first one in the list can be switched off (its mode is "", which read as ": 0Hz")
CRTC=$(sudo cat /sys/kernel/debug/dri/0/state 2>/dev/null | awk '/^crtc\[/ { if (m != "") exit; v = "" }
    /mode: "[^"]/ { n = $2; gsub(/"/, "", n); m = n " " $3 "Hz" }
    /vrr_enabled=/ { split($0, a, "="); v = a[2] }
    END { print m "|" v }')
MODE=${CRTC%%|*}; VRR=${CRTC#*|}
ROOT=$(lsblk -no tran "/dev/$(lsblk -no pkname "$(findmnt -no SOURCE /sysroot 2>/dev/null || findmnt -no SOURCE /)" 2>/dev/null | head -1)" 2>/dev/null | head -1)
WARM=$(journalctl -b -u ps5-wifi-repair --no-pager -o cat 2>/dev/null | grep -c 'after the warm reboot')
BTA=$(cat /sys/class/bluetooth/hci0/address 2>/dev/null || btmgmt info 2>/dev/null < /dev/null | awk '/addr /{print $2; exit}')
if [ -z "$BTA" ]; then BT="no adapter"
elif [ -e /etc/ps5-bazzite-deck/bt-address-off ] || { [ ! -e /etc/ps5-bazzite-deck/bt-address-on ] && ! lsusb 2>/dev/null | grep -q 0e8d:3605; }; then BT="$BTA (Linux-only address off)"
elif [ $(( 0x${BTA%%:*} & 2 )) -ne 0 ]; then BT="$BTA (Linux-only address applied)"
else BT="$BTA (Linux-only address NOT applied)"; fi
WIFI=$(nmcli -t -f TYPE,STATE device 2>/dev/null | grep -m1 '^wifi' | cut -d: -f2)
VUSE=$(k | grep -o -m1 'VRAM: [0-9]*M' | grep -o '[0-9]*')
VTXT=$(for d in /efi /boot/efi; do [ -f "$d/vram.txt" ] && { tr -d '[:space:]' < "$d/vram.txt"; break; }; done)
VSET=; [[ ${VTXT#0x} =~ ^[0-9a-fA-F]{1,12}$ ]] && VSET=$(( 16#${VTXT#0x} / 1048576 ))

C=; [ -t 1 ] && C=1
{
REL=$(sed -n 's/^deck=//p' /usr/share/ps5-bazzite-bootc/VERSION 2>/dev/null)
FH=; for h in /sys/class/hwmon/hwmon*; do [ "$(cat "$h/name" 2>/dev/null)" = ps5_fan ] && FH=$h && break; done
case "$(cat "$FH/pwm1_enable" 2>/dev/null)" in
  3) T=$(cat /sys/module/ps5_fan/parameters/target 2>/dev/null); [ "$T" = 0 ] && T="Sony's"; FAN="firmware control${T:+, target $T °C}" ;;
  2) FAN="kernel curve" ;; 1) FAN="manual" ;; 0) FAN="full speed" ;; *) FAN="?" ;;
esac
ST=$(cat "$FH/temp1_input" 2>/dev/null); [ -n "$ST" ] && FAN="$FAN, SoC $((ST / 1000)) °C"
P=/sys/module/hdmi/parameters; SW=
for f in verde_infoframes verde_deep_colour verde_frl verde_vrr; do [ "$(cat $P/$f 2>/dev/null)" = Y ] && SW="$SW $f=on"; done
FIELDS=(
  "󱋩|Install|$INSTALL"  "󰏗|Release|${REL:-?}"  "|Kernel|$(uname -r)"
  "󰅐|Boot|$( [ "$WARM" -gt 0 ] && echo "warm reboot" || echo "cold start"), up $(uptime -p | sed 's/^up //')"  "-"
  "󰐔|Console|$MODEL${GPU:+ (GPU $GPU)}"  "󰡁|HDMI chip|${HDMI:-unknown (not logged this boot)}"
  "󰍹|Display|${DNAME:-?} on ${CON:-nothing connected}${MODE:+, $MODE}${VRR:+, VRR $VRR}"
  "󰍛|VRAM|${VUSE:-?} MB in use${VSET:+, vram.txt ${VSET} MB}$( [ -n "$VSET" ] && [ -n "$VUSE" ] && [ "$VSET" != "$VUSE" ] && echo " (applies at the next start with the loader)")"
  "󰋊|System on|${ROOT:-?}"  "-"
  "󰘚|Wireless|$WIRELESS"  "󰖩|Wi-Fi|${WIFI:-no Wi-Fi device}"  "󰂯|Bluetooth|$BT"  "󰈐|Fan|$FAN"
)
[ -n "$SW" ] && FIELDS+=("󰒓|Switches|${SW# }")
TMPD=$(mktemp -d); trap 'rm -rf "$TMPD"' EXIT
LOGOF=$TMPD/logo.txt
cat > "$LOGOF" << 'LOGO'

     $1%%%%%%%%%%%%%%%%%%%%
   $1%%%%%%%%%%%%%$2██$1%%%%%%%%%%%
  $1%%%%%%%%%%%%%%$2███████$1%%%%%%%%
  $1%%%%%%%%%%%%%%$2█████$1%$2███$1%%%%%$3###
  $1%%%%%%%%%%%%%%$2█████$1%$2████$1%%$3######
  $1%%%%%%%%%%%%%%$2█████$1%$2█████$1%$3#######
  $1%%%%%%%%%%%%%%$2█████$1%$2██████$3########
  $1%%%%%%%%%%%%%%$2█████$1%$2██████$3#########
  $1%%%%%%%%%%%%%%$2█████$3#$2██████$3#########
  $1%%%%%%%%%%%$2██$1%$2█████$3#$2███$3############
  $1%%%%%%%%$2█████$1%$2█████$3####$2██████$3######
  $1%%%%%$2█████$1%$3###$2█████$3#$2████$3####$2████$3###
   $1%%$2█████$1%%%$2██$3#$2█████$3#$2██$3##$2████████$3##
    $1%%%%$2███████$3#$2█████$3####$2██████$3####
     $1%%%%$3#$2█████$3#$2█████$3#$2██████$3######
      $1%$3###########$2███$3#$2███$3########
        $3#######################
          $3###################
              $3###########
LOGO
truncate -s -1 "$LOGOF"
if command -v fastfetch > /dev/null; then
  # the first block as fastfetch draws it, with Bazzite's layout and colours, and PS5 lines instead of the hardware ones
  # each value in a file of its own: fastfetch only cats a fixed path, so nothing in a value is interpreted
  printf '%s\n' "${FIELDS[@]}" | python3 -c '
import json, os, sys
d, logo = sys.argv[1], sys.argv[2]
mods = [{"type": "title", "key": " ", "color": {"user": "light_blue", "at": "white", "host": "magenta"}}, "break"]
for n, line in enumerate(sys.stdin.read().splitlines()):
    if line == "-":
        mods.append("break"); continue
    icon, key, value = line.split("|", 2)
    open(os.path.join(d, f"v{n}"), "w", encoding="utf-8").write(value)
    mods.append({"type": "command", "key": f" {icon} {key:<10}", "text": "cat " + os.path.join(d, f"v{n}")})
mods += ["break", {"type": "colors", "paddingLeft": 2, "symbol": "circle"}]
print(json.dumps({"logo": {"type": "file", "source": logo,
    "color": {"1": "94", "2": "97", "3": "95", "4": "0", "5": "8", "6": "55"}},
    "display": {"separator": "  ", "color": {"keys": "light_blue"}}, "modules": mods}, ensure_ascii=False))
' "$TMPD" "$LOGOF" > "$TMPD/report.jsonc"
  ACC=$(/usr/libexec/bazzite-bling-fastfetch 2>/dev/null)
  fastfetch --pipe "$([ -n "$C" ] && echo false || echo true)" ${ACC:+--color "$ACC"} -c "$TMPD/report.jsonc"
else
  for f in "${FIELDS[@]}"; do [ "$f" = - ] && { echo; continue; }; IFS='|' read -r _ n v <<< "$f"; printf '  %-11s %s\n' "$n" "$v"; done
fi
echo
echo "SUMMARY: $INSTALL | $MODEL | HDMI ${HDMI:-?} | ${WIRELESS%% (*} | ${DNAME:-?} ${MODE:-} | VRAM ${VUSE:-?}M | $(uname -r) | ${ROOT:-?}"

echo; echo "=== Bluetooth"
btmgmt info 2>/dev/null | grep -m2 -e 'addr ' -e 'current settings' | sed 's/^\s*/  /'
for u in ps5-bt-pro-addr ps5-bt-import ps5-bt-revive; do
  s=$(systemctl is-active "$u" 2>/dev/null); [ "$s" = inactive ] && s=$(systemctl show -p Result --value "$u" 2>/dev/null)
  echo "  $u: $s"; journalctl -b -u "$u" --no-pager -o cat 2>/dev/null | tail -3 | sed 's/^/    /'
done
echo "  kernel: $(k | grep -c -i 'tx timeout') command timeouts"
k | grep -i -e 'bluetooth' -e 'btusb' -e 'hci0' | grep -i -e error -e fail -e timeout -e 'not found' | last 10

echo; echo "=== Wi-Fi"
nmcli -t -f DEVICE,TYPE,STATE device 2>/dev/null | grep -v -e '^lo' -e p2p | sed 's/^/  /'
W=; for n in /sys/class/net/wl* /sys/class/net/mlan*; do [ -e "$n" ] && W=${n##*/} && break; done
[ -n "$W" ] && echo "  $W: driver $(basename "$(readlink -f "/sys/class/net/$W/device/driver")" 2>/dev/null), $(iw dev "$W" get power_save 2>/dev/null)"
# "unavailable" is also what a switched-off Wi-Fi shows
echo "  radio: $(nmcli radio wifi 2>/dev/null || echo '?'), rfkill: $(rfkill -rn -o TYPE,SOFT,HARD 2>/dev/null | awk '$1 == "wlan" { printf "soft %s, hard %s", $2, $3; f = 1; exit } END { if (!f) printf "no wlan entry" }')"
echo "  firmware: $(ls /etc/firmware/nxp/ /lib/firmware/nxp/pcieuartiw620_combo_v1.bin 2>/dev/null | tr '\n' ' ')"
echo "  from the loader via the initrd (/run/ps5): $(if [ -d /run/ps5 ]; then sudo find /run/ps5 -type f 2>/dev/null | sed 's#^/run/ps5/##' | tr '\n' ' '; echo; elif [ "$WARM" -gt 0 ]; then echo 'nothing: a warm reboot does not go through the loader'; else echo 'nothing: loader older than v2.13'; fi)"
journalctl -b -u ps5-stage-firmware -u ps5-wifi-repair --no-pager -o cat 2>/dev/null | tail -4 | sed 's/^/  /'
k | grep -i -e moal -e mlan -e wlan -e mt79 -e 'firmware' | grep -i -e fail -e error -e timeout -e 'already running' | last 10

echo; echo "=== USB"
grep -v 'root hub' <<< "$USB" | sed 's/^/  /'
k | grep -E 'usb [0-9]+-[0-9.]+:' | grep -i -E 'error|reset|disconnect|-71|descriptor read|over-current' | last 10

echo; echo "=== Display"
P=/sys/module/hdmi/parameters
[ -e $P/verde_infoframes ] && echo "  VERDE switches: verde_infoframes=$(cat $P/verde_infoframes) verde_deep_colour=$(cat $P/verde_deep_colour) verde_frl=$(cat $P/verde_frl) verde_vrr=$(cat $P/verde_vrr 2>/dev/null) rgb_range=$(cat $P/rgb_range)"
for c in /sys/class/drm/card*-*; do [ -f "$c/status" ] && echo "  ${c##*/}: $(cat "$c/status")$( [ "$(cat "$c/status")" = connected ] && echo ", modes: $(sort "$c/modes" | uniq -c | awk '{printf "%s(%s) ", $2, $1}')")"; done
k | grep -e 'hdmi' -e 'PS5 VRR' -e 'FRL' -e 'EDID' -e 'ALLM' | grep -v -e 'switched on' | last 25
echo "  counts: EDID announcements $(k | grep -ciE 'got real (hdmi )?edid'), re-arms $(k | grep -c 're-arm #'), ignored EDIDs $(k | grep -c 'EDID announcement')"
[ -n "$CON" ] && echo "  EDID: $(sudo cat "/sys/class/drm/$CON/edid" 2>/dev/null | edid 2>/dev/null)"

echo; echo "=== GPU"
if [ -x /usr/bin/ps5-clockgate-check ]; then
  echo "  GFX clock-gating diagnostics (recorded boot evidence):"
  sudo timeout 30 /usr/bin/ps5-clockgate-check --report | sed 's/^/    /'
  [ "${PIPESTATUS[0]}" = 0 ] || echo "    clock-gating diagnostics unavailable"
else
  echo "  GFX clock-gating diagnostics: not installed"
fi
k | grep -i -e 'ring .* timeout' -e 'page fault' -e 'gpu reset' -e 'wedged' -e 'amdgpu.*error' | last 8
if [ "$MODEL" = "PS5 Pro" ]; then
  echo "  compute units: $(k | grep -o -m1 'active_cu_number [0-9]*' | awk '{print $2}')"
  echo "  Viola firmware loaded: $(k | grep -qi 'using Viola firmware' && echo yes || echo no), SMU: $(k | grep -qi 'SMU is initialized successfully' && echo up || echo down)"
  k | grep -i -e 'ps5-gpufreq' -e 'mp1fw_sendmsg' | last 5
fi
k | grep -o -m2 -e 'VRAM: [0-9]*M.*' -e 'GTT: [0-9]*M.*' | sed 's/^/  /'
journalctl -b -u ps5-first-boot --no-pager -o cat 2>/dev/null | tail -3 | sed 's/^/  /'
if [ -x /usr/bin/ps5-perf ]; then
  sudo /usr/bin/ps5-perf status | sed 's/^/  /'
elif command -v ps5-perf >/dev/null; then
  ps5-perf status | sed 's/^/  /'
fi
IDLE=$(cat /sys/devices/system/cpu/cpuidle/current_driver 2>/dev/null)
STATES=$(cat /sys/devices/system/cpu/cpu0/cpuidle/state*/name 2>/dev/null | tr '\n' ' ')
echo "  CPU idle: driver ${IDLE:-unavailable}, states ${STATES:-none}"
command -v ps5-directmesh >/dev/null && echo "  $(ps5-directmesh status)"
S=$(cat /sys/module/amdgpu/parameters/ps5_scanout_segment 2>/dev/null)
echo "  Framebuffer segment (amdgpu.ps5_scanout_segment): ${S:-not in this kernel} MiB"
grep -h '^PS5_SCANOUT' /sys/kernel/debug/dri/*/amdgpu_vram_mm 2>/dev/null | sed 's/^/    /'
echo "  Memory: $(grep -o '\[[a-z]*\]' /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null) huge pages, GTT $(($(cat /sys/module/ttm/parameters/pages_limit 2>/dev/null || echo 0) / 262144)) GiB, swap $(swapon --show=NAME,SIZE --noheadings 2>/dev/null | tr -s ' ' | tr '\n' ',' | sed 's/,$//')"
thp_sizes() { for d in /sys/kernel/mm/transparent_hugepage/hugepages-*kB; do [ -r "$d/$1" ] || continue; s=$(grep -o '\[[a-z_]*\]' "$d/$1"); [ "$s" = "[never]" ] || echo "${d##*hugepages-}$s"; done | sort -n | tr '\n' ' '; }
echo "  Huge page sizes (mTHP): anon $(thp_sizes enabled)| shmem $(thp_sizes shmem_enabled)"
echo "  HDMI: verde_hdcp=$(cat /sys/module/hdmi/parameters/verde_hdcp 2>/dev/null) flava3_hdcp=$(cat /sys/module/hdmi/parameters/flava3_hdcp 2>/dev/null) audio_channels=$(cat /sys/module/hdmi/parameters/audio_channels 2>/dev/null)"
# tsc=nowatchdog and the black screen at boot it brought (kernel/patches/ps5-black-screen-fix.patch)
echo "  Timers: clocksource $(cat /sys/devices/system/clocksource/clocksource0/current_clocksource 2>/dev/null), high resolution $(sudo grep -m1 'hres_active' /proc/timer_list 2>/dev/null | grep -q ': *1' && echo on || echo off)"
echo "  Boot picture: ps5_dentist_kick=$(cat /sys/module/amdgpu/parameters/ps5_dentist_kick 2>/dev/null) ps5_underflow_recovery=$(cat /sys/module/amdgpu/parameters/ps5_underflow_recovery 2>/dev/null)"
k | grep -e 'display clock divider' -e 'underflowing' -e 'off/on failed' | last 6
k | grep -e 'RTC' -e 'ps5_rtc' | last 3
# a start that stayed black is reported from the next one
PREV=$(sudo journalctl -k -b -1 --no-pager -o cat 2>/dev/null | grep -e 'underflowing' -e 'off/on failed' | tail -4)
[ -n "$PREV" ] && { echo "  the start before this one:"; sed 's/^/    /' <<< "$PREV"; }

if [ -e /run/ostree-booted ]; then
  echo; echo "=== bootc"
  sudo timeout 20 bootc status 2>/dev/null | sed 's/^/  /' | head -20
  [ "$(systemctl is-enabled greenboot-set-rollback-trigger.service 2>/dev/null)" = masked ] &&
    echo "  greenboot-set-rollback-trigger is masked: updates fail to stage, run the fix in the v2.7 notes"
  sed 's/^/  /' /usr/share/ps5-bazzite-bootc/VERSION 2>/dev/null
  # Bazzite's own versions of what most reports touch, to tell its updates from ours
  echo "  base: $(rpm -q --qf '%{NAME} %{VERSION}\n' gamescope mesa-vulkan-drivers NetworkManager wpa_supplicant linux-firmware steamos-manager 2>/dev/null | grep -v 'not installed' | awk '!seen[$0]++' | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
  journalctl -b -u ps5-bootc-sync -u ps5-grow-root --no-pager -o cat 2>/dev/null | tail -4 | sed 's/^/  /'
fi

echo; echo "=== Changed on this console"
# what is not the image's own: it decides whether a problem is ours to find
kargs /usr/lib/bootc/kargs.d /proc/cmdline 2>/dev/null
FOREIGN=$(for m in $(cut -d' ' -f1 /proc/modules); do modinfo -n "$m" > /dev/null 2>&1 || printf '%s ' "$m"; done)
echo "  kernel modules from outside the image: ${FOREIGN:-none}  (taint $(cat /proc/sys/kernel/tainted 2>/dev/null))"
SVC=$(for u in ps5fan.service ps5boost.service; do [ "$(systemctl is-enabled "$u" 2>/dev/null)" = enabled ] && printf '%s ' "$u"; done)
echo "  ps5-linux-tools services (a second fan and CPU control): ${SVC:-none}"
LAYERED=$(timeout 20 rpm-ostree status -b 2>/dev/null | grep -iE 'LayeredPackages|LocalPackages' | sed 's/^ *//' | tr '\n' ' ')
echo "  packages added with rpm-ostree: ${LAYERED:-none}"
# tuned and Steam's Wi-Fi settings rewrite these two themselves
ETC=$(for f in /etc/modprobe.d/*.conf /etc/NetworkManager/conf.d/*.conf; do
    case "$f" in */tuned.conf|*/99-valve-wifi-backend.conf) continue ;; esac
    [ -f "$f" ] && ! cmp -s "$f" "/usr$f" && printf '%s ' "$f"
done)
echo "  driver and network settings changed in /etc: ${ETC:-none}"

echo; echo "=== System"
echo "  cmdline: $(cat /proc/cmdline)"
echo "  SELinux: $(getenforce 2>/dev/null || echo 'not in this kernel')$([ -e /var/lib/ps5-bazzite-deck/selinux-labeled-2 ] && echo ', labelled'), root: $(findmnt -no FSTYPE / 2>/dev/null)$(grep -qs composefs /proc/mounts && echo ' (composefs)')"
echo "  session: $(pgrep -a gamescope | head -1 | cut -c1-80)$(pgrep -a startplasma | head -1 | cut -c1-60)"
# Game Mode falling back to the desktop: what crashed since the start, and gamescope's last complaints
CRASHED=$(sudo coredumpctl -q --no-pager -S "$(uptime -s)" -F COREDUMP_EXE 2>/dev/null | sed 's#.*/##' | sort | uniq -c | sort -rn | head -5 | awk '{printf "%s%s (%d)", (NR > 1 ? ", " : ""), $2, $1}')
echo "  crashed since the start: ${CRASHED:-none}"
sudo journalctl -b "_UID=$(id -u)" --no-pager -o cat 2>/dev/null | grep -i gamescope | grep -iE 'error|fail|abort|crash|segfault' | tail -6 | sed 's/^/  gamescope: /'
echo "  boot: $(systemd-analyze 2>/dev/null | head -1)"
systemctl --failed --no-legend 2>/dev/null | head -8 | sed 's/^/  failed: /'
} < /dev/null 2>&1 | tee "$OUT.tmp"   # btmgmt and friends read stdin: they would eat pasted lines
# never the unfiltered copy: a failed filter saves nothing rather than the addresses
mask < "$OUT.tmp" > "$OUT" && [ -s "$OUT" ] || { rm -f "$OUT"; echo "could not hide the addresses: nothing saved, copy the text above instead"; }
rm -f "$OUT.tmp"
echo; echo "saved to $OUT (paste the SUMMARY line in the tester list, the whole file in bug reports; the file hides your display's serial number and the last half of each Bluetooth or network address)"
