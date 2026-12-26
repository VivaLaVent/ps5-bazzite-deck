#!/usr/bin/env bash
# Intent: the root filesystem is grown once. A growpart that failed is not taken for "nothing to grow": the marker
# stays away, so the next start tries again, instead of leaving the drive's free space unused for good.
set -uo pipefail
S=$(cd "$(dirname "$0")/.." && pwd)/image/features/install/files/usr/bin/ps5-grow-root
export T; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
mkdir -p "$T/bin" "$T/sys/class/block/nvme0n1p3"; echo 3 > "$T/sys/class/block/nvme0n1p3/partition"
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
stub findmnt 'echo /dev/nvme0n1p3'
stub lsblk 'echo nvme0n1'
stub growpart 'echo "growpart $*" >> "$T/ran"; exit "$GROW"'
stub unshare 'echo resize >> "$T/ran"; exit "$RESIZE"'
# run <growpart's exit code> <resize2fs's>: "<script failed or not>, <marker or not>: <what ran>"
run() {
    local r=failed
    rm -rf "$T/ran" "${T:?}/var"
    if GROW=$1 RESIZE=$2 PS5_ROOT="$T" PATH="$T/bin:$PATH" bash "$S" 2> /dev/null; then r=ok; fi
    echo "$r, $([ -e "$T/var/lib/ps5-bazzite-bootc/root-grown" ] && echo marker || echo no marker): $(tr '\n' ' ' < "$T/ran")"
}
G="growpart /dev/nvme0n1 3"
check "grown: marker" "$(run 0 0)" "ok, marker: $G resize "
check "nothing to grow: the filesystem is still resized, marker" "$(run 1 0)" "ok, marker: $G resize "
check "growpart failed: no marker, tried again at the next start" "$(run 2 0)" "failed, no marker: $G "
check "resize2fs failed: no marker" "$(run 0 1)" "failed, no marker: $G resize "
exit $fail
