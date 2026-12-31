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

# the kernel package keeps everything in /usr/lib/modules/<kver> (its %post, depmod, runs with the initramfs below).
# A package from v3.5.13 or older (v3.5.12 is still pinned in pins.env) put the kernel in /boot and also carried the
# Wi-Fi and Bluetooth helpers that are in features/ now (into /usr/local, which links to /var/usrlocal): those copies go.
mkdir -p /var/usrlocal/bin /var/usrlocal/sbin
rpm -i --nodeps --noscripts --nosignature --replacefiles "$CTX"/kernel/linux-ps5-*.rpm
KVER=$(ls /usr/lib/modules)
[ "$(echo "$KVER" | wc -l)" = 1 ] || { echo "expected one kernel, got: $KVER"; exit 1; }
for f in vmlinuz config System.map; do
    [ ! -f "/boot/$f-$KVER" ] || mv "/boot/$f-$KVER" "/usr/lib/modules/$KVER/$f"
done
[ -f "/usr/lib/modules/$KVER/vmlinuz" ] || { echo "the kernel package has no vmlinuz for $KVER"; exit 1; }
rm -f /var/usrlocal/sbin/ps5-* /etc/modules-load.d/moal \
      /etc/systemd/system/ps5-stage-gpu-firmware.service /etc/systemd/system/*.wants/ps5-stage-gpu-firmware.service \
      /etc/systemd/system/bluetooth.service.wants/ps5-bt-sync.service

# out-of-tree modules built for this kernel (kmods/modules.list): Bazzite's own went with its kernel.
# Their udev rules, options and user-space parts come with Bazzite's packages, which are not kmod-*.
for d in "$CTX"/kmods/*/; do
    [ -d "$d" ] || continue
    install -Dm644 -t "/usr/lib/modules/$KVER/extra/$(basename "$d")" "$d"*.ko
done
# for the initramfs (90ps5-rollback), built with the modules because this stage has no compiler
if [ -f "$CTX/kmods/ps5-kexec-load" ]; then
    install -Dm755 "$CTX/kmods/ps5-kexec-load" /usr/bin/ps5-kexec-load
else
    echo "::warning::no ps5-kexec-load: an automatic rollback needs the loader run again"
fi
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
#     fetched at build time by build_files/fetch-bt-sync.sh; the PS5 files themselves are in features/
install -Dm755 "$CTX/deck/tools/ps5-report.sh" /usr/bin/ps5-report
install -Dm755 "$CTX/deck/tools/ps5-harvest.sh" /usr/bin/ps5-harvest
install -Dm755 "$CTX/deck/tools/ps5-m2-install.sh" /usr/bin/ps5-m2-install
install -Dm755 "$CTX/build_files/ps5-bt-sync" /usr/bin/ps5-bt-sync
# the release's loader, which ps5-bootc-sync keeps in the boot partition's ps5_autoloader folder (#77)
for f in "$CTX"/build_files/bazzite-bootc-loader-*.elf; do [ -f "$f" ] && install -Dm644 "$f" "/usr/share/ps5-bazzite-deck/loader/${f##*/}"; done
if ls /usr/share/ps5-bazzite-deck/loader/*.elf >/dev/null 2>&1; then echo "loader for ps5_autoloader: $(ls /usr/share/ps5-bazzite-deck/loader/)"; else echo "WARNING: no bazzite-bootc-loader-*.elf in the build context: this image has no ps5_autoloader loader"; fi
sed -i -e 's#/usr/local/s\?bin/#/usr/bin/#g' -e 's#/usr/local/share/#/usr/share/#g' /usr/bin/ps5-report /usr/bin/ps5-m2-install /usr/bin/ps5-bt-sync
# --- RADV with DirectMesh (Mesh shaders, original PS5 and Slim) and the Pro's int8 matrix instructions (mesa/)
for d in lib64 lib; do
    [ -e "/usr/$d/libvulkan_radeon.so" ] || continue
    install -m755 "$CTX/radv/$d/libvulkan_radeon.so" "/usr/$d/libvulkan_radeon.so"
    ! ldd -r "/usr/$d/libvulkan_radeon.so" 2>&1 | grep -E "not found|undefined symbol" ||
        { echo "/usr/$d/libvulkan_radeon.so doesn't load against this image"; exit 1; }
done
# --- MangoHud that shows the fan's duty (mangohud/), unless Bazzite has moved to a version we have no build of
if [ -f "$CTX/mangohud/mangoapp" ]; then
    install -m755 "$CTX/mangohud/mangoapp" /usr/bin/mangoapp
    install -m755 -t /usr/lib64/mangohud "$CTX"/mangohud/libMangoHud{,_opengl}.so
    for f in /usr/bin/mangoapp /usr/lib64/mangohud/libMangoHud{,_opengl}.so; do
        ! ldd -r "$f" 2>&1 | grep -E "not found|undefined symbol" || { echo "$f doesn't load against this image"; exit 1; }
    done
fi

if [ ! -e /usr/sbin/kexec ]; then
    install -Dm755 "$CTX/build_files/kexec-shim" /usr/bin/kexec
fi
bash "$CTX/build_files/bt-mainconf.sh" /etc/bluetooth/main.conf
bash "$CTX/build_files/automount-skip-mounted.sh"
bash "$CTX/build_files/kwin-rules.sh"

# --- vDS Mango, built against this exact Bazzite base in the vdsmango Containerfile stage
V=$CTX/vdsmango/usr
install -Dm755 "$V/bin/vdsd" /usr/bin/vdsd
install -Dm755 "$V/bin/vdsctl" /usr/bin/vdsctl
install -Dm755 "$V/bin/vds-mango" /usr/bin/vds-mango
install -Dm644 "$V/share/applications/vds-mango.desktop" /usr/share/applications/vds-mango.desktop
install -Dm644 "$V/share/icons/hicolor/scalable/apps/vds-mango.svg" /usr/share/icons/hicolor/scalable/apps/vds-mango.svg
install -Dm644 "$V/share/polkit-1/actions/io.github.m0n7y5.vds-mango.policy" /usr/share/polkit-1/actions/io.github.m0n7y5.vds-mango.policy
install -Dm755 "$V/share/vds-mango/setup-helper.sh" /usr/share/vds-mango/setup-helper.sh
install -Dm644 "$V/share/wireplumber/wireplumber.conf.d/99-vds-dualsense-wireplumber.conf" /usr/share/wireplumber/wireplumber.conf.d/99-vds-dualsense-wireplumber.conf
install -Dm644 "$V/lib/systemd/system/vdsd.service" /usr/lib/systemd/system/vdsd.service
install -Dm644 "$V/lib/udev/rules.d/72-vds-dualsense-hide.rules" /usr/lib/udev/rules.d/72-vds-dualsense-hide.rules
systemctl enable vdsd.service

# --- the PS5 files, one folder per feature (features/README.md): each one's files/ is laid over /, and the
#     units listed in its units file are enabled
for f in "$CTX"/features/*/; do
    cp -a "$f/files/." /
done
mapfile -t units < <(cat "$CTX"/features/*/units)
systemctl enable "${units[@]}"
# The Game Mode hook (/etc/gamescope-session-plus/sessions.d/steam) relies on these in Bazzite's session script
for k in CLIENT_CONFIG_DIR_ETC post_gamescope_start gamescope_pid; do
    grep -qs "$k" /usr/share/gamescope-session-plus/gamescope-session-plus ||
        echo "::warning::gamescope-session-plus has no $k: Game Mode doesn't restart by itself after a gamescope crash"
done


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

# --- image signature, once a public key ships in features/updates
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
directmesh=$(cat "$CTX/radv/DIRECTMESH")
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
# Steam's update button is Bazzite's (uupd, which runs bootc upgrade). Without the boot partition it offers nothing: an
# M.2 install that starts without its boot USB drive would keep starting the old kernel on the new system.
O=/usr/libexec/ogc/os-update
sed -i '/^if ! command -v uupd/i [ -e /dev/ps5-boot ] || exit 7' "$O"
grep -qxF '[ -e /dev/ps5-boot ] || exit 7' "$O"

# Plymouth's default theme (bgrt) draws around the firmware's logo, and the PS5 has none: a black screen until Game
# Mode (dirtymisfit). spinner is the same animation with Bazzite's logo, without the firmware picture.
if command -v plymouth-set-default-theme >/dev/null; then plymouth-set-default-theme spinner; else echo "::warning::no plymouth-set-default-theme: the boot splash stays black"; fi

# --- initramfs last (amdgpu loads from it), as Bazzite's build-initramfs.sh
mkdir -p /var/roothome   # /root links here; dracut fails without it
cp /usr/lib/os-release /tmp/os-release
sed -Ei '/^((OSTREE_)?(IMAGE_)?VERSION|PRETTY_NAME|BUILD_ID|BOOTLOADER_NAME|IMAGE_ID)=/d' /usr/lib/os-release
DRACUT_NO_XATTR=1 dracut --no-hostonly --reproducible --zstd --add ostree --add fido2 --add ps5-ostree-path --add ps5-dumps \
    --add ps5-rollback \
    --kver "$KVER" --force "/usr/lib/modules/$KVER/initramfs.img"
# the listing goes to a file: piped, grep -q closes the pipe at its match and pipefail turns that into a failure
lsinitrd "/usr/lib/modules/$KVER/initramfs.img" > /tmp/initramfs.list
for w in ostree-prepare-root.service.wants/ps5-ostree-path.service initrd.target.wants/ps5-dumps.service \
    hooks/emergency/20-ps5-rollback-hook.sh usr/bin/ps5-rollback; do
    grep -q "$w" /tmp/initramfs.list || { echo "initramfs without $w"; exit 1; }
done
cp /tmp/os-release /usr/lib/os-release
chmod 0600 "/usr/lib/modules/$KVER/initramfs.img"

# --- cleanup, as Bazzite's cleanup.sh
# shellcheck disable=SC2114,SC2115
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
