#!/bin/bash
# The PS5 kernel's unit tests: assemble Linux + patches/series as kernel/build.sh does, then run every KUnit test
# in drivers/ps5/.kunitconfig (the TMR map, identity, ICC codec, MP1 classes and budget, telemetry, DF, BAPM) in an
# x86_64 QEMU guest with KUnit's own runner, built with W=1. No console is needed.
# Usage: kernel/scripts/kunit.sh [WORKDIR]   (LINUX_URL overrides where the stable kernel is cloned from)
# Needs git, make, gcc, flex, bison, bc, libelf and libssl headers, python3 and qemu-system-x86_64; about 2 GB.
# A second run reuses WORKDIR's clone and build: only what changed is rebuilt.
set -euo pipefail
K=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
W=${1:-$(mktemp -d)}
mkdir -p "$W"
TAG=$(sed -n 's/^KERNEL_TAG=//p' "$K/build.sh")
[ -n "$TAG" ] || { echo "could not read KERNEL_TAG from $K/build.sh"; exit 1; }

echo "==> sources: Linux $TAG and patches/series"
[ -d "$W/linux" ] || git -c advice.detachedHead=false clone -q --depth 1 --branch "$TAG" \
  "${LINUX_URL:-https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git}" "$W/linux"
git -C "$W/linux" checkout -q -f "$TAG"
git -C "$W/linux" clean -qfdx
for p in $(grep -o '^[^# ]*\.patch' "$K/patches/series"); do
  git -C "$W/linux" apply "$K/patches/$p" || { echo "FAIL: $p does not apply"; exit 1; }
done

echo "==> KUnit (x86_64, QEMU)"
cd "$W/linux"
./tools/testing/kunit/kunit.py run --arch=x86_64 --kunitconfig=drivers/ps5 --build_dir="$W/build" \
  --jobs="$(nproc)" --make_options W=1 2>&1 | tee "$W/kunit.log"
