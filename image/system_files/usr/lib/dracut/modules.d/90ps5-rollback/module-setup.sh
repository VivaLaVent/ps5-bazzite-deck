#!/bin/bash
# shellcheck disable=SC2154  # moddir, initdir and systemdsystemunitdir come from dracut
check() { return 255; }
depends() { echo systemd; }
install() {
    inst_script "$moddir/ps5-rollback.sh" /usr/bin/ps5-rollback
    inst_simple "$moddir/ps5-rollback.service" "$systemdsystemunitdir/ps5-rollback.service"
    inst_multiple mount umount sync blkid sleep tr cp basename
    [ -x /usr/bin/ps5-kexec-load ] && inst "/usr/bin/ps5-kexec-load"
    inst_multiple -o reboot systemctl
    mkdir -p "$initdir$systemdsystemunitdir/dracut-initqueue.service.wants"
    ln_r "$systemdsystemunitdir/ps5-rollback.service" "$systemdsystemunitdir/dracut-initqueue.service.wants/ps5-rollback.service"
}
