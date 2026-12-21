# shellcheck shell=sh
# Which PS5 this is, for scripts and services: . /usr/libexec/ps5/model.sh
# The kernel's answer (/sys/firmware/ps5, kernels from kernel-foundation on) first, else the SoC GPU's PCI ID.
# PS5_ROOT prefixes both paths (a fake root for tests/props).
#   ps5_model      prints original, revised, pro or unknown
#   ps5_is_oberon  original or revised (Oberon GPU)
#   ps5_is_pro     Pro (Viola GPU)
#   ps5_has NAME   a feature that differs per model, from models/<model>.conf (below)
#   ps5_has_iw620  the NXP IW620 Wi-Fi/Bluetooth module is fitted (a chip, not a model: some consoles have MediaTek)
ps5_model() {
    _ps5_m=
    read -r _ps5_m 2>/dev/null < "${PS5_ROOT:-}/sys/firmware/ps5/model" && { echo "$_ps5_m"; return; }
    read -r _ps5_m 2>/dev/null < "${PS5_ROOT:-}/sys/bus/pci/devices/0000:20:00.0/device" || _ps5_m=
    case "$_ps5_m" in
        0x13fb) echo original ;;
        0x13fc|0x13db) echo revised ;;
        0x13da|0x13dc) echo pro ;;
        *) echo unknown ;;
    esac
}
ps5_is_oberon() { case "$(ps5_model)" in original|revised) return 0 ;; esac; return 1; }
ps5_is_pro() { [ "$(ps5_model)" = pro ]; }
# ps5_has NAME: this model has the feature, per models/<model>.conf next to this file
#   directmesh          DirectMesh RADV as the session's Vulkan driver (Oberon GPU)
#   oberon_power        the Oberon clock and power interface (ps5-perf, oberon-power-settings)
#   firmware_cpu_boost  the CPU boost belongs to the console firmware, set through /dev/mp1 (Pro)
#   linux_bt_address    a Linux-only Bluetooth address by default (Pro, #73)
ps5_has() { grep -qx "$1=1" "${PS5_LIB:-/usr/libexec/ps5}/models/$(ps5_model).conf" 2>/dev/null; }
# ps5_has_iw620: an NXP IW620 (PCI 1b4b:2b56) on the PCI bus
ps5_has_iw620() {
    for _ps5_d in "${PS5_ROOT:-}"/sys/bus/pci/devices/*; do
        read -r _ps5_v 2>/dev/null < "$_ps5_d/vendor" || continue
        read -r _ps5_p 2>/dev/null < "$_ps5_d/device" || continue
        [ "$_ps5_v:$_ps5_p" = 0x1b4b:0x2b56 ] && return 0
    done
    return 1
}
