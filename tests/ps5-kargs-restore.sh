#!/usr/bin/env bash
# Intent: after `rpm-ostree upgrade` drops the image's kernel options (#112) they come back,
# and options the user removed or changed on purpose do not.
set -uo pipefail
S=$(cd "$(dirname "$0")/.." && pwd)/image/features/boot/files/usr/bin/ps5-kargs-restore
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
mkdir -p "$D/kargs.d"
# the image's real options, as shipped
cp "$(dirname "$S")/../lib/bootc/kargs.d/10-ps5.toml" "$D/kargs.d/"
# Bazzite's own file, as the v3.4.5 image ships it: two options in one entry
printf 'kargs = ["quiet rhgb"]\n' > "$D/kargs.d/10-bazzite-plymouth.toml"
# stand-in for rpm-ostree: records what it was asked to append
printf '#!/bin/sh\necho "$@" >> "%s/calls"\n' "$D" > "$D/rpm-ostree"; chmod +x "$D/rpm-ostree"
FULL="$(python3 -I -c 'import tomllib,sys;print(" ".join(tomllib.load(open(sys.argv[1],"rb"))["kargs"]))' "$D/kargs.d/10-ps5.toml") rhgb"
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
run() { # image, cmdline
    echo "root=UUID=x rw $2" > "$D/cmdline"; rm -f "$D/calls"
    python3 -I "$S" --kargs-dir "$D/kargs.d" --cmdline "$D/cmdline" --state "$D/state.json" \
        --image "$1" --rpm-ostree "$D/rpm-ostree" > "$D/out" 2>&1
    sed 's/^kargs //; s/--append-if-missing=//g' "$D/calls" 2>/dev/null | tr -s ' \n' ' ' | sed 's/ $//'
}
drop() { local out=" $FULL "; for k in "$@"; do out=${out/ $k / }; done; echo $out; }

check "image with every option: nothing to do" "$(run A "$FULL")" ""
check "upgrade to B drops two options: both come back" \
    "$(run B "$(drop ttm.pages_limit=2621440 init_on_alloc=0)")" "ttm.pages_limit=2621440 init_on_alloc=0"
check "no restore while the dropped options are still pending" \
    "$(run B "$(drop ttm.pages_limit=2621440 init_on_alloc=0)")" ""
check "after the restart nothing is left to do" "$(run B "$FULL")" ""

check "one kargs.d entry holding two options is satisfied by both" "$(run B "$FULL")" ""
check "one of the two options dropped by an upgrade: only it is restored" "$(run Bx "$(drop rhgb)")" "rhgb"
run B "$FULL" >/dev/null

# the user deletes an option on image B (rpm-ostree kargs --delete): it stays deleted
check "same image, option deleted by the user: kept deleted" "$(run B "$(drop mitigations=off)")" ""
check "upgrade to C: an option removed before it stays removed" "$(run C "$(drop mitigations=off)")" ""
# the user's own value for an option the image sets once
check "own ttm.pages_limit value is kept after an upgrade" \
    "$(run D "$(drop ttm.pages_limit=2621440) ttm.pages_limit=3000000")" ""
check "a changed value on another upgrade is still kept" \
    "$(run E "$(drop ttm.pages_limit=2621440) ttm.pages_limit=3000000")" ""
# one console= left of the two the image sets: the other one is a missing option, not a changed value
run F "$FULL" >/dev/null
check "a missing second console= is restored" "$(run G "$(drop console=tty0)")" "console=tty0"

# an option the new image adds, which the old command line never had
python3 -I - "$D" <<'PY'
import sys; d=sys.argv[1]
t=open(d+"/kargs.d/10-ps5.toml").read()
assert t.count('"]\n') == 1
open(d+"/kargs.d/10-ps5.toml","w").write(t.replace('"]\n', '", "newkarg=1"]\n'))
PY
check "an option the new image adds is added" "$(run H "$FULL")" "newkarg=1"

# first run with no history restores what is missing
rm -f "$D/state.json"
check "no history: missing options are added" "$(run I "$(drop init_on_alloc=0 newkarg=1)")" "init_on_alloc=0 newkarg=1"
# the deployment holding the restored option is replaced before it ever starts (another upgrade, rpm-ostree cleanup -p)
run K "$(drop init_on_alloc=0 newkarg=1)" >/dev/null
check "restored, never started, missing again on the next image: restored again, not taken for a user's removal" \
    "$(run L "$(drop init_on_alloc=0 newkarg=1)")" "init_on_alloc=0 newkarg=1"
# a failed rpm-ostree writes no state, so the next start tries again
rm -f "$D/state.json"; printf '#!/bin/sh\nexit 1\n' > "$D/rpm-ostree"
run J "$(drop init_on_alloc=0)" >/dev/null
check "failed rpm-ostree leaves no state" "$([ -e "$D/state.json" ] && echo state || echo none)" none
exit $fail
