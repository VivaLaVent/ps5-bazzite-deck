#!/usr/bin/env bash
# Intent: ps5-vram only ever writes a size the loader takes (hex bytes, whole GB from 2 to 8), and says when it applies.
set -uo pipefail
S=$(cd "$(dirname "$0")/.." && pwd)/image/features/install/files/usr/bin/ps5-vram
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
has() { if grep -qF -- "$3" <<< "$2"; then echo "ok   $1"; else echo "FAIL $1: '$3' is not in '$2'"; fail=1; fi; }
E=$T/boot/efi G=$T/sys/class/drm/card0/device
fresh() { rm -rf "${T:?}"/*; mkdir -p "$E" "$G"; echo quiet > "$E/cmdline.txt"; echo 0x80000000 > "$E/vram.txt"; echo 2147483648 > "$G/mem_info_vram_total"; }
vram() { PS5_ROOT=$T sh "$S" "$@" 2>&1; }
# what the loader reads: strtoull(..., 16) of at most 15 characters, the line end cut off
loader() { local v; v=$(head -c 15 "$E/vram.txt" | tr -d '\r\n'); v=${v#0x}; echo $((16#$v / 1048576)); }

for n in 2 3 4 5 6 7 8; do
    fresh; vram $n > /dev/null; check "$n GB reaches the loader" "$? $(loader)" "0 $((n * 1024))"
done
fresh; vram 6GB > /dev/null; check "6GB is 6" "$(cat "$E/vram.txt")" 0x180000000
vram default > /dev/null; check "default is what ps5-first-boot sets" "$(cat "$E/vram.txt")" \
    "$(grep -o 'echo 0x[0-9a-f]*' "$(dirname "$S")/ps5-first-boot" | head -1 | cut -c6-)"
for bad in 0 1 9 16 6.5 6144 0x180000000 180000000 -2 "2 GB" MB; do
    fresh; echo 0x180000000 > "$E/vram.txt"; vram "$bad" > /dev/null
    check "'$bad' is refused and changes nothing" "$? $(cat "$E/vram.txt")" "1 0x180000000"
done

fresh; check "status: in use and set are the same" "$(vram | xargs)" "VRAM: 2048 MB in use the next start with the loader: the same"
vram 6 > /dev/null; has "status after a change names the next start" "$(vram)" "the next start with the loader: 6144 MB"
has "a change says a warm reboot isn't enough" "$(vram 5)" "a warm reboot isn't enough"
has "the size in use again: nothing to restart for" "$(vram 2)" "VRAM: 2 GB, as now"
printf '180000000\r\n' > "$E/vram.txt"; has "a file from Windows without 0x is read as the loader does" "$(vram)" "6144 MB"
rm "$E/vram.txt"; has "without the file the loader takes 512 MB" "$(vram)" "512 MB"
echo 6GB > "$E/vram.txt"; has "a value that isn't hex is pointed out" "$(vram)" "not a size in hex bytes"
fresh; rm "$G/mem_info_vram_total"; has "no GPU driver: the set size is still shown" "$(vram)" "2048 MB"

fresh; rm "$E/cmdline.txt"; OUT=$(vram 4); check "no boot partition: fails" "$? $(cat "$E/vram.txt")" "1 0x80000000"
has "and says what to do" "$OUT" "plug in the boot USB drive"
fresh; mkdir "$E/vram.txt.new"; OUT=$(vram 4); check "a write that fails keeps the old size" "$? $(cat "$E/vram.txt")" "1 0x80000000"
exit $fail
