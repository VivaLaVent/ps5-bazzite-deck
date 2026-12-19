#!/bin/bash
# Inside the builder container (kernel/build.sh runs it): compile the kernel in /work/linux, build the IW620 Wi-Fi
# driver against it from /work/mwifiex, and package both as the linux-ps5 RPM in /work/linux-bin.
# /work/linux has the patched source and .config; /kernel is the repository's kernel/ (read-only).
set -euo pipefail
cd /work/linux
RELEASE=${RELEASE:-1}
# set but empty: no "+" on the release; the suffix is CONFIG_LOCALVERSION (kernel/build.sh)
export LOCALVERSION=

echo "=== kernel ==="
make olddefconfig
make -j"$(nproc)" bzImage modules
KVER=$(make -s kernelrelease)
ST=/work/stage
rm -rf "$ST" && mkdir -p "$ST/usr/lib/modules"
make -s modules_install INSTALL_MOD_PATH="$ST/usr" INSTALL_MOD_STRIP=1
M=$ST/usr/lib/modules/$KVER
rm -f "$M/build" "$M/source"
# where Fedora keeps them; the image and rpm-ostree look for the kernel there
cp arch/x86/boot/bzImage "$M/vmlinuz"
cp .config "$M/config"
cp System.map "$M/System.map"
# headers for out-of-tree modules (image/kmods), as the kernel's own packages make them
srctree=/work/linux SRCARCH=x86 MAKE=make CC=gcc HOSTCC=gcc /work/linux/scripts/package/install-extmod-build "$M/build"

echo "=== IW620 Wi-Fi driver ==="
make -C /work/mwifiex KERNELDIR=/work/linux ARCH=x86 -j"$(nproc)"
install -Dm644 -t "$M/extra/ps5-iw620" /work/mwifiex/mlan.ko /work/mwifiex/moal.ko
depmod -b "$ST/usr" "$KVER"

echo "=== RPM ==="
LEGACY=()
if [ -d /work/legacy-etc ]; then
    cp -a /work/legacy-etc "$ST/etc"
    LEGACY=(--define "legacy_etc 1")
fi
rpmbuild -bb --quiet \
    --define "_topdir /work/rpmbuild" \
    --define "stagedir $ST" \
    --define "kver $KVER" \
    --define "ver ${KVER%%-*}" \
    --define "rel $RELEASE" \
    "${LEGACY[@]}" \
    /kernel/builder/linux-ps5.spec
mkdir -p /work/linux-bin
mv /work/rpmbuild/RPMS/x86_64/linux-ps5-*.rpm /work/linux-bin/
ls -l /work/linux-bin
