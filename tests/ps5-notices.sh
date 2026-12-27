#!/usr/bin/env bash
# Intent: an update that didn't start and an automatic rollback reach the person at the TV once, a normal start says nothing.
set -uo pipefail
F=$(cd "$(dirname "$0")/.." && pwd)/image/features/updates/files
SYNC=$F/usr/bin/ps5-bootc-sync SHOW=$F/usr/libexec/ps5/ps5-notices
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
B=$T/boot E=$T/esp N=$T/notices
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
opts() { printf "root=UUID=r rw ostree=/ostree/boot.%s/default/%s/0" "${2:-0}" "$(printf "$1%.0s" {1..64})"; }
deployment() {
    local h; h=$(printf "$1%.0s" {1..64}); mkdir -p "$B/ostree/default-$h" "$B/loader/entries"
    echo "kernel-$1" > "$B/ostree/default-$h/vmlinuz-7.3"; echo "initrd-$1" > "$B/ostree/default-$h/initramfs-7.3.img"
    printf 'title Bazzite %s\nversion %s\noptions %s\nlinux /ostree/default-%s/vmlinuz-7.3\ninitrd /ostree/default-%s/initramfs-7.3.img\n' \
        "$1" "$2" "$(opts "$1")" "$h" "$h" > "$B/loader/entries/ostree-$1.conf"
}
sync() { python3 -I "$SYNC" --boot "$B" --esp "$E" --notices "$N" "$@" > "$T/log" 2>&1; }
start() { opts "$1" "${2:-0}" > "$T/running"; sync --cmdline "$T/running"; }
titles() { for f in "$N"/*; do [ -f "$f" ] && head -n1 "$f"; done | xargs -d '\n'; }
fresh() { rm -rf "$B" "$E" "$N"; mkdir -p "$E"; deployment a 1; deployment b 2; sync; }

fresh; check "a sync by hand or at shutdown: nothing to say" "$(titles)" ""
start b; check "the newest version runs: nothing to say" "$(titles)" ""
start b 1; check "the newest version runs under the other boot.N: nothing to say" "$(titles)" ""
start a; check "an update that didn't start is reported" "$(titles)" "The update hasn't started yet"
start b; check "and taken back once it runs" "$(titles)" ""
mv "$E" "$T/away"; start b; check "no boot drive, newest version runs (M.2): nothing to say" "$(titles)" ""
start a; check "no boot drive, an update waits: reported" "$(titles)" "The update hasn't started"
check "and says what to do" "$(grep -c "isn't plugged in" "$N/boot-partition")" 1
mv "$T/away" "$E"; sync; check "plugged in and synced by hand: taken back" "$(titles)" ""
# the kernel of a new default can't be read: stands in for a full or broken drive
deployment c 3; rm "$B/ostree/default-$(printf 'c%.0s' {1..64})/vmlinuz-7.3"
start b; check "a sync that fails is reported" "$? $(titles)" "1 The boot USB drive could not be updated"

# after ps5-rollback started a again, a confirms the start
printf '#!/bin/sh\n[ ! -e "%s/bootc-fails" ]\n' "$T" > "$T/bootc"; chmod +x "$T/bootc"
confirm() { opts "$1" > "$T/running"; PS5_BOOTC=$T/bootc sync --confirm-boot --cmdline "$T/running"; }
fresh; confirm b; check "a normal start confirmed: nothing to say" "$(titles)" ""
echo "failed 1" > "$E/ps5-auto-rollback.txt"; confirm b; check "one failed start before: nothing to say" "$(titles)" ""
rolled() { fresh; echo "rolled-back bbbbbbbbbbbb" > "$E/ps5-auto-rollback.txt"; touch "$E/path-override.txt"; }
rolled; confirm a; check "an automatic rollback is reported" "$(titles)" "The last update didn't start"
check "and that it went back by itself" "$(grep -c 'by itself' "$N/rollback")" 1
rolled; touch "$T/bootc-fails"; confirm a; check "a rollback that couldn't be finished says how" "$(grep -c 'sudo bootc rollback' "$N/rollback")" 1
fresh; python3 -I "$SYNC" --boot "$B" --esp "$E" --notices "$N" --dry-run --cmdline <(opts a) > /dev/null; check "a dry run writes no notice" "$(titles)" ""

# showing them
mkdir "$T/bin" "$T/xdg"
printf '#!/bin/sh\n[ -e "%s/ui" ]\n' "$T" > "$T/bin/pgrep"
# shellcheck disable=SC2016
printf '#!/bin/sh\n[ -e "%s/daemon" ] || exit 1\nfor a; do case "$a" in --*) ;; *) printf "%%s|" "$a" ;; esac; done >> "%s/shown"; echo >> "%s/shown"\n' "$T" "$T" "$T" > "$T/bin/notify-send"
chmod +x "$T"/bin/*; touch "$T/ui" "$T/daemon"
show() { rm -f "$T/shown"; PATH=$T/bin:$PATH XDG_RUNTIME_DIR=$T/xdg PS5_NOTICES=$N PS5_NOTICES_PAUSE=0 sh "$SHOW" > "$T/log" 2>&1; RC=$?; cat "$T/shown" 2>/dev/null; }
rm -rf "$N"; check "no notices at all: ends quietly" "$(show) $(show; echo "$RC")" " 0"
mkdir "$N"; printf 'Title\nWhat to do.\n' > "$N/one"; echo half > "$N/two.new"
check "a notice is shown with title and text, a half-written one isn't" "$(show)" "Title|What to do.|"
check "only once" "$(show)" ""
printf 'Title\nSomething else.\n' > "$N/one"; check "again when its text changed" "$(show)" "Title|Something else.|"
printf 'New\ntext\n' > "$N/three"; rm "$T/daemon"; show > /dev/null; check "nothing takes notifications: fails" "$RC" 1
touch "$T/daemon"; check "and the notice is still there for the next session" "$(show)" "New|text|"
rm "$T/ui"; printf 'Late\ntext\n' > "$N/three"; check "an unknown desktop still gets it" "$(show)" "Late|text|"
[ -e "$F/usr/lib/systemd/user/graphical-session.target.wants/ps5-notices.service" ]; check "the user service is enabled" "$?" 0
exit $fail
