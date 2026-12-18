#!/bin/bash
# Write the commits of a tree made by kernel/scripts/tree.sh back into kernel/patches, in series order: the Nth
# commit after ps5-base replaces the Nth patch in the series, unless it is the same change with the same message.
# A new commit needs a new series line first.
# Usage: kernel/scripts/refresh.sh DIR
set -euo pipefail
K=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DIR=${1:?usage: refresh.sh DIR}
mapfile -t P < <(grep -o '^[^# ]*\.patch' "$K/patches/series")
mapfile -t C < <(git -C "$DIR" rev-list --reverse ps5-base..HEAD)
[ ${#P[@]} = ${#C[@]} ] || { echo "the series has ${#P[@]} patches, $DIR has ${#C[@]} commits after ps5-base"; exit 1; }
T=$(mktemp); trap 'rm -f "$T" "$T.msg"' EXIT
pid() { git -C "$DIR" patch-id --stable < "$1" | cut -d' ' -f1; }
# author, date, subject and message, however the mail lays them out
info() { git -C "$DIR" mailinfo "$T.msg" /dev/null < "$1"; cat "$T.msg"; }
n=0
for i in "${!P[@]}"; do
  f=$K/patches/${P[i]}
  mkdir -p "$(dirname "$f")"
  git -C "$DIR" format-patch -q -1 -p -M -N --zero-commit --no-signature --stdout "${C[i]}" | sed 1d > "$T"
  # the same change and message: the file stays as it is, so a patch kept byte for byte (rmux-*) is not re-diffed
  if [ -f "$f" ] && [ "$(pid "$f")" = "$(pid "$T")" ] && [ "$(info "$f")" = "$(info "$T")" ]; then
    continue
  fi
  cp "$T" "$f"; n=$((n + 1))
done
echo "${#P[@]} patches, $n rewritten; git diff shows what changed"
