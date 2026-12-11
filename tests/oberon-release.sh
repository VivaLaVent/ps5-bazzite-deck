#!/usr/bin/env bash
set -euo pipefail
python3 -B "$(dirname "$0")/test-oberon-release.py"
