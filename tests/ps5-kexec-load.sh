#!/usr/bin/env bash
# ps5-kexec-load starts a kernel, so only its PS5_KEXEC_DUMP way out runs here: the initrd it would start, checked
# with cpio. Skipped without gcc or cpio.
set -uo pipefail
R=$(cd "$(dirname "$0")/.." && pwd); SRC=$R/image/kmods/ps5-kexec-load.c
export KEXEC_PY=$R/image/features/reboot/files/usr/bin/ps5-kexec
for t in gcc cpio; do command -v $t >/dev/null || { echo "skip ps5-kexec-load: no $t"; exit 0; }; done
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }

gcc -O2 -Wall -Wextra -Werror -o "$D/kxl" "$SRC" 2> "$D/cc.log"; check "builds without warnings" "$?" 0
mkdir -p "$D/fw/lib/firmware/amdgpu" "$D/ex"
for p in ce me mec mec2 pfp rlc sdma sdma1; do printf 'FW-%s\n' "$p" > "$D/fw/lib/firmware/amdgpu/viola_$p.bin"; done
printf 'BASEINITRD13X' > "$D/base.img"   # 13 bytes: the archive has to start on the next 4-byte boundary
printf 'root=UUID=r rw prev  \n\n' > "$D/cmdline.txt"
dump() { PS5_KEXEC_DUMP=$D/out.img "$D/kxl" /bin/true "$D/base.img" "$D/cmdline.txt" "$1"; }

OUT=$(dump "$D/fw"); check "dump: exits 0" "$?" 0
check "the command line, without the file's trailing blanks" "$OUT" "root=UUID=r rw prev"
check "the initrd comes first, unchanged" "$(head -c 13 "$D/out.img")" BASEINITRD13X
(cd "$D/ex" && tail -c +17 "$D/out.img" | cpio -idm --quiet 2>/dev/null)
check "all eight firmware files follow, where amdgpu loads them" "$(find "$D/ex/usr/lib/firmware/amdgpu" -type f | wc -l)" 8
check "with their contents" "$(cat "$D/ex/usr/lib/firmware/amdgpu/viola_sdma1.bin")" FW-sdma1
check "the same archive ps5-kexec builds" "$(tail -c +17 "$D/out.img" | md5sum | cut -d' ' -f1)" "$(python3 -I -B - "$D" <<'PY'
import builtins, hashlib, importlib.machinery, importlib.util, os, sys
# ps5-kexec's own with_pro_firmware, reading the firmware from the test's folder instead of /run/ps5
d = sys.argv[1]
loader = importlib.machinery.SourceFileLoader("ps5_kexec", os.environ["KEXEC_PY"])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("ps5_kexec", loader)); loader.exec_module(m)
here = lambda f: f.replace("/run/ps5", d + "/fw", 1) if isinstance(f, str) else f
isfile, opn = os.path.isfile, open
os.path.isfile = lambda f: isfile(here(f))
builtins.open = lambda f, *a, **k: opn(here(f), *a, **k)
fd = m.with_pro_firmware(os.open(d + "/base.img", os.O_RDONLY))
print(hashlib.md5(os.read(fd, 1 << 20)[16:]).hexdigest())
PY
)"
rm "$D/fw/lib/firmware/amdgpu/viola_ce.bin"; dump "$D/fw" >/dev/null
check "firmware incomplete (every console but the Pro): the initrd as it is" "$(cat "$D/out.img")" BASEINITRD13X
"$D/kxl" /bin/true "$D/base.img" 2>/dev/null; check "wrong arguments: usage, exit 2" "$?" 2
PS5_KEXEC_DUMP=$D/o "$D/kxl" /bin/true "$D/base.img" "$D/none" "$D/fw" 2>/dev/null; check "no cmdline file: exit 1" "$?" 1
exit $fail
