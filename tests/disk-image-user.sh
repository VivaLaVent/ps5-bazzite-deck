#!/bin/bash
# A flashed image has no installer and no first-run wizard: without this user nobody can log in (v3.4, v3.4.1).
set -u
C=$(cd "$(dirname "$0")/.." && pwd)/image/disk/config.toml
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
q() { python3 -c "import tomllib,sys; u=tomllib.load(open(sys.argv[1],'rb')).get('customizations',{}).get('user',[]); print($1)" "$C" 2>/dev/null; }
check "the disk image defines exactly one user" "$(q 'len(u)')" 1
check "it has a name" "$(q 'bool(u[0].get("name"))')" True
check "it has a password" "$(q 'bool(u[0].get("password"))')" True
check "it may use sudo (wheel)" "$(q '"wheel" in u[0].get("groups", [])')" True
exit $fail
