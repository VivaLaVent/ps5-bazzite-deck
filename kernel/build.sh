#!/bin/bash
# PS5 kernel RPM: Linux KERNEL_TAG + kernel/patches/series + kernel/config/ps5.config over rmux's config, and the IW620
# Wi-Fi driver (patches/mwifiex), compiled and packaged in kernel/builder's container.
# Usage: bash kernel/build.sh   -> $REPO/linux-bin/linux-ps5-<version>-<release>.x86_64.rpm
#   REPO        work directory, must not exist yet (default ~/ps5-build-7.3)
#   CCACHE_DIR  compiler cache kept between builds (default ~/.cache/ps5-kernel-ccache)
#   PATCHES     a patches/ directory to build instead of this one (its series and mwifiex/)
#   LOCALVERSION, RELEASE   the kernel's version suffix and the RPM release (default -viva, 1)
#   LEGACY_ETC=1  also package the /etc files the kernel package carried up to v3.5.12, for testing this kernel on
#                 an image from before then with rpm-ostree override replace
#   LINUX_URL, MWIFIEX_URL, NXP_MWIFIEX_URL  where the sources are cloned from
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCHES=$(cd "${PATCHES:-$SRC/patches}" && pwd)
REPO="${REPO:-$HOME/ps5-build-7.3}"
CCACHE_DIR="${CCACHE_DIR:-$HOME/.cache/ps5-kernel-ccache}"

KERNEL_TAG=v7.3.9
MWIFIEX_COMMIT=1ce8d66
NXP_MWIFIEX_TAG=lf-6.18.2_1.0.0

[ -d "$REPO" ] && { echo "$REPO already exists. Remove it (rm -rf $REPO) or set REPO."; exit 1; }
for t in git docker curl python3 sha256sum; do command -v $t >/dev/null || { echo "missing tool: $t"; exit 1; }; done
mkdir -p "$REPO" "$CCACHE_DIR"
REPO=$(cd "$REPO" && pwd)

echo "==> 1. kernel source: $KERNEL_TAG + patches/series"
git clone -q --branch "$KERNEL_TAG" --depth 1 "${LINUX_URL:-https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git}" "$REPO/linux"
grep -o '^[^# ]*\.patch' "$PATCHES/series" | while read -r p; do
    git -C "$REPO/linux" apply "$PATCHES/$p" || { echo "FAIL: $p does not apply"; exit 1; }
done
# committed and at an annotated tag, so the release is exactly <version>-viva (no "+" or "-dirty")
git -C "$REPO/linux" add -A
git -C "$REPO/linux" -c user.name=ps5-bazzite-deck -c user.email=ps5-bazzite-deck@users.noreply.github.com commit -qm "PS5 patches"
git -C "$REPO/linux" -c user.name=ps5-bazzite-deck -c user.email=ps5-bazzite-deck@users.noreply.github.com tag -f -a "$KERNEL_TAG" -m "$KERNEL_TAG with PS5 patches"

echo "==> 2. config and firmware"
(cd "$SRC/base" && sha256sum -c --quiet SHA256SUMS) || { echo "kernel/base does not match kernel/base/SHA256SUMS"; exit 1; }
# the config builds in amdgpu/ps5_vcn.bin from ../ps5-linux-patches/firmware (CONFIG_EXTRA_FIRMWARE_DIR)
bash "$SRC/base/vcn-firmware.sh" "$REPO/ps5-linux-patches/firmware/amdgpu/ps5_vcn.bin"
cp "$SRC/base/config" "$REPO/linux/.config"
# rmux's config with ours on top (kernel/config/ps5.config; olddefconfig in the container does the rest)
C=$REPO/linux/.config
# shellcheck source=kernel/scripts/config.sh
. "$SRC/scripts/config.sh"
cfg_file "$SRC/config/ps5.config"
cfg "CONFIG_LOCALVERSION=\"${LOCALVERSION:--viva}\""

echo "==> 3. IW620 Wi-Fi driver source: NXP mwifiex $NXP_MWIFIEX_TAG + patches/mwifiex/series"
git clone -q "${MWIFIEX_URL:-https://github.com/ps5-linux/ps5-linux-mwifiex}" "$REPO/ps5-linux-mwifiex"
git -C "$REPO/ps5-linux-mwifiex" -c advice.detachedHead=false checkout -q "$MWIFIEX_COMMIT"
git clone -q --depth 1 --branch "$NXP_MWIFIEX_TAG" "${NXP_MWIFIEX_URL:-https://github.com/nxp-imx/mwifiex.git}" "$REPO/mwifiex"
grep -v '^#' "$PATCHES/mwifiex/series" | while read -r p; do
    case "$p" in
        ps5-linux-mwifiex:*) f=$REPO/ps5-linux-mwifiex/${p#ps5-linux-mwifiex:} ;;
        *) f=$PATCHES/mwifiex/$p ;;
    esac
    git -C "$REPO/mwifiex" apply "$f" || { echo "FAIL: mwifiex $p does not apply"; exit 1; }
done

if [ "${LEGACY_ETC:-0}" = 1 ]; then
    # what the image has there today, from image/features; modules-load.d/moal was never read (no .conf)
    F=$SRC/../image/features L=$REPO/legacy-etc
    install -Dm644 "$F/wifi/files/etc/modprobe.d/moal.conf" "$L/modprobe.d/moal.conf"
    install -Dm644 /dev/null "$L/modules-load.d/moal" && echo moal > "$L/modules-load.d/moal"
    install -Dm644 -t "$L/systemd/system" "$F/wifi/files/etc/systemd/system/ps5-stage-firmware.service" \
        "$F/bluetooth/files/etc/systemd/system/ps5-bt-quiet.service"
    mkdir -p "$L/systemd/system/sysinit.target.wants" "$L/systemd/system/multi-user.target.wants"
    ln -s ../ps5-stage-firmware.service "$L/systemd/system/sysinit.target.wants/ps5-stage-firmware.service"
    ln -s ../ps5-bt-quiet.service "$L/systemd/system/multi-user.target.wants/ps5-bt-quiet.service"
fi

echo "==> 4. compile and package (kernel/builder)"
docker build -q -t ps5-kernel-builder "$SRC/builder" >/dev/null
docker run --rm --user "$(id -u):$(id -g)" -e RELEASE="${RELEASE:-1}" \
    -v "$REPO":/work -v "$SRC":/kernel:ro -v "$CCACHE_DIR":/ccache ps5-kernel-builder bash /kernel/builder/build.sh
grep -E '^CONFIG_LSM=|^CONFIG_DEBUG_INFO_BTF=|^CONFIG_MT7921E=|^CONFIG_MODULE_ALLOW_BTF_MISMATCH=|^CONFIG_NF_CONNTRACK_NETBIOS_NS=|^CONFIG_RTC_HCTOSYS=|^CONFIG_EROFS_FS=|^CONFIG_ACPI_EC=' "$REPO/linux/.config"
ls -l "$REPO"/linux-bin/linux-ps5-*.rpm
