#!/bin/bash
# Write the commits of a tree made by kernel/scripts/tree.sh back into kernel/patches, in series order: the Nth
# commit after ps5-base replaces the Nth patch in the series. A new commit needs a new series line first.
# Usage: kernel/scripts/refresh.sh DIR
set -euo pipefail
K=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DIR=${1:?usage: refresh.sh DIR}
mapfile -t P < <(grep -o '^[^# ]*\.patch' "$K/patches/series")
mapfile -t C < <(git -C "$DIR" rev-list --reverse ps5-base..HEAD)
[ ${#P[@]} = ${#C[@]} ] || { echo "the series has ${#P[@]} patches, $DIR has ${#C[@]} commits after ps5-base"; exit 1; }
for i in "${!P[@]}"; do
  mkdir -p "$(dirname "$K/patches/${P[i]}")"
  git -C "$DIR" format-patch -q -1 -p -M -N --zero-commit --no-signature --stdout "${C[i]}" | sed 1d > "$K/patches/${P[i]}"
done
echo "${#P[@]} patches written; git diff shows what changed"
