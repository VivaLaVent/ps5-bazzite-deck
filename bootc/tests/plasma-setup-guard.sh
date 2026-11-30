#!/bin/bash
set -u
D=$(cd "$(dirname "$0")/.." && pwd)/system_files/usr/lib/systemd/system/plasma-setup.service.d/10-ps5-only-without-a-user.conf
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
cmd=$(sed -n 's/^ExecCondition=\/usr\/bin\/sh -c "\(.*\)"$/\1/p' "$D" | sed 's/\$\$/$/g')
check "the drop-in has one ExecCondition" "$(grep -c '^ExecCondition=' "$D")" 1
guard() { printf '%s\n' "$@" > "$T/passwd"; sh -c "${cmd/getent passwd/cat $T/passwd}" >/dev/null 2>&1; echo $?; }
SYS='root:x:0:0:root:/root:/bin/bash' ; PS='plasma-setup:x:968:968::/run/plasma-setup:/usr/sbin/nologin' ; NB='nobody:x:65534:65534::/:/usr/sbin/nologin'
check "fresh install, system users only: the wizard runs" "$(guard "$SYS" "$PS" "$NB")" 0
check "a console with the ps5 user from an older image: skipped" "$(guard "$SYS" "$PS" 'ps5:x:1000:1000::/var/home/ps5:/bin/bash' "$NB")" 1
check "a user the owner created (UID 1001): skipped" "$(guard "$SYS" 'me:x:1001:1001::/var/home/me:/bin/bash')" 1
check "UID 999 is a system user: the wizard runs" "$(guard "$SYS" 'svc:x:999:999::/:/usr/sbin/nologin')" 0
exit $fail
