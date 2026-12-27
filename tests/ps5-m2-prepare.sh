#!/usr/bin/env bash
# Intent: ps5-m2-install --prepare gives an empty M.2 the same table m2_init (ps5-linux-tools) writes, and never
# touches a drive that has an install, lost one (#114) or comes from a PC. Disk images only.
# M2_INIT=<m2_init built for image files, which it takes from $DISK> compares with the original at more sizes.
set -uo pipefail
PATH=$PATH:/usr/sbin:/sbin
S=$(cd "$(dirname "$0")/.." && pwd)/tools/ps5-m2-install.sh
GOLD_1TB=cc524945050dc88accbbf5933316ae6607c76fec6fd3fee4d8a17cab57c40e16     # m2_init's table on 1953525168 sectors
GOLD_2TB=46f27a6b5c27a4ac50c337679ef780fae8f6ba1cfa660599402df245a617688d     # and on 4295067130, past 32 bits
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
# shellcheck source=/dev/null
. "$S" --functions-only
set +e   # the script sets -e; this test checks failures itself
export M2_SERIAL=50026B7686AABBCC
M2_STATE=$T/state; IMG=$T/m2.img; N=524288; ALT=$((N - 1 - 34224))
table() { { read_sectors "$1" 65536 10; read_sectors "$1" $(($2 - 1 - 34224 - 8)) 9; } | sha256sum | cut -d' ' -f1; }
fresh() { rm -rf "$IMG" "$M2_STATE" "$T/esp"; truncate -s $((N * 512)) "$IMG"; mkdir -p "$T/esp"
    # the PS5's own data at both ends, which nothing recognises
    head -c $((65536 * 512)) /dev/zero | tr '\0' 'P' | dd of="$IMG" conv=notrunc status=none
    head -c $((34224 * 512)) /dev/zero | tr '\0' 'P' | dd of="$IMG" bs=512 seek=$((ALT + 1)) conv=notrunc status=none; }
sum() { sha256sum "$IMG" | cut -d' ' -f1; }
run() { prepare_disk "$IMG" "$T/esp" "$M2_STATE" <<< "${1-yes}" 2>&1; }
refused() { local before out rc; before=$(sum); out=$(run yes); rc=$?
    check "$1: refused, nothing written" "$rc $([ "$(sum)" = "$before" ] && echo same) $(grep -c "$2" <<< "$out")" "1 same 1"; }

# --- the same table as m2_init, on sparse images of real sizes
for s in "1953525168 $GOLD_1TB" "4295067130 $GOLD_2TB"; do
    read -r n want <<< "$s"; rm -f "$T/big"
    if truncate -s $((n * 512)) "$T/big" 2>/dev/null; then
        prepare_disk "$T/big" "$T/none" <<< yes > /dev/null; check "m2_init's table on $n sectors" "$(table "$T/big" "$n")" "$want"
    else echo "skip: no sparse file of $n sectors here"; fi
done
if [ -n "${M2_INIT:-}" ]; then
    for n in 488397168 976773168 2000409264 3907029169 200001; do
        rm -f "$T/a" "$T/b"; truncate -s $((n * 512)) "$T/a" "$T/b"; DISK=$T/a "$M2_INIT" > /dev/null
        prepare_disk "$T/b" "$T/none" <<< yes > /dev/null; check "m2_init itself on $n sectors" "$(table "$T/b" "$n")" "$(table "$T/a" "$n")"
    done
fi

# --- an empty drive
fresh; before=$(sum); out=$(run no); check "anything but yes writes nothing" "$? $([ "$(sum)" = "$before" ] && echo same)" "1 same"
cp "$IMG" "$T/orig"; out=$(run); check "yes: done, and says what comes next" "$? $(grep -c '^Done. Next: sudo ps5-m2-install' <<< "$out")" "0 1"
check "only the table's own 19 sectors changed" "$(python3 - "$T/orig" "$IMG" <<'PY'
import sys
a, b = open(sys.argv[1], "rb"), open(sys.argv[2], "rb"); at, out = 0, []
while x := a.read(1 << 20):
    y = b.read(1 << 20)
    if x != y: out += [at + i // 512 for i in range(0, len(x), 512) if x[i:i + 512] != y[i:i + 512]]
    at += len(x) // 512
alt = at - 1 - 34224
print(set(out) <= set(range(65536, 65546)) | set(range(alt - 8, alt + 1)), {65536, 65537, 65538, alt - 8, alt} <= set(out))
PY
)" "True True"
check "what was there is saved" "$(cat "$M2_STATE"/before-prepare-*/{primary,backup}.bin | cmp - <(read_sectors "$T/orig" 65536 10; read_sectors "$T/orig" $((ALT - 8)) 9) && echo same)" same
save_table "$IMG" "$T/esp"; check "the installer can save this table" "$? $(meta_get "$T/esp/$META" backup_header)" "0 $ALT"
refused "a second time" "has its Linux partition already"

# --- an install that lost its table
fresh; run > /dev/null; dd if=/dev/zero of="$IMG" bs=512 seek=65536 count=10 conv=notrunc status=none
refused "the primary table is gone, the backup is there" "restore-steps"
dd if=/dev/zero of="$IMG" bs=512 seek=$((ALT - 8)) count=9 conv=notrunc status=none
cp "$IMG" "$T/bare"; mke2fs -q -t ext4 -F -L bazzite-bootc-m2 -E offset=$((67584 * 512)) "$IMG" 100M
refused "both tables are gone, the filesystem is there" "restore-steps"
cp "$T/bare" "$IMG"; run > /dev/null; save_table "$IMG" "$T/esp"; cp "$T/bare" "$IMG"
refused "only the saved copy on the boot partition is left" "saved in $T/esp"
M2_SERIAL=ANOTHER; run > /dev/null; check "a new drive while the old one's copy is still there" "$?" 0; M2_SERIAL=50026B7686AABBCC

# --- a drive from a PC
for l in gpt dos; do
    fresh; rm "$IMG"; truncate -s $((N * 512)) "$IMG"; echo ',,L' | sfdisk -q --label $l "$IMG"; refused "a $l table from a PC" "Format it in the PS5 system first"
done
fresh; rm "$IMG"; truncate -s $((N * 512)) "$IMG"; mke2fs -q -t ext4 -F "$IMG"; refused "a filesystem over the whole drive" "STOP"
IMG=$T/small; truncate -s 50M "$IMG"; refused "a drive that is too small" "too small"
IMG=$T/gone; out=$(run); check "no drive" "$? $(grep -c 'not found' <<< "$out")" "1 1"
exit $fail
