#!/bin/bash
# Every shell script in the repository through shellcheck, at warning level (the Tests workflow runs this)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mapfile -t files < <(git ls-files | while read -r f; do
    [ -f "$f" ] || continue
    case "$f" in *.patch|*.md|*.py) continue ;; esac
    grep -qE '^(#!.*\b(ba)?sh\b|# shellcheck shell=)' <<< "$(head -c 200 "$f")" && echo "$f"
done)
echo "shellcheck: ${#files[@]} scripts"
shellcheck -x -S warning "${files[@]}"
