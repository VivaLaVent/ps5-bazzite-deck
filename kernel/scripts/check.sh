#!/bin/bash
# Kernel quality gate: what a change to kernel/ adds to the PS5 kernel, checked the way the kernel checks itself.
#   1. Assemble the kernel source as kernel/build.sh does, once at BASE and once from the working tree.
#   2. checkpatch --strict on the difference between the two trees: only lines this change adds are judged, not
#      old lines it only moves or re-indents.
#   3. Build every object our patches touch with W=1: none may warn.
# Usage: kernel/scripts/check.sh [BASE] [WORKDIR]   (BASE: a git ref of this repository, default origin/main)
# LINUX_URL overrides where the stable kernel is cloned from (any mirror carrying the stable tags).
# Needs git, make, gcc, flex, bison, bc, libelf and libssl headers; about 3 GB and 5-10 minutes.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
BASE=${1:-origin/main}
W=${2:-$(mktemp -d)}
mkdir -p "$W"
B=$SRC/kernel/build.sh

# the Linux tag build.sh pins, read from build.sh itself so the two cannot drift
TAG=$(sed -n 's/^KERNEL_TAG=//p' "$B")
[ -n "$TAG" ] || { echo "could not read KERNEL_TAG from $B"; exit 1; }

echo "==> sources: Linux $TAG, base $BASE"
[ -d "$W/linux" ] || git clone -q --depth 1 --branch "$TAG" "${LINUX_URL:-https://github.com/gregkh/linux.git}" "$W/linux"

# assemble <name> <kernel dir> <tag>: Linux + patches/series, committed so the two trees can be compared. A kernel dir from
# before rmux's base was split into the series applies his linux.patch first, without the files its build.sh excluded.
assemble() {
  local t=$W/$1 p=$2/patches excludes
  rm -rf "$t"; git -C "$W/linux" worktree prune
  git -C "$W/linux" -c advice.detachedHead=false worktree add -q --detach "$t" "$3"
  if [ -f "$2/base/linux.patch" ]; then
    excludes=$(sed -n '/apply --exclude=/,/linux.patch$/p' "$2/build.sh" | grep -o -- '--exclude=[^ \\]*' |
               sed 's|\$AMD|drivers/gpu/drm/amd|')
    # shellcheck disable=SC2086
    git -C "$t" apply $excludes "$2/base/linux.patch"
  fi
  for s in $(grep -o '^[^# ]*\.patch' "$p/series"); do
    git -C "$t" apply "$p/$s" || { echo "FAIL: $s does not apply ($1)"; return 1; }
  done
  git -C "$t" add -A
  git -C "$t" -c user.name=check -c user.email=check@localhost commit -qm "$1"
}
rm -rf "$W/base-kernel"; mkdir -p "$W/base-kernel"
git -C "$SRC" archive "$BASE" kernel | tar -x -C "$W/base-kernel" --strip-components=1
# a BASE from before kernel/base was vendored: rmux's linux.patch from the commit PROVENANCE.md names
if [ ! -f "$W/base-kernel/base/linux.patch" ] && ! ls "$W/base-kernel"/patches/*/rmux-*.patch >/dev/null 2>&1; then
  mkdir -p "$W/base-kernel/base"
  bash "$SRC/kernel/scripts/rmux-base.sh" "$W/base-kernel/base/linux.patch"
fi
BTAG=$(sed -n 's/^KERNEL_TAG=//p' "$W/base-kernel/build.sh")
[ "$BTAG" = "$TAG" ] || git -C "$W/linux" fetch -q --depth 1 origin "refs/tags/$BTAG:refs/tags/$BTAG"
assemble base "$W/base-kernel" "$BTAG"
assemble head "$SRC/kernel" "$TAG"
BT=$(git -C "$W/base" rev-parse HEAD); HT=$(git -C "$W/head" rev-parse HEAD)
fail=0

echo "==> checkpatch on what this change adds"
# On another Linux version the difference between the trees is mostly Linux's own: then every PS5 line is looked at, and
# those BASE already had are left out below.
: > "$W/before.diff"
FROM=$BT
if [ "$BTAG" != "$TAG" ]; then
  echo "BASE is on Linux $BTAG"
  git -C "$W/head" diff "$BTAG" "$BT" > "$W/before.diff"
  FROM=$TAG
fi
git -C "$W/head" diff "$FROM" "$HT" > "$W/change.diff"
if [ ! -s "$W/change.diff" ]; then
  echo "no kernel source change"
else
  git -C "$W/head" diff --stat "$FROM" "$HT" | tail -1
  # new files need no MAINTAINERS entry here; the series carries no commit messages to check.
  # --root lets checkpatch learn the CamelCase names the kernel already has (idVendor and the like);
  # it keeps that list in a cache file in the current directory, so run it from $W.
  (cd "$W" && "$W/head/scripts/checkpatch.pl" --strict --root="$W/head" --no-signoff --terse --show-types \
    --ignore FILE_PATH_CHANGES,COMMIT_MESSAGE,MISSING_SIGN_OFF "$W/change.diff") > "$W/checkpatch.txt" || true
  # a line that only moved or was re-indented (the same text, ignoring whitespace, is removed in the same file, or
  # in a file the change deletes, or anywhere if it is now in a file the change creates, as when a file is split) is
  # old code: not this change's to fix, so only findings on new lines count
  python3 - "$W/change.diff" "$W/checkpatch.txt" "$W/before.diff" > "$W/findings.txt" << 'EOF'
import re, sys
diff = open(sys.argv[1], errors="replace").read().split("\n")
norm = lambda t: re.sub(r"\s+", "", t)
old_diff = open(sys.argv[3], errors="replace").read().split("\n")
before = {norm(l[1:]) for l in old_diff if l.startswith("+")}
# a finding between two lines (an empty line, a file mode) is told apart by the lines around it
near = lambda d, n: tuple(norm(x) for x in d[n - 1:n + 2])
around = {near(old_diff, n) for n in range(1, len(old_diff))}
removed, where, f, old, created = {}, {}, None, None, set()
for n, l in enumerate(diff, 1):
    if l.startswith("--- a/") or l == "--- /dev/null":
        old = l[4:]
    elif l.startswith("+++ b/"):
        f = l[6:]
        if old == "/dev/null":
            created.add(f)
    elif l.startswith("+++ /dev/null"):
        f = "*"  # a deleted file: its lines may reappear in any file
    elif l.startswith("-") and not l.startswith("---") and f:
        removed.setdefault(f, set()).add(norm(l[1:]))
    elif l.startswith("+") and f:
        where[n] = (f, norm(l[1:]))
everywhere = set().union(*removed.values())
moved = 0
for l in open(sys.argv[2], errors="replace"):
    m = re.match(r".*?:(\d+): (ERROR|WARNING|CHECK):", l)
    if not m:
        continue
    # amdgpu's register names are the kernel's own too, in headers outside the folders --root learns from
    if re.search(r"CAMELCASE: .*<mm[A-Z0-9_]+>", l):
        continue
    f, text = where.get(int(m.group(1)), (None, None))
    if f and text and (text in removed.get(f, ()) or text in removed.get("*", ()) or
                       f in created and text in everywhere or text in before):
        moved += 1
    elif near(diff, int(m.group(1)) - 1) in around:
        moved += 1
    else:
        print(l, end="")
print(f"{moved} findings on lines that only moved or were re-indented, not counted", file=sys.stderr)
EOF
  head -50 "$W/findings.txt"
  if [ -s "$W/findings.txt" ]; then
    echo "FAIL: $(wc -l < "$W/findings.txt") checkpatch findings on new lines"; fail=1
  else
    echo "no checkpatch findings on new lines"
  fi
fi

echo "==> W=1 build of every object the PS5 patches touch"
cp "$SRC/kernel/base/config" "$W/head/.config"
C=$W/head/.config
# the build's own config (kernel/config/ps5.config), then what only a compile check can do without (no BTF, no symbol versions)
# shellcheck source=kernel/scripts/config.sh
. "$SRC/kernel/scripts/config.sh"
cfg_file "$SRC/kernel/config/ps5.config"
cfg '# CONFIG_DEBUG_INFO_BTF is not set'
cfg '# CONFIG_MODVERSIONS is not set'
cfg '# CONFIG_GENDWARFKSYMS is not set'
make -s -C "$W/head" olddefconfig
# every .c our tree changes against plain Linux; amdgpu's own subdirectories (display, pm, amdkfd) only build as
# part of the amdgpu module, so that module is built whole and its warnings are kept to the files we change
CHANGED=$(git -C "$W/head" diff --name-only "$TAG" HEAD -- '*.c')
AMDGPU=drivers/gpu/drm/amd/amdgpu/
OBJS=$(echo "$CHANGED" | grep -v '^drivers/gpu/drm/amd/' |
       while read -r f; do d=$(dirname "$f"); grep -qsw "$(basename "${f%.c}").o" "$W/head/$d/Makefile" && echo "${f%.c}.o"; done)
echo "$(echo "$OBJS" | wc -w) objects, and the amdgpu module ($(echo "$CHANGED" | grep -c '^drivers/gpu/drm/amd/') files)"
# shellcheck disable=SC2086
if ! make -C "$W/head" -j"$(nproc)" -k W=1 $OBJS $AMDGPU > "$W/build.log" 2>&1; then
  grep -E ' error|Error [0-9]' "$W/build.log" | head -20; echo "FAIL: build errors"; fail=1
fi
echo "$CHANGED" | sed 's/[.]/\\./g; s/^/^/' > "$W/changed.re"
if grep -E 'warning:' "$W/build.log" | grep -Ef "$W/changed.re" > "$W/warnings.txt"; then
  head -40 "$W/warnings.txt"; echo "FAIL: $(wc -l < "$W/warnings.txt") W=1 warnings in files we change"; fail=1
else
  echo "no W=1 warnings in the files we change"
fi
exit $fail
