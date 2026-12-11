#!/bin/bash
# shellcheck disable=SC2154  # moddir comes from dracut
check() { return 255; }
depends() { echo systemd; }
installkernel() {
    # the boot partition is FAT: not otherwise needed before the root is mounted
    hostonly='' instmods vfat nls_cp437 nls_ascii nls_iso8859-1 nls_utf8
}
install() {
    inst_script "$moddir/ps5-rollback.sh" /usr/bin/ps5-rollback
    inst_hook emergency 20 "$moddir/ps5-rollback-hook.sh"
    inst_multiple blkid mount umount sync sleep cat cp mv rm mkdir
    inst_multiple -o reboot systemctl
    # built in the kmods stage; without it the rollback still happens, through the loader after a restart
    if [ -x /usr/bin/ps5-kexec-load ]; then inst /usr/bin/ps5-kexec-load; fi
}
