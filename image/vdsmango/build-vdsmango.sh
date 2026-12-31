#!/usr/bin/bash
# vDS Mango, built in the exact Bazzite base image and staged under <out dir>.
#   build-vdsmango.sh <out dir>
set -euxo pipefail
M=$(cd "$(dirname "$0")" && pwd)
OUT=${1:?usage: build-vdsmango.sh <out dir>}
. "$M/pins.env"
mkdir -p "$OUT"

dnf5 install -y --setopt=install_weak_deps=False \
    git gcc-c++ make cmake pkgconf-pkg-config opus-devel systemd-devel dbus-devel \
    qt6-qtbase-devel qt6-qtsvg-devel
dnf5 clean all

W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir "$W/src"
git -C "$W/src" init -q
git -C "$W/src" fetch -q --depth 1 "https://github.com/$VDSMANGO_REPO" "$VDSMANGO_COMMIT"
git -C "$W/src" checkout -q FETCH_HEAD
[ "$(git -C "$W/src" rev-parse HEAD)" = "$VDSMANGO_COMMIT" ] ||
    { echo "$VDSMANGO_REPO is not $VDSMANGO_COMMIT"; exit 1; }

cmake -S "$W/src" -B "$W/build" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr -DINSTALL_SERVICE=YES
cmake --build "$W/build" -j"$(nproc)"
DESTDIR="$OUT" cmake --install "$W/build"
install -Dm644 "$W/src/data/72-vds-dualsense-hide.rules" \
    "$OUT/usr/lib/udev/rules.d/72-vds-dualsense-hide.rules"
