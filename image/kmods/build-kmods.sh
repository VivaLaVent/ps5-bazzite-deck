#!/bin/bash
# Bazzite's out-of-tree modules are built for its kernel and go with it (build.sh removes kmod-*); every one of them
# is built here for ours (modules.list), against the build tree in our kernel package. A driver whose source is
# gone is left out with a warning; one that no longer compiles stops the build. VERSION in the output names what is in.
set -euo pipefail
OUT=$1
M=$(dirname "$(readlink -f "$0")")
W=/tmp/kmods
mkdir -p "$W/src" "$OUT"
none() { echo "::warning::no out-of-tree drivers in the image: $1"; exit 0; }
command -v rpm2cpio >/dev/null && command -v cpio >/dev/null || none "rpm2cpio or cpio missing"
rpm2cpio /kernel/linux-ps5-*.rpm | (cd "$W" && cpio -idm --quiet './usr/lib/modules/*') || none "the kernel package didn't unpack"
KVER=$(ls "$W/usr/lib/modules")
B=$W/usr/lib/modules/$KVER/build
[ -f "$B/Module.symvers" ] || none "no build tree in the kernel package"
dnf5 -y install --setopt=install_weak_deps=False gcc make >/dev/null || none "gcc and make didn't install"

# A tiny userspace helper for the initramfs rollback (90ps5-rollback): kexec into the previous deployment.
# The final image has no compiler, so it is built here and ships as a plain binary alongside the modules.
gcc -O2 -Wall -o "$OUT/ps5-kexec-load" "$M/ps5-kexec-load.c" || { echo "::error::ps5-kexec-load did not build"; exit 1; }

# RPM Fusion's wl-kmod: Broadcom's tarball (RPM Fusion's copy first, checked against its sources file), then the
# spec's patches in the spec's order. 1: source not available, 2: a patch no longer applies.
prep_wl() {
    local src=$1 f=hybrid-v35_64-nodebug-pcoem-6_30_223_271.tar.gz md5 n p
    md5=$(awk -v f="$f" '$2 == f {print $1}' "$src/sources")
    [ -n "$md5" ] || return 1
    curl -fsSL --retry 3 -o "$W/$f" "https://pkgs.rpmfusion.org/repo/pkgs/nonfree/wl-kmod/$f/$md5/$f" ||
        curl -fsSL --retry 3 -o "$W/$f" "https://docs.broadcom.com/docs-and-downloads/docs/linux_sta/$f" || return 1
    echo "$md5  $W/$f" | md5sum -c --quiet || return 1
    BDIR=$W/wl
    mkdir -p "$BDIR" && tar -xzf "$W/$f" -C "$BDIR" || return 1
    for n in $(sed -n 's/^%patch -P *\([0-9]*\) .*/\1/p' "$src/wl-kmod.spec"); do
        p=$(sed -n "s/^Patch$n: *//p" "$src/wl-kmod.spec")
        (cd "$BDIR" && GIT_DIR=/nonexistent git apply --whitespace=nowarn -p1 "$src/$p") || { echo "wl: $p doesn't apply"; return 2; }
    done
}

# name repo tag commit dir module...: fetched at the pinned commit (the tag is what VERSION shows)
build() {
    local name=$1 repo=$2 tag=$3 commit=$4 dir=$5 src=$W/src/$1 m rc
    shift 5
    { git init -q "$src" && git -C "$src" fetch -q --depth 1 "https://github.com/$repo" "$commit" &&
        git -C "$src" checkout -q FETCH_HEAD; } 2>/dev/null || { echo "$name: $repo $commit not available"; return 1; }
    # only the submodules the module itself needs (Looking Glass's others aren't all on GitHub)
    git -C "$src" submodule -q update --init --depth 1 -- "$dir" 2>/dev/null || { echo "$name: submodules not available"; return 1; }
    BDIR=$src/$dir
    if declare -F "prep_$name" >/dev/null; then
        "prep_$name" "$src" || { rc=$?; echo "$name: not prepared"; return "$rc"; }
    fi
    make -C "$B" M="$BDIR" modules > "$W/$name.log" 2>&1 || { tail -15 "$W/$name.log"; echo "$name: does not build"; return 2; }
    mkdir -p "$OUT/$name" || return 1
    for m in "$@"; do
        install -m644 "$BDIR/$m.ko" "$OUT/$name/" || return 2
    done
}

grep -v '^[[:space:]]*#' "$M/modules.list" | while read -r name repo tag commit dir mods; do
    [ -n "$name" ] || continue
    # shellcheck disable=SC2086  # the module names are one word each
    if build "$name" "$repo" "$tag" "$commit" "$dir" $mods; then
        echo "$name $tag" >> "$OUT/VERSION"
    else
        rc=$?
        rm -rf "${OUT:?}/${name:?}"
        if [ "$rc" = 2 ]; then echo "::error::$name $tag doesn't build against this kernel"; touch "$W/failed"; continue; fi
        echo "::warning::$name $tag left out of the image (source not available)"
    fi
done
[ ! -e "$W/failed" ] || exit 1
