#!/bin/bash
# The PS5 kernel source as a git tree to work in: Linux at KERNEL_TAG, one commit for rmux's base (tagged ps5-base),
# then one commit per patch in kernel/patches/series, with that patch's author, date and message.
# Edit or reorder commits there (git rebase -i ps5-base), then write them back with kernel/scripts/refresh.sh DIR.
# Usage: kernel/scripts/tree.sh DIR   (LINUX_URL overrides where the stable kernel is cloned from)
set -euo pipefail
K=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DIR=${1:?usage: tree.sh DIR}
[ -e "$DIR" ] && { echo "$DIR already exists"; exit 1; }
TAG=$(sed -n 's/^KERNEL_TAG=//p' "$K/build.sh")
AMD=drivers/gpu/drm/amd
EXCLUDES=$(sed -n '/apply --exclude=/,/linux.patch$/p' "$K/build.sh" | grep -o -- '--exclude=[^ \\]*' | sed "s|\$AMD|$AMD|")
git -c advice.detachedHead=false clone -q --depth 1 --branch "$TAG" "${LINUX_URL:-https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git}" "$DIR"
id=(-c user.name=ps5-bazzite-deck -c user.email=ps5-bazzite-deck@users.noreply.github.com)
# shellcheck disable=SC2086
git -C "$DIR" apply $EXCLUDES "$K/base/linux.patch"
git -C "$DIR" add -A
git -C "$DIR" "${id[@]}" commit -qm "PS5: rmux's patch set (kernel/base, see PROVENANCE.md)"
git -C "$DIR" tag ps5-base
grep -o '^[^# ]*\.patch' "$K/patches/series" | while read -r p; do
  git -C "$DIR" "${id[@]}" am -q --committer-date-is-author-date "$K/patches/$p" || { echo "FAIL: $p"; exit 1; }
done
echo "$DIR: $(git -C "$DIR" rev-list --count ps5-base..HEAD) patches on $TAG + base"
