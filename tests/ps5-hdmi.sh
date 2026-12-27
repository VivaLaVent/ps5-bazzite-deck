#!/usr/bin/env bash
# Intent: an HDMI switch tried with ps5-hdmi is there for exactly one start and gone in the one after, whatever
# ps5-bootc-sync does in between, and "keep" makes it stay.
set -uo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
S=$REPO/image/features/display/files/usr/bin/ps5-hdmi SYNC=$REPO/image/features/updates/files/usr/bin/ps5-bootc-sync
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
has() { if grep -qF -- "$3" <<< "$2"; then echo "ok   $1"; else echo "FAIL $1: '$3' is not in '$2'"; fail=1; fi; }
E=$T/boot/efi P=$T/sys/module/hdmi/parameters STATE=$T/var/lib/ps5-bazzite-deck/hdmi-trial H=$(printf 'a%.0s' {1..64})
entry() { printf 'title a\nversion 1\noptions root=UUID=r rw ostree=/ostree/boot.0/default/%s/0 %s\nlinux /ostree/a-%s/vmlinuz\ninitrd /ostree/a-%s/initrd\n' "$H" "$1" "$H" "$H" > "$T/boot/loader/entries/a.conf"; }
fresh() {
    rm -rf "${T:?}"/*; mkdir -p "$E" "$P" "$T/proc" "$T/boot/loader/entries" "$T/boot/ostree/a-$H"
    echo k > "$T/boot/ostree/a-$H/vmlinuz"; echo i > "$T/boot/ostree/a-$H/initrd"; entry quiet; sync
    echo N > "$P/verde_vrr"; echo Y > "$P/verde_frl"; echo 1 > "$P/rgb_range"; echo -1 > "$P/audio_channels"
}
sync() { python3 -I "$SYNC" --boot "$T/boot" --esp "$E" > /dev/null; }
hdmi() { PS5_ROOT=$T python3 -I "$S" "$@" 2>&1; }
extra() { tr ' ' '\n' < "$E/cmdline.txt" | grep -E '^(hdmi|amdgpu)\.' | xargs; }
# one start: the loader reads cmdline.txt, ps5-bootc-sync and ps5-hdmi.service run; at power off ps5-bootc-sync again
start() { cp "$E/cmdline.txt" "$T/proc/cmdline"; sync; [ ! -e "$STATE" ] || hdmi boot > "$T/log"; sync; tr ' ' '\n' < "$T/proc/cmdline" | grep -E '^(hdmi|amdgpu)\.' | xargs; }

fresh; before=$(cat "$E/cmdline.txt"); hdmi try verde_vrr=on > /dev/null; sync
check "tried: the next start has it" "$(start)" "hdmi.verde_vrr=1"
check "that start took it out again" "$(cat "$E/cmdline.txt")" "$before"
has "status says it is a trial" "$(hdmi)" "This start tries hdmi.verde_vrr=1"
check "not kept: the start after is as before" "$(start)" ""
check "and the trial is over" "$([ -e "$STATE" ] && echo there || echo gone)" gone

fresh; hdmi try rgb_range=2 > /dev/null; start > /dev/null; hdmi keep > /dev/null
check "kept: there from now on" "$(start) $(start)" "hdmi.rgb_range=2 hdmi.rgb_range=2"
echo 2 > "$P/rgb_range"; hdmi try rgb_range=0 > /dev/null
check "another value over a kept one wins for one start" "$(start)" "hdmi.rgb_range=2 hdmi.rgb_range=0"
check "and leaves the kept one" "$(start)" "hdmi.rgb_range=2"
hdmi try rgb_range=0 > /dev/null; start > /dev/null; hdmi keep > /dev/null
check "keeping it replaces the old value" "$(start)" "hdmi.rgb_range=0"

fresh; entry "quiet hdmi.verde_frl=1"; sync; hdmi try verde_frl=off > /dev/null
check "an option set with rpm-ostree is overridden for one start" "$(start)" "hdmi.verde_frl=1 hdmi.verde_frl=0"
check "and is back afterwards" "$(start)" "hdmi.verde_frl=1"

fresh; hdmi try force_1080p=1 > /dev/null; check "1080p60 for one start" "$(start) / $(start)" "amdgpu.force_1080p=1 / "
fresh; hdmi try verde_vrr=1 > /dev/null; hdmi try audio_channels=6 > /dev/null
check "a second try replaces the first" "$(extra)" "hdmi.audio_channels=6"
hdmi drop > /dev/null; check "drop before the start" "$(extra) $([ -e "$STATE" ] && echo there || echo gone)" " gone"
hdmi try verde_vrr=1 > /dev/null; hdmi keep > /dev/null; check "keep before it was tried is refused" "$? $(extra)" "1 hdmi.verde_vrr=1"
hdmi drop > /dev/null; hdmi keep > /dev/null; check "keep without a trial is refused" "$?" 1

for bad in verde_vrr=2 verde_vrr= verde_vrr rgb_range=x "rgb_range=1 init=/bin/sh" nope=1 ../../kernel/x=1 force_1080p=0 rgb_range=1 verde_frl=on =1 ""; do
    fresh; hdmi try "$bad" > /dev/null; check "'$bad' is refused" "$? $(extra)" "1 "
done
fresh; rm "$E/cmdline.txt"; has "no boot partition: says so" "$(hdmi try verde_vrr=1)" "plug in the boot USB drive"
cp "$T/boot/loader/entries/a.conf" "$T/x"; echo "root=UUID=r" > "$T/proc/cmdline"; hdmi boot > /dev/null
check "a start that didn't have the option leaves the trial for the next one" "$(cut -d' ' -f2 "$STATE")" next
fresh; hdmi try verde_vrr=1 > /dev/null; cp "$E/cmdline.txt" "$T/proc/cmdline"; mkdir "$E/cmdline.txt.new"
hdmi boot > /dev/null; check "a boot partition that can't be written: fails, tries again next time" "$? $(cut -d' ' -f2 "$STATE")" "1 next"
rmdir "$E/cmdline.txt.new"; check "and then it is gone" "$(start) / $(start)" "hdmi.verde_vrr=1 / "
exit $fail
