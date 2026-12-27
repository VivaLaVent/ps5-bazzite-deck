#!/usr/bin/env bash
# Intent: Bazzite Portal shows a PS5 page whose entries call commands this image has, marks the setting that is on, and
# loses only the entries that can't work on a PS5.
# PORTAL=<Bazzite's yafti.yml> runs the merge on the real file as well.
set -uo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
PAGE=$REPO/image/portal/ps5.yml MERGE=$REPO/image/portal/portal.py
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
python3 -c 'import yaml' 2>/dev/null || { echo "skip: no PyYAML here"; exit 0; }
get() { python3 - "$PAGE" "$@" <<'PY'
import sys, yaml
acts = {a["id"]: a for a in yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["actions"]}
what = sys.argv[2]
if what == "status": print(acts[sys.argv[3]]["status_script"])
elif what == "options": print(" ".join(o["id"] for o in acts[sys.argv[3]]["options"]))
elif what == "scripts":
    for a in acts.values():
        for s in [a.get("script"), a.get("status_script"), *(o["script"] for o in a.get("options", []))]:
            if s: print(s.replace("\n", ";"))
elif what == "bad":
    for i, a in acts.items():
        if not (a.get("title") and a.get("description") and (a.get("script") or a.get("options"))): print(i)
        # YAML reads a bare on or off as true or false
        if not all(isinstance(o["id"], str) and o.get("label") for o in a.get("options", [])): print(i)
PY
}

# --- the page
check "every entry is complete" "$(get bad)" ""
get scripts > "$T/scripts"
bad=""; while IFS= read -r s; do bash -n -c "$s" 2>/dev/null || bad+="[$s]"; done < "$T/scripts"
check "every script is valid bash" "$bad" ""
missing=""
for c in $(grep -oE '\bps5-[a-z0-9-]+\b' "$T/scripts" | grep -v '^ps5-linux$' | sort -u); do
    [ -n "$(find "$REPO"/image/features/*/files/usr/bin -name "$c")" ] || [ -f "$REPO/tools/$c.sh" ] || missing+=" $c"
done
check "every command is in the image" "$missing" ""

# --- the marked option: each status_script on what the command itself prints
mkdir -p "$T/bin" "$T/etc" "$T/lib"
for c in ps5-warm-reboot ps5-directmesh ps5-bt-address ps5-perf; do
    sed "s#/etc/ps5-bazzite-deck#$T/etc#g; s#^ICD=.*#ICD=$T/icd#" "$(find "$REPO"/image/features/*/files/usr/bin -name $c)" > "$T/bin/$c"
done
touch "$T/icd"; chmod +x "$T"/bin/*
printf 'ps5_has() { case " $HAS " in *" $1 "*) return 0 ;; esac; return 1; }\n' > "$T/lib/model.sh"
state() { HAS="$1" PS5_LIB=$T/lib PATH=$T/bin:$PATH bash --noprofile --norc -lc "export PATH=$T/bin:\$PATH; $(get status "$2")" 2>/dev/null | head -1; }
known() { case " $(get options "$1") " in *" $2 "*) echo yes ;; *) echo no ;; esac; }
is() { local got; got=$(state "$2" "$3"); check "$1" "$got $(known "$3" "$got")" "$4 $5"; }
is "warm reboot: off" "" ps5-warm-reboot off yes
touch "$T/etc/warm-reboot"; is "warm reboot: on" "" ps5-warm-reboot on yes
is "DirectMesh: on" directmesh ps5-directmesh on yes
touch "$T/etc/directmesh-off"; is "DirectMesh: off" directmesh ps5-directmesh off yes
is "DirectMesh on a Pro: no option is marked" "" ps5-directmesh "not used" no
is "own pairing on a Pro: on" linux_bt_address ps5-bt-address on yes
touch "$T/etc/bt-address-off"; is "own pairing on a Pro: off" linux_bt_address ps5-bt-address off yes
is "own pairing on an original PS5: no option is marked" "" ps5-bt-address "not used" no
is "Pro boost: on" firmware_cpu_boost ps5-pro-boost on yes
echo PRO_BOOST=0 > "$T/etc/perf.conf"; is "Pro boost: off" firmware_cpu_boost ps5-pro-boost off yes
# the power modes as oberon-power-settings names them
python3 - "$REPO/image/features/power/files/usr/libexec/ps5/oberon-power-settings" "$T" <<'PY'
import runpy, sys, io, contextlib
from pathlib import Path
m = runpy.run_path(sys.argv[1]); g = m["status"].__globals__; root = Path(sys.argv[2])
g["tuned_isolation_status"] = lambda: "no"
for mode, (cpu, gpu, boost) in m["MODES"].items():
    d = root / "sys" / mode; (d / "policy0").mkdir(parents=True); (d / "gpu").mkdir()
    (d / "policy0/scaling_governor").write_text(cpu); (d / "gpu/governor").write_text(gpu); (d / "boost").write_text(boost)
    g.update(CPU=d, POL=d / "policy0", GPU=d / "gpu")
    out = io.StringIO()
    with contextlib.redirect_stdout(out): m["status"]()
    (root / f"mode-{mode}").write_text(out.getvalue())
PY
for m in universal host-balanced host-performance; do
    printf '#!/bin/sh\ncat "%s/mode-%s"\n' "$T" "$m" > "$T/bin/ps5-perf"
    is "power mode: $m" "" ps5-power-mode "$m" yes
done

# --- the merge
cat > "$T/portal.yml" <<'EOP'
title: Bazzite Portal
screens:
  - {title: Welcome!, hidden: true, actions: [{id: docs, title: Dócs, script: xdg-open x}]}
  - title: Manage Bazzite
    actions:
      - {id: rebase-bazzite-stable, title: a, script: brh rebase stable}
      - {id: ssh, title: b, options: [{id: "on", label: c, script: ujust ssh on}]}
  - {title: GRUB, actions: [{id: hide-grub, title: d, script: x}]}
EOP
merge() { python3 -I "$MERGE" "$1" "$PAGE"; }
show() { python3 - "$1" <<'PY'
import sys, yaml
p = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
print(p["title"], "|", " | ".join(s["title"] + ("*" if s.get("hidden") else "") + ": " + (" ".join(a["id"] for a in s["actions"]) if s["title"] != "PS5" else str(len(s["actions"]) > 5)) for s in p["screens"]))
PY
}
OUT=$(merge "$T/portal.yml"); check "merge works" "$?" 0
check "PS5 page second, GRUB and rebase gone, the rest there" "$(show "$T/portal.yml")" "Bazzite Portal | Welcome!*: docs | PS5: True | Manage Bazzite: ssh"
check "names that Bazzite dropped are reported" "$(grep -c "::warning::.*'grub-timeout'" <<< "$OUT") $(grep -c "'hide-grub'" <<< "$OUT")" "1 0"
cp "$T/portal.yml" "$T/once.yml"; merge "$T/portal.yml" > /dev/null
check "a second time changes nothing" "$(cmp "$T/once.yml" "$T/portal.yml" && echo same)" same
check "readable for everyone" "$(stat -c %a "$T/portal.yml")" 644
echo "pages: []" > "$T/other.yml"; merge "$T/other.yml" > /dev/null 2>&1
check "another format: fails and leaves the file alone" "$? $(cat "$T/other.yml")" "1 pages: []"
if [ -n "${PORTAL:-}" ]; then
    cp "$PORTAL" "$T/real.yml"; check "Bazzite's real file: every name on the list is still there" "$(merge "$T/real.yml")" ""
fi
exit $fail
