#!/usr/bin/bash
# MangoHud with patches/, 64-bit, built in the base image against its own libraries. Leaves <out dir> empty when the
# base image has another version than pins.env: an overlay detail must not hold MangoHud back or stop the image.
#   build-mangohud.sh <out dir>
set -euxo pipefail
M=$(cd "$(dirname "$0")" && pwd)
OUT=${1:?usage: build-mangohud.sh <out dir>}
. "$M/pins.env"
mkdir -p "$OUT"

base=$(rpm -q --whatprovides mangohud --qf '%{VERSION}\n' | sort -u | sed -n 1p) || true
if [ "$base" != "$MANGOHUD_VERSION" ]; then
    echo "::warning::Bazzite ships MangoHud $base, the patches are for $MANGOHUD_VERSION (image/mangohud/pins.env): the overlay's fan reads 0%"
    exit 0
fi

# as in mesa/build-radv.sh: Terra for the -devel packages that must match the installed libraries, and the arch on every one
dnf5 config-manager setopt terra.enabled=1 terra-mesa.enabled=1
dnf5 -y install --setopt=install_weak_deps=False gcc gcc-c++ meson ninja-build patch git-core pkgconf-pkg-config glslang python3-mako \
    {glibc-devel,libstdc++-devel,libstdc++-static,dbus-devel,json-devel,libglvnd-devel,libX11-devel,libXrandr-devel,libxkbcommon-devel,spdlog-devel,wayland-devel}.x86_64

W=$(mktemp -d)
# glfw-devel (its headers also need libXrandr-devel) asks for mesa-libGLU-devel, which Bazzite's exclusion of Fedora's Mesa leaves out and MangoHud doesn't use
dnf5 -y download --arch=x86_64 --destdir="$W/rpm" glfw-devel
rpm -i --nodeps "$W"/rpm/glfw-devel-*.rpm
pkg-config --exists --print-errors dbus-1 gl glfw3 nlohmann_json spdlog wayland-client x11 xkbcommon xrandr

git clone -q --depth 1 --branch "v$MANGOHUD_VERSION" "https://github.com/$MANGOHUD_REPO" "$W/src"
[ "$(git -C "$W/src" rev-parse HEAD)" = "$MANGOHUD_COMMIT" ] || { echo "v$MANGOHUD_VERSION is not $MANGOHUD_COMMIT"; exit 1; }
for p in "$M"/patches/*.patch; do patch -d "$W/src" -p1 -s --no-backup-if-mismatch < "$p"; done
# Terra's options, without the parts that aren't replaced; the bundled libraries come with checksums (subprojects/*.wrap)
meson setup "$W/b" "$W/src" --prefix=/usr --libdir=lib64 -Dbuildtype=release -Dmangoapp=true -Dmangohudctl=false \
    -Dinclude_doc=false -Dmangoplot=disabled -Dtests=disabled -Duse_system_spdlog=enabled -Dwith_wayland=enabled \
    -Dwith_xnvctrl=disabled
ninja -C "$W/b" src/mangoapp src/libMangoHud.so src/libMangoHud_opengl.so
install -m755 -s "$W"/b/src/{mangoapp,libMangoHud.so,libMangoHud_opengl.so} "$OUT/"
rm -rf "$W"
