# shellcheck shell=bash
# Kernel config edits, sourced by kernel/build.sh, kernel/scripts/check.sh and tests/kernel-config.sh. Both work on
# the config file named by $C:
#   cfg 'CONFIG_X=y' | cfg '# CONFIG_X is not set'   set one option, replacing any earlier line for it
#   cfg_file FRAGMENT                                 every option line of a Kconfig fragment (kernel/config/)
cfg() {
    local o=${1%%=*}
    o=${o#\# }
    o=${o% is not set}
    sed -i "/^$o=/d; /^# $o is not set$/d" "$C"
    echo "$1" >> "$C"
}
cfg_file() {
    local l
    while read -r l; do cfg "$l"; done < <(grep -E '^(CONFIG_[A-Za-z0-9_]+=|# CONFIG_[A-Za-z0-9_]+ is not set$)' "$1")
}
