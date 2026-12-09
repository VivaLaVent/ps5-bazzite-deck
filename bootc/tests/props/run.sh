#!/usr/bin/env bash
# Each fixed bug as a rule, checked on generated cases (Hypothesis). PROPS_EXAMPLES=1000 looks harder.
set -euo pipefail
cd "$(dirname "$0")"
python3 -c 'import hypothesis' 2>/dev/null || python3 -m pip install -q --user --break-system-packages hypothesis ||
    { echo "Hypothesis is missing and pip couldn't install it: sudo apt install python3-hypothesis"; exit 1; }
PYTHONDONTWRITEBYTECODE=1 exec python3 -W ignore::ResourceWarning -m unittest discover -s . -p 'test_*.py' "$@"
