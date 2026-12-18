#!/bin/bash
# PS5 kernel RPM: Linux 7.3.9 + rmux's patch set (base/) + patches/series, built with ps5-linux-image's builder
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCHES=$(cd "${PATCHES:-$SRC/patches}" && pwd)

REPO="${REPO:-$HOME/ps5-build-7.3}"
OLD="${OLD:-$HOME/ps5-linux-image}"
BUILDER_COMMIT=8a04f65
KERNEL_TAG=v7.3.9
MWIFIEX_COMMIT=1ce8d66

[ -d "$REPO" ] && { echo "$REPO already exists. Remove it (rm -rf $REPO) or change REPO at the top of this script."; exit 1; }
for t in git docker curl python3 sha256sum; do command -v $t >/dev/null || { echo "missing tool: $t"; exit 1; }; done

echo "==> 1. builder ($BUILDER_COMMIT)"
git clone -q https://github.com/ps5-linux/ps5-linux-image "$REPO"
cd "$REPO"
git checkout -q "$BUILDER_COMMIT"
[ -d "$OLD/cache" ] && cp -r "$OLD/cache" cache && echo "    reusing download cache from $OLD/cache"

echo "==> 2. builder fixes"
# 2a. Wi-Fi driver: ps5-linux-mwifiex at a fixed commit; the builder applies its patches and sets ext_scan=2
B=docker/kernel-builder/build.sh
sed -i 's/MWIFIEX_REF:-main/MWIFIEX_REF:-'"$MWIFIEX_COMMIT"'/; s/^git -C "$PS5_MW" checkout "$MWIFIEX_REF" 2>\/dev\/null || true$/git -C "$PS5_MW" checkout -q "$MWIFIEX_REF"/; s/^git -C "$NXP_MW" apply "$PS5_MW\/ps5-iw620-no-tdls.patch"$/&\ngit -C "$NXP_MW" apply "$PS5_MW\/ps5-iw620-rest-resume.patch"/' "$B"
grep -q "checkout -q \"\$MWIFIEX_REF\"" "$B" && grep -q "ps5-iw620-no-tdls.patch" "$B" && [ "$(grep -c "ps5-iw620-rest-resume.patch" "$B")" = 1 ] && grep -q " ext_scan=2 " "$B" && ! grep -q "CONFIG_OBJTOOL=" "$B" || { echo "wifi driver edit failed"; exit 1; }
# 2c. pahole 1.31 instead of Debian trixie's 1.30, whose BTF Bazzite's LAVD scheduler (sched_ext) can't load
D=docker/kernel-builder/Dockerfile
sed -i 's/ dwarves / cmake git libdw-dev libelf-dev zlib1g-dev /' "$D"
cat >> "$D" << 'PAHOLE'
RUN git clone -q --depth 1 --branch v1.31 https://github.com/acmel/dwarves /tmp/dwarves \
 && cmake -S /tmp/dwarves -B /tmp/dwarves/build -DCMAKE_INSTALL_PREFIX=/usr -D__LIB=lib -DCMAKE_BUILD_TYPE=Release \
 && cmake --build /tmp/dwarves/build -j"$(nproc)" && cmake --install /tmp/dwarves/build && ldconfig && rm -rf /tmp/dwarves \
 && pahole --version | grep -qx v1.31
PAHOLE
grep -q "acmel/dwarves" "$D" && ! grep -q " dwarves " "$D" || { echo "pahole edit failed"; exit 1; }
# 2b. this repository's own driver patches (patches/mwifiex), after the builder's; they reach the container through
#     work/ps5-linux-patches, which the builder mounts at /ps5-linux-patches (copied there in step 3)
#     (each line lands right after the builder's last patch, so going through them in reverse keeps their order)
DP=("$PATCHES"/mwifiex/*.patch)
for ((i = ${#DP[@]} - 1; i >= 0; i--)); do
  p=${DP[i]}; [ -e "$p" ] || continue
  sed -i '/ps5-iw620-no-tdls.patch"$/a git -C "$NXP_MW" apply "/ps5-linux-patches/'"$(basename "$p")"'"' "$B"
  grep -q "/ps5-linux-patches/$(basename "$p")" "$B" || { echo "driver patch $(basename "$p") not wired in"; exit 1; }
done
grep -q -- '-v "$PATCHES_DIR":/ps5-linux-patches' build_image.sh || { echo "builder no longer mounts work/ps5-linux-patches"; exit 1; }
# 2c. video=DP-1:1920x1080@60 is rejected by the kernel on every connector probe ("User-defined mode not supported"); drop it
sed -i 's/ video=DP-1:1920x1080@60//' boot/cmdline.txt
sed -i ':again; s/\(^\|[[:space:]]\)idle=halt\([[:space:]]\|$\)/\1\2/; t again' boot/cmdline.txt
grep -q 'video=' boot/cmdline.txt && { echo 'cmdline edit failed'; exit 1; }

echo "==> 3. kernel source: $KERNEL_TAG + rmux's patch set (kernel/base) + patches/series"
# work/ps5-linux-patches is what the builder mounts at /ps5-linux-patches: rmux's patch and config, the VCN firmware
# the config builds in (CONFIG_EXTRA_FIRMWARE_DIR), and our driver patches for the container (step 2b)
KBASE=$SRC/base
(cd "$KBASE" && sha256sum -c --quiet SHA256SUMS) || { echo "kernel/base does not match kernel/base/SHA256SUMS"; exit 1; }
mkdir -p work/ps5-linux-patches
cp "$KBASE/linux.patch" work/ps5-linux-patches/
cp "$KBASE/config" work/ps5-linux-patches/.config
bash "$KBASE/vcn-firmware.sh" work/ps5-linux-patches/firmware/amdgpu/ps5_vcn.bin
for p in "$PATCHES"/mwifiex/*.patch; do [ ! -e "$p" ] || cp "$p" work/ps5-linux-patches/; done
# rmux's config with ours on top, every option set or added the same way (the builder's olddefconfig does the rest)
C=work/ps5-linux-patches/.config
cfg() { local o=${1%%=*}; o=${o#\# }; o=${o% is not set}; sed -i "/^$o=/d; /^# $o is not set$/d" "$C"; echo "$1" >> "$C"; }
cfg '# CONFIG_KEXEC_HANDOVER_ENABLE_DEFAULT is not set'   # KHO's default scratch (~1.6 GiB of movable-only CMA) is unusable for GPU buffers; ps5-kexec needs no handover
cfg 'CONFIG_LOCALVERSION="-viva"'
cfg CONFIG_SUSPEND=y
cfg CONFIG_PERF_EVENTS_AMD_UNCORE=y    # register AMD DF/L3 performance counters during boot
cfg 'CONFIG_LSM="landlock,lockdown,yama,integrity,selinux,bpf"'   # SELinux as on Bazzite (rmux's list started AppArmor)
cfg CONFIG_EROFS_FS=y                   # composefs, as on Bazzite: an EROFS image over overlayfs, mounted from the initrd
cfg CONFIG_OVERLAY_FS=y
cfg CONFIG_DEBUG_INFO_BTF=y
cfg CONFIG_USB_AUTOSUSPEND_DELAY=-1
cfg CONFIG_LOG_BUF_SHIFT=20
cfg CONFIG_MODULE_ALLOW_BTF_MISMATCH=y
cfg CONFIG_RTC_HCTOSYS=y                # the system time from the console's clock at boot (patches/ps5-rtc.patch)
cfg 'CONFIG_RTC_HCTOSYS_DEVICE="rtc0"'
cfg CONFIG_MT7921E=m
cfg CONFIG_NF_CONNTRACK_NETBIOS_NS=m    # firewalld's samba-client service
for o in LOGITECH_FF LOGIRUMBLEPAD2_FF LOGIG940_FF LOGIWHEELS_FF; do cfg "CONFIG_$o=y"; done   # wheel force feedback
# what Bazzite's out-of-tree drivers link against (image/kmods): ACPI EC and battery hooks (System76, AYANEO), and
# videobuf2's scatter-gather helper (Elgato's sc0710), which only drivers select: tw68 is the smallest that does
cfg CONFIG_ACPI_EC=y
cfg CONFIG_ACPI_BATTERY=m
cfg CONFIG_MEDIA_PCI_SUPPORT=y
cfg CONFIG_VIDEO_TW68=m
git clone -q --branch "$KERNEL_TAG" --depth 1 https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git work/linux73
# rmux's patch without the files Linux 7.3.6 and 7.3.8 changed under it: patches/ps5-rmux.patch carries his part of them
AMD=drivers/gpu/drm/amd
git -C work/linux73 apply --exclude=Makefile --exclude=drivers/bluetooth/btusb.c --exclude=$AMD/amdgpu/vcn_v2_0.c \
    --exclude=$AMD/display/amdgpu_dm/amdgpu_dm.c --exclude=$AMD/display/amdgpu_dm/amdgpu_dm_connector.c \
    --exclude=drivers/usb/host/xhci-ring.c ../ps5-linux-patches/linux.patch
grep -o '^[^# ]*\.patch' "$PATCHES/series" > work/series
while read -r p; do git -C work/linux73 apply "$PATCHES/$p"; done < work/series
# committed and at an annotated tag, so the release is exactly <version>-viva (no "+" or "-dirty")
git -C work/linux73 add -A
git -C work/linux73 -c user.name=ps5-bazzite-deck -c user.email=ps5-bazzite-deck@users.noreply.github.com commit -qm "PS5 patches"
git -C work/linux73 -c user.name=ps5-bazzite-deck -c user.email=ps5-bazzite-deck@users.noreply.github.com tag -f -a "$KERNEL_TAG" -m "$KERNEL_TAG with PS5 patches"
cp work/ps5-linux-patches/.config work/linux73/.config
cp -r work/ps5-linux-patches work/linux73/ps5-linux-patches
grep -E '^CONFIG_LSM=|^CONFIG_DEBUG_INFO_BTF=|^CONFIG_MT7921E=|^CONFIG_MODULE_ALLOW_BTF_MISMATCH=|^CONFIG_NF_CONNTRACK_NETBIOS_NS=|^CONFIG_RTC_HCTOSYS=|^CONFIG_EROFS_FS=|^CONFIG_ACPI_EC=' work/linux73/.config

echo "==> 4. kernel package"
./build_image.sh --kernel-only --distro bazzite-deck --kernel "$PWD/work/linux73"
ls -l linux-bin/linux-ps5-*.rpm
