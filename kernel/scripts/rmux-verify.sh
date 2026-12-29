#!/bin/bash
# The rmux-*.patch files in the series are rmux's linux.patch split by file, each file's section byte for byte, every
# file in exactly one of them; the files 00-base/ps5-rmux.patch re-anchors are the only ones left out.
# Usage: kernel/scripts/rmux-verify.sh [LINUX_PATCH]   (default: fetched with rmux-base.sh)
set -euo pipefail
K=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ORIG=${1:-}
if [ -z "$ORIG" ]; then
  T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
  ORIG=$T/linux.patch
  bash "$K/scripts/rmux-base.sh" "$ORIG"
fi
python3 - "$ORIG" "$K/patches" <<'PY'
import glob, re, sys
orig, patches = sys.argv[1:]
LEFT_OUT = {"drivers/bluetooth/btusb.c", "drivers/gpu/drm/amd/amdgpu/vcn_v2_0.c",
            "drivers/gpu/drm/amd/display/amdgpu_dm/amdgpu_dm.c",
            "drivers/gpu/drm/amd/display/amdgpu_dm/amdgpu_dm_connector.c", "drivers/usb/host/xhci-ring.c",
            "drivers/gpu/drm/amd/amdgpu/amdgpu_ucode.c"}

def sections(text):
    """file -> its 'diff --git' section, up to the next one or the mail signature."""
    text = text.split("\n-- \n")[0]
    parts = re.split(r"(?m)^(?=diff --git )", text)
    return {re.match(r"diff --git a/(\S+) ", p).group(1): p.rstrip("\n") for p in parts if p.startswith("diff --git ")}

want = sections(open(orig, encoding="utf-8").read())
got, fail = {}, 0
for path in sorted(glob.glob(f"{patches}/*/rmux-*.patch")):
    for f, sec in sections(open(path, encoding="utf-8").read()).items():
        if f in got:
            print(f"FAIL {f} is in two rmux patches"); fail = 1
        got[f] = sec
for f in sorted(set(want) | set(got)):
    if f in LEFT_OUT:
        if f in got:
            print(f"FAIL {f} belongs to 00-base/ps5-rmux.patch"); fail = 1
    elif f not in got:
        print(f"FAIL {f} is in no rmux patch"); fail = 1
    elif f not in want:
        print(f"FAIL {f} is not in rmux's linux.patch"); fail = 1
    elif got[f] != want[f]:
        print(f"FAIL {f} differs from rmux's linux.patch"); fail = 1
print(f"{len(got)} files from rmux's linux.patch, {len(LEFT_OUT)} re-anchored in 00-base/ps5-rmux.patch: "
      + ("FAIL" if fail else "byte for byte"))
sys.exit(fail)
PY
