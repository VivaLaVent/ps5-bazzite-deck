#!/usr/bin/env bash
# Intent (#126): Steam's automount script must not touch a partition that is already mounted (the boot partition),
# and must behave as before for every other one.
set -uo pipefail
G=$(cd "$(dirname "$0")/.." && pwd)/image/build_files/automount-skip-mounted.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
# a stand-in for the packaged script: records that it got as far as its fsck
printf '#!/bin/bash\nset -e\necho "fsck $*" >> "%s/ran"\n' "$T" > "$T/block-device-event.sh"; chmod +x "$T/block-device-event.sh"
# findmnt stand-in: only sda2 is mounted
mkdir "$T/bin"; printf '#!/bin/sh\ncase "$*" in *"/dev/sda2") echo /boot/efi; exit 0;; esac; exit 1\n' > "$T/bin/findmnt"; chmod +x "$T/bin/findmnt"
run() { rm -f "$T/ran"; PATH="$T/bin:$PATH" "$T/block-device-event.sh" "$@"; echo "rc=$? $(cat "$T/ran" 2>/dev/null)"; }

check "before: a mounted partition reaches fsck" "$(run add sda2)" "rc=0 fsck add sda2"
bash "$G" "$T/block-device-event.sh" > /dev/null
check "the script still starts with its interpreter line" "$(head -1 "$T/block-device-event.sh")" "#!/bin/bash"
check "mounted partition: left alone" "$(run add sda2)" "rc=0 "
check "full device path given: left alone too" "$(run add /dev/sda2)" "rc=0 "
check "another partition: as before" "$(run add sdb1)" "rc=0 fsck add sdb1"
check "remove events: as before, mounted or not" "$(run remove sda2)" "rc=0 fsck remove sda2"
check "no partition named: as before" "$(run add)" "rc=0 fsck add"
before=$(cat "$T/block-device-event.sh"); bash "$G" "$T/block-device-event.sh" > /dev/null
check "applied twice: unchanged" "$(cat "$T/block-device-event.sh")" "$before"
check "script not in the image: the build goes on" "$(bash "$G" "$T/missing" > /dev/null; echo $?)" "0"
printf '#!/usr/bin/python3\nprint("x")\n' > "$T/py"; bash "$G" "$T/py" > /dev/null
check "not a shell script: left alone" "$(sed -n 2p "$T/py")" 'print("x")'
printf '#!/usr/bin/env bash\necho hi\n' > "$T/envbash"; bash "$G" "$T/envbash" > /dev/null
check "env bash interpreter line: guarded" "$(grep -c findmnt "$T/envbash")" "1"
bash -n "$T/block-device-event.sh"; check "the result is valid shell" "$?" "0"
exit $fail
