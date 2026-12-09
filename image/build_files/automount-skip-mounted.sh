#!/bin/bash
# Steam's automount script (block-device-event.sh add <partition>) runs fsck on every partition udev announces. e2fsck
# refuses a mounted one; fsck.fat does not, so the boot partition the console starts from was "repaired" and written
# while mounted, at every start (jerkiz, #126). A partition that is already mounted is none of the automount's business.
set -eu
f=${1:-/usr/libexec/hwsupport/block-device-event.sh}
MARK='# ps5: skip a partition that is already mounted (#126)'
[ -f "$f" ] || { echo "automount: $f not in this image, nothing to guard"; exit 0; }
grep -qF "$MARK" "$f" && { echo "automount: already guarded"; exit 0; }
head -1 "$f" | grep -qE '^#!.*/(env )?(ba)?sh( |$)' || { echo "automount: $f is not a shell script, left alone"; exit 0; }
sed -i "1a $MARK\nif [ \"\${1-}\" = add ] \&\& [ -n \"\${2-}\" ] \&\& findmnt -n -S \"/dev/\${2##*/}\" > /dev/null 2>\&1; then exit 0; fi" "$f"
echo "automount: $f skips mounted partitions"
