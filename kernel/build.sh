#!/bin/bash
# PS5 kernel RPM: Linux KERNEL_TAG + kernel/patches/series + kernel/config/ps5.config over rmux's config, and the IW620
# Wi-Fi driver (patches/mwifiex), compiled and packaged in kernel/builder's container, with Docker or Podman.
# Usage: bash kernel/build.sh   -> $REPO/linux-bin/linux-ps5-<version>-<release>.x86_64.rpm
#   REPO        work directory, must not exist yet (default ~/ps5-build-7.3)
#   CCACHE_DIR  compiler cache kept between builds (default ~/.cache/ps5-kernel-ccache)
#   PATCHES     a patches/ directory to build instead of this one (its series and mwifiex/)
#   LOCALVERSION, RELEASE   the kernel's version suffix and the RPM release (default -viva, 1)
#   LINUX_URL, MWIFIEX_URL, NXP_MWIFIEX_URL  where the sources are cloned from
#   CONTAINER_ENGINE  docker or podman (default docker if its daemon answers, else podman)
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCHES=$(cd "${PATCHES:-$SRC/patches}" && pwd)
REPO="${REPO:-$HOME/ps5-build-7.3}"
CCACHE_DIR="${CCACHE_DIR:-$HOME/.cache/ps5-kernel-ccache}"

KERNEL_TAG=v7.3.11
MWIFIEX_COMMIT=1ce8d66
NXP_MWIFIEX_TAG=lf-6.18.2_1.0.0

if [ -z "${CONTAINER_ENGINE:-}" ]; then
    CONTAINER_ENGINE=docker
    ! docker info >/dev/null 2>&1 && command -v podman >/dev/null && CONTAINER_ENGINE=podman
fi

[ -d "$REPO" ] && { echo "$REPO already exists. Remove it (rm -rf $REPO) or set REPO."; exit 1; }
for t in git "$CONTAINER_ENGINE" curl python3 sha256sum; do command -v "$t" >/dev/null || { echo "missing tool: $t"; exit 1; }; done
mkdir -p "$REPO" "$CCACHE_DIR"
REPO=$(cd "$REPO" && pwd)

echo "==> 1. kernel source: $KERNEL_TAG + patches/series"
git clone -q --branch "$KERNEL_TAG" --depth 1 "${LINUX_URL:-https://github.com/gregkh/linux.git}" "$REPO/linux"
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

echo "==> 4. compile and package (kernel/builder)"
"$CONTAINER_ENGINE" build -q -t ps5-kernel-builder "$SRC/builder" >/dev/null
# Rootless Podman maps --user to a subordinate ID that cannot write the mounted folders; keep-id maps it to the caller.
# Asked of the binary, as "docker" can be Podman's stand-in.
userns=()
[[ $("$CONTAINER_ENGINE" --version) == podman* && $(id -u) != 0 ]] && userns=(--userns keep-id)
"$CONTAINER_ENGINE" run --rm "${userns[@]}" --user "$(id -u):$(id -g)" -e RELEASE="${RELEASE:-1}" \
    -v "$REPO":/work -v "$SRC":/kernel:ro -v "$CCACHE_DIR":/ccache ps5-kernel-builder bash /kernel/builder/build.sh
grep -E '^CONFIG_LSM=|^CONFIG_DEBUG_INFO_BTF=|^CONFIG_MT7921E=|^CONFIG_MODULE_ALLOW_BTF_MISMATCH=|^CONFIG_NF_CONNTRACK_NETBIOS_NS=|^CONFIG_RTC_HCTOSYS=|^CONFIG_EROFS_FS=|^CONFIG_ACPI_EC=' "$REPO/linux/.config"
ls -l "$REPO"/linux-bin/linux-ps5-*.rpm
