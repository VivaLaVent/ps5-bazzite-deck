#!/usr/bin/env bash
# Intent: Steam's update button does nothing until ps5-steam-updates is on, and then only while an update could also
# start: SELinux for the updater, a boot partition for the loader, no other update waiting.
# OS_UPDATE=<Bazzite's own os-update> runs the same checks on the real script.
set -uo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
S=$REPO/image/features/updates/files/usr/bin/ps5-steam-updates
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
R=$T/root; mkdir -p "$T/bin" "$T/home" "$R/dev" "$R/run/ostree"
for c in selinuxenabled wget; do printf '#!/bin/sh\n[ ! -e "%s/no-%s" ]\n' "$T" "$c" > "$T/bin/$c"; done
printf '#!/bin/sh\necho "$@" >> "%s/uupd"\n[ "$1" != update-check ] || echo "update_available=true"\n' "$T" > "$T/bin/uupd"
printf '#!/bin/sh\nshift; exec "$@"\n' > "$T/bin/runcon"; chmod +x "$T"/bin/*

# Bazzite's script as far as it matters here, with the line build.sh puts in
if [ -n "${OS_UPDATE:-}" ]; then cp "$OS_UPDATE" "$T/os-update"; else cat > "$T/os-update" <<'EOS'
#!/usr/bin/bash
while [[ $# -gt 0 ]]; do case $1 in check) _CHECK=1 ;; --supports-duplicate-detection) _EXIT=1 ;; esac; shift; done
if [[ -n $_EXIT ]]; then
    exit 0
fi

if ! command -v uupd >/dev/null; then
    exit 7 # uupd not installed
fi
if [ -n "${_CHECK}" ]; then
    if uupd update-check | grep -q "true"; then exit 0; else exit 7; fi
else
    runcon ctx /usr/bin/uupd --json || exit 7
fi
EOS
fi
EXPR=$(sed -n "s/.*sed -i '\(\/^if ! command -v uupd[^']*\)' \"\$O\".*/\1/p" "$REPO/image/build_files/build.sh")
sed -i "$EXPR" "$T/os-update"
check "build.sh's line is in, once" "$(grep -cx '/usr/bin/ps5-steam-updates allowed || exit 7' "$T/os-update")" 1
sed -i "s#/usr/bin/ps5-steam-updates#sh '$S'#; s#/usr/bin/uupd#uupd#; s#/etc/bazzite#$T/etc-bazzite#; s#/tmp/upgrade-installed#$T/installed#g; s#/tmp/uupd_exit_code#$T/rc#g" "$T/os-update"
mkdir -p "$T/etc-bazzite/fixups"; touch "$T/etc-bazzite/fixups/first_steam_gamemode_boostrap"
steam() { rm -f "$T/uupd"; PATH=$T/bin:$PATH HOME=$T/home PS5_ROOT=$R bash "$T/os-update" "$@" > "$T/out" 2>&1; echo "$? $([ -e "$T/uupd" ] && echo asked || echo untouched)"; }
cmd() { PATH=$T/bin:$PATH PS5_ROOT=$R sh "$S" "$@" 2>&1; }

touch "$R/dev/ps5-boot"
check "off by default: no update, the updater isn't asked" "$(steam --enable-duplicate-detection check)" "7 untouched"
check "off by default: installing does nothing either" "$(steam --enable-duplicate-detection)" "7 untouched"
check "Steam's question what the script supports is still answered" "$(steam --supports-duplicate-detection)" "0 untouched"
check "status: off" "$(cmd)" "Steam's update button: off (ps5-steam-updates on)"
cmd on > /dev/null
check "on: Steam finds the update" "$(steam --enable-duplicate-detection check)" "0 asked"
check "on: Steam installs it" "$(steam --enable-duplicate-detection) $(grep -c json "$T/uupd")" "0 asked 1"; rm -f "$T/installed"
check "status: on" "$(cmd status)" "Steam's update button: on"
touch "$R/run/ostree/staged-deployment"
check "an update is installed already: not offered again" "$(steam check)" "7 untouched"
rm "$R/run/ostree/staged-deployment" "$R/dev/ps5-boot"
check "no boot drive: nothing is installed that couldn't start" "$(steam) $(steam check)" "7 untouched 7 untouched"
mkdir -p "$R/boot/efi"; touch "$R/boot/efi/cmdline.txt"
check "a boot partition mounted from fstab counts" "$(steam check)" "0 asked"
touch "$T/no-selinuxenabled"
check "no SELinux: the updater couldn't start, so nothing is offered" "$(steam check)" "7 untouched"
check "and status says why" "$(cmd | grep -c SELinux)" 1
rm "$T/no-selinuxenabled"; cmd off > /dev/null
check "off again" "$(steam check)" "7 untouched"
cmd maybe > /dev/null; check "anything else is refused" "$?" 1
exit $fail
