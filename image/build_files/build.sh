#!/usr/bin/bash
# bazzite-deck into the PS5 image; nothing may stay in /var, /usr/local or /boot (bootc doesn't update them)
set -euxo pipefail

CTX=/ctx

# --- kernel (kmod-libs is libkmod, not a module package)
mapfile -t old < <(rpm -qa --qf '%{NAME}\n' |
    grep -E '^kernel(-core|-modules(-core|-extra)?|-devel(-matched)?|-uki-virt)?$|^kmod-' |
    grep -vx kmod-libs || true)
[ ${#old[@]} -eq 0 ] || rpm -e --nodeps --noscripts "${old[@]}"
rm -rf /usr/lib/modules/*

# /usr/local links to /var/usrlocal; the RPM's %post would build an initrd into /boot/efi
mkdir -p /var/usrlocal/bin /var/usrlocal/sbin
rpm -i --nodeps --noscripts --nosignature --replacefiles "$CTX"/kernel/linux-ps5-*.rpm
KVER=$(ls /usr/lib/modules)
[ "$(echo "$KVER" | wc -l)" = 1 ] || { echo "expected one kernel, got: $KVER"; exit 1; }

mv "/boot/vmlinuz-$KVER" "/usr/lib/modules/$KVER/vmlinuz"
mv "/boot/config-$KVER" "/usr/lib/modules/$KVER/config"
mv "/boot/System.map-$KVER" "/usr/lib/modules/$KVER/System.map"

for f in /var/usrlocal/sbin/ps5-*; do
    [ -e "$f" ] && mv "$f" /usr/bin/
done
sed -i 's#/usr/local/sbin/#/usr/bin/#g' /etc/systemd/system/ps5-stage-firmware.service /etc/systemd/system/ps5-bt-quiet.service
# the loader's dumps come in the initrd as /run/ps5 (ps5-dumps), laid out like the boot partition: looked at first
sed -i 's#for d in /efi /boot/efi /boot; do#for d in /run/ps5 /efi /boot/efi /boot; do#' /usr/bin/ps5-stage-firmware
grep -q 'for d in /run/ps5 /efi' /usr/bin/ps5-stage-firmware || { echo "ps5-stage-firmware: /run/ps5 not added"; exit 1; }
# IW620: the driver's own regulatory defaults (ignore the AP's country, no beacon hints), not the kernel package's
# country following, which can leave a network on a channel outside the world domain unlisted
sed -i '/^# Follow the AP country/d; /^options moal country_ie_ignore=0 beacon_hints=0$/d' /etc/modprobe.d/moal.conf
! grep -qE 'country_ie_ignore|beacon_hints' /etc/modprobe.d/moal.conf || { echo "moal.conf: country options still set"; exit 1; }
# writes to /usr/lib/firmware, read-only here; the loader appends the PS5 Pro GPU firmware to the initrd
rm -f /etc/systemd/system/ps5-stage-gpu-firmware.service /etc/systemd/system/multi-user.target.wants/ps5-stage-gpu-firmware.service \
      /usr/bin/ps5-stage-gpu-firmware
# an RPM built from patches that carry upstream's pairing importer enables it as is; ps5-bt-import gates it here
rm -f /etc/systemd/system/bluetooth.service.wants/ps5-bt-sync.service

# out-of-tree modules built for this kernel (kmods/modules.list): Bazzite's own went with its kernel.
# Their udev rules, options and user-space parts come with Bazzite's packages, which are not kmod-*.
for d in "$CTX"/kmods/*/; do
    [ -d "$d" ] || continue
    install -Dm644 -t "/usr/lib/modules/$KVER/extra/$(basename "$d")" "$d"*.ko
done
# Bazzite blacklists the kernel's hid_logitech for new-lg4ff: keep the two together, or Logitech wheels have no driver
if [ -d "$CTX/kmods/new-lg4ff" ]; then
    grep -qsx 'blacklist hid_logitech' /usr/lib/modprobe.d/new-lg4ff.conf || echo 'blacklist hid_logitech' > /usr/lib/modprobe.d/new-lg4ff.conf
else
    rm -f /usr/lib/modprobe.d/new-lg4ff.conf
fi
if [ -d "$CTX/kmods/xone" ]; then
    # the adapter's firmware comes from Microsoft; Bazzite's xone packages bring it when they do
    ls /usr/lib/firmware/xone_dongle* /usr/lib/firmware/xow_dongle* 2>/dev/null ||
        echo "::warning::no Xbox Wireless Adapter firmware (xone_dongle_*.bin) in the base image: the adapter needs it in /etc/firmware"
fi
depmod -a "$KVER"

# --- firmware: amdgpu writes into the Oberon buffer, read-only when loaded from .xz; unxz skips links
cd /usr/lib/firmware/amdgpu
for f in cyan_skillfish*.xz; do
    xz -dc "$f" > "${f%.xz}"
done
rm -f cyan_skillfish*.xz
cd /

# --- the two tools that are also run straight from GitHub (their URLs stay), and upstream's pairing importer,
#     fetched at build time by build_files/fetch-bt-sync.sh; the PS5 files themselves are in system_files
install -Dm755 "$CTX/deck/tools/ps5-report.sh" /usr/bin/ps5-report
install -Dm755 "$CTX/deck/tools/ps5-m2-install.sh" /usr/bin/ps5-m2-install
install -Dm755 "$CTX/build_files/ps5-bt-sync" /usr/bin/ps5-bt-sync
# the release's loader, which ps5-bootc-sync keeps in the boot partition's ps5_autoloader folder (#77)
for f in "$CTX"/build_files/bazzite-bootc-loader-*.elf; do [ -f "$f" ] && install -Dm644 "$f" "/usr/share/ps5-bazzite-deck/loader/${f##*/}"; done
if ls /usr/share/ps5-bazzite-deck/loader/*.elf >/dev/null 2>&1; then echo "loader for ps5_autoloader: $(ls /usr/share/ps5-bazzite-deck/loader/)"; else echo "WARNING: no bazzite-bootc-loader-*.elf in the build context: this image has no ps5_autoloader loader"; fi
sed -i -e 's#/usr/local/s\?bin/#/usr/bin/#g' -e 's#/usr/local/share/#/usr/share/#g' /usr/bin/ps5-report /usr/bin/ps5-m2-install /usr/bin/ps5-bt-sync
# --- RADV with the PS5 Pro's int8 matrix instructions and compute queue (mesa/); other GPUs as Bazzite's
for d in lib64 lib; do
    [ -e "/usr/$d/libvulkan_radeon.so" ] || continue
    install -m755 "$CTX/radv/$d/libvulkan_radeon.so" "/usr/$d/libvulkan_radeon.so"
    ! ldd -r "/usr/$d/libvulkan_radeon.so" 2>&1 | grep -E "not found|undefined symbol" ||
        { echo "/usr/$d/libvulkan_radeon.so doesn't load against this image"; exit 1; }
done
# --- DirectMesh (mesa/): a second RADV with Mesh shaders, the session's Vulkan driver on the original PS5 and Slim
# (user environment generator 60-ps5-directmesh; ps5-directmesh on|off|status)
if [ -f "$CTX/radv/directmesh/libvulkan_radeon.so" ]; then
    install -Dm755 "$CTX/radv/directmesh/libvulkan_radeon.so" /usr/lib64/directmesh/libvulkan_radeon.so
    install -Dm644 "$CTX/radv/directmesh/radeon_icd.x86_64.json" /usr/share/directmesh/icd.d/radeon_icd.x86_64.json
    ! ldd -r /usr/lib64/directmesh/libvulkan_radeon.so 2>&1 | grep -E "not found|undefined symbol" ||
        { echo "the DirectMesh driver doesn't load against this image"; exit 1; }
fi

if [ ! -e /usr/sbin/kexec ]; then
    install -Dm755 "$CTX/build_files/kexec-shim" /usr/bin/kexec
fi
bash "$CTX/build_files/bt-mainconf.sh" /etc/bluetooth/main.conf
bash "$CTX/build_files/automount-skip-mounted.sh"

cp -a "$CTX/system_files/." /

systemctl enable \
    boot-efi.mount ps5-bootc-sync.service ps5-grow-root.service ps5-kargs-restore.service \
    ps5-bt-connectable.service ps5-bt-pro-addr.service \
    ps5-bt-revive.service ps5-bt-import.service ps5-perf.service ps5-first-boot.service \
    ps5-wifi-repair.service ps5-bootc-channel.service ps5-swapfile.service ps5-selinux-relabel.service \
    sshd.service
# The Game Mode hook (/etc/gamescope-session-plus/sessions.d/steam) relies on these in Bazzite's session script
for k in CLIENT_CONFIG_DIR_ETC post_gamescope_start gamescope_pid; do
    grep -qs "$k" /usr/share/gamescope-session-plus/gamescope-session-plus ||
        echo "::warning::gamescope-session-plus has no $k: Game Mode doesn't restart by itself after a gamescope crash"
done
for n in 2 3 4 5 6; do systemctl enable "getty@tty$n.service"; done


# Bazzite's hardware setup sets x86 kargs
systemctl mask bazzite-hardware-setup.service
# no GRUB, so no greenboot; ostree-finalize-staged requires the rollback trigger, which must not be masked
systemctl disable greenboot-healthcheck.service greenboot-set-rollback-trigger.service greenboot-success.target 2>/dev/null || true
rm -f /etc/systemd/system/*.requires/greenboot-* /etc/systemd/system/*.wants/greenboot-* \
      /usr/lib/systemd/system/*.requires/greenboot-* /usr/lib/systemd/system/*.wants/greenboot-*
systemctl mask bootloader-update.service greenboot-healthcheck.service greenboot-success.target
printf '[Unit]\nDescription=No greenboot rollbacks on the PS5\n\n[Service]\nType=oneshot\nExecStart=/usr/bin/true\nRemainAfterExit=yes\n' \
    > /etc/systemd/system/greenboot-set-rollback-trigger.service

# growpart for ps5-grow-root: Bazzite's image doesn't have it
dnf5 install -y --setopt=install_weak_deps=False cloud-utils-growpart
dnf5 clean all

# --- image signature, once a public key ships in system_files
KEY=/etc/pki/containers/ps5-bazzite-bootc.pub
if [ -f "$KEY" ]; then
    REPO=ghcr.io/vivalavent/ps5-bazzite-bootc
    jq --arg r "$REPO" --arg k "$KEY" \
        '.transports.docker[$r] = [{type: "sigstoreSigned", keyPath: $k, signedIdentity: {type: "matchRepository"}}]' \
        /etc/containers/policy.json > /tmp/policy.json
    mv /tmp/policy.json /etc/containers/policy.json
    mkdir -p /etc/containers/registries.d
    printf 'docker:\n  %s:\n    use-sigstore-attachments: true\n' "$REPO" \
        > /etc/containers/registries.d/ps5-bazzite-bootc.yaml
fi

mkdir -p /usr/share/ps5-bazzite-bootc
cat > /usr/share/ps5-bazzite-bootc/VERSION <<EOF
version=$IMAGE_VERSION
base=$BASE_IMAGE
kernel=$KVER
deck=$DECK
loader=$LOADER
radv=$(cat "$CTX/radv/VERSION")
directmesh=$(cat "$CTX/radv/directmesh/VERSION" 2>/dev/null || echo none)
kmods=$(sed -z 's/\n/, /g; s/, $//' "$CTX/kmods/VERSION" 2>/dev/null || echo none)
EOF

# composefs and SELinux as Bazzite has them; the kernel has EROFS and SELinux since v3.4.7
grep -A2 '^\[composefs\]' /usr/lib/ostree/prepare-root.conf || echo "::warning::no [composefs] in prepare-root.conf"
grep -qx 'SELINUX=enforcing' /etc/selinux/config || echo "::warning::SELinux is not enforcing in Bazzite's /etc/selinux/config"

# --- identity: "deck" in image-name keeps Bazzite's deck setup; Steam's own branding
I=/usr/share/ublue-os/image-info.json
if [ -f "$I" ]; then
    jq '."image-name"="ps5-bazzite-deck" | ."image-vendor"="vivalavent" | ."image-tag"="stable"
        | ."image-ref"="ostree-image-signed:docker://ghcr.io/vivalavent/ps5-bazzite-bootc"' "$I" > /tmp/image-info.json
    mv /tmp/image-info.json "$I"
fi
case "$CHANNEL" in beta) OSBUILD=Beta;; *) OSBUILD=Stable;; esac
# the release from git describe (v2.12, or v2.12-3-g1234 between releases); nothing for a build without a tag
DECKVER=${DECK%%-*}; case "$DECKVER" in v[0-9]*) OSBUILD="$OSBUILD ${DECKVER#v}" ;; esac
# Steam's About page: OS Variant, and OS Build as channel and release. NAME, PRETTY_NAME and VERSION_ID stay
# Bazzite's: VERSION_ID is Fedora's release, which toolbox, systemd extensions and package tools read.
sed -i -e 's|^VARIANT_ID=.*|VARIANT_ID=ps5-bazzite-deck|' -e "s|^BUILD_ID=.*|BUILD_ID=\"${OSBUILD}\"|" \
    -e 's|^HOME_URL=.*|HOME_URL="https://wiki.ps5-linux.eu"|' -e 's|^DOCUMENTATION_URL=.*|DOCUMENTATION_URL="https://wiki.ps5-linux.eu"|' \
    -e 's|^SUPPORT_URL=.*|SUPPORT_URL="https://discord.gg/RquF23vt7y"|' \
    -e 's|^BUG_REPORT_URL=.*|BUG_REPORT_URL="https://github.com/VivaLaVent/ps5-bazzite-deck/issues"|' /usr/lib/os-release
grep -qx 'VARIANT_ID=ps5-bazzite-deck' /usr/lib/os-release && grep -qx "BUILD_ID=\"${OSBUILD}\"" /usr/lib/os-release ||
    { echo 'os-release: VARIANT_ID or BUILD_ID not set'; exit 1; }
# Bazzite's rebase helper moves to ublue-os images, which have no PS5 kernel
[ ! -f /usr/bin/bazzite-rollback-helper ] || printf '#!/bin/sh\necho "Not on the PS5: use sudo bootc rollback, or Steam\x27s OS Update Channel"\nexit 1\n' > /usr/bin/bazzite-rollback-helper
# no OS updates from Steam (updates are sudo bootc upgrade): its check always finds none
O=/usr/libexec/ogc/os-update
[ ! -f "$O" ] || { sed -i '/^if ! command -v uupd/i exit 7' "$O"; grep -qx 'exit 7' "$O"; }

# Plymouth's default theme (bgrt) draws around the firmware's logo, and the PS5 has none: a black screen until Game
# Mode (dirtymisfit). spinner is the same animation with Bazzite's logo, without the firmware picture.
if command -v plymouth-set-default-theme >/dev/null; then plymouth-set-default-theme spinner; else echo "::warning::no plymouth-set-default-theme: the boot splash stays black"; fi
# A boot logo dropped at /usr/share/ps5-bazzite-deck/boot-logo.png replaces the spinner theme's watermark (the
# logo shown above the spinner); otherwise Bazzite's own stays. It must be in the theme before the initramfs below.
LOGO=/usr/share/ps5-bazzite-deck/boot-logo.png
if [ -f "$LOGO" ]; then
    W=/usr/share/plymouth/themes/spinner/watermark.png
    [ -d "${W%/*}" ] || { echo "::error::no spinner theme to put the boot logo in"; exit 1; }
    install -Dm644 "$LOGO" "$W"
    echo "boot logo: using $LOGO"
fi

# --- initramfs last (amdgpu loads from it), as Bazzite's build-initramfs.sh
mkdir -p /var/roothome   # /root links here; dracut fails without it
cp /usr/lib/os-release /tmp/os-release
sed -Ei '/^((OSTREE_)?(IMAGE_)?VERSION|PRETTY_NAME|BUILD_ID|BOOTLOADER_NAME|IMAGE_ID)=/d' /usr/lib/os-release
DRACUT_NO_XATTR=1 dracut --no-hostonly --reproducible --zstd --add ostree --add fido2 --add ps5-ostree-path --add ps5-dumps \
    --kver "$KVER" --force "/usr/lib/modules/$KVER/initramfs.img"
# the listing goes to a file: piped, grep -q closes the pipe at its match and pipefail turns that into a failure
lsinitrd "/usr/lib/modules/$KVER/initramfs.img" > /tmp/initramfs.list
for w in ostree-prepare-root.service.wants/ps5-ostree-path.service initrd.target.wants/ps5-dumps.service; do
    grep -q "$w" /tmp/initramfs.list || { echo "initramfs without $w"; exit 1; }
done
cp /tmp/os-release /usr/lib/os-release
chmod 0600 "/usr/lib/modules/$KVER/initramfs.img"

# --- cleanup, as Bazzite's cleanup.sh
# shellcheck disable=SC2115
rm -rf /boot/* /usr/lib/sysimage/libdnf5/*
find /var/* -maxdepth 0 -type d \! -name cache -exec rm -rf {} +
rm -rf /var/cache/*
mkdir -p /var/tmp && chmod 1777 /var/tmp
# rpm-ostree diffs against this copy of the rpm database (coreos/rpm-ostree#4554)
for f in rpmdb.sqlite rpmdb.sqlite-shm rpmdb.sqlite-wal; do
    if [ -f "/usr/share/rpm/$f" ] && [ -f "/usr/lib/sysimage/rpm-ostree-base-db/$f" ]; then
        ln -f "/usr/share/rpm/$f" "/usr/lib/sysimage/rpm-ostree-base-db/$f"
    fi
done
