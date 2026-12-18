# shellcheck shell=sh
# Which PS5 this is, for scripts and services: . /usr/libexec/ps5/model.sh
# The kernel's answer (/sys/firmware/ps5, kernels from kernel-foundation on) first, else the SoC GPU's PCI ID.
# PS5_ROOT prefixes both paths (a fake root for tests/props).
#   ps5_model      prints original, revised, pro or unknown
#   ps5_is_oberon  original or revised (Oberon GPU)
#   ps5_is_pro     Pro (Viola GPU)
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
