#!/bin/bash
# shellcheck at warning level over every shell script in the repository (the Tests workflow runs this)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mapfile -t files < <(git ls-files | while read -r f; do
    [ -f "$f" ] || continue
    case "$f" in *.patch|*.md|*.py) continue ;; esac
    head -c 200 "$f" | grep -qE '^(#!.*\b(ba)?sh\b|# shellcheck shell=)' && echo "$f"
done)
echo "shellcheck: ${#files[@]} scripts"
shellcheck -x -S warning "${files[@]}"
