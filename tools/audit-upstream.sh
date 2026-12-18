#!/bin/bash
# What is new upstream? Kernel: ps5-linux/ps5-linux-patches after the commit we last reviewed (kernel/upstream.env,
# kernel/UPSTREAM.md); our base, rmux's patch set, is kept in kernel/base since his repository was removed in
# November 2026.
# Loader: do our patches still apply to the main branch of the loader in loader/pins.env. Read-only; Markdown report.
set -uo pipefail
SRC=$(cd "$(dirname "$0")/.." && pwd); W=${1:-$(mktemp -d)}; mkdir -p "$W"

. "$SRC/kernel/upstream.env"
echo "## Kernel: new on $UPSTREAM_REPO since our last review (kernel/UPSTREAM.md)"
git clone -q "https://github.com/$UPSTREAM_REPO" "$W/official"
N=$(git -C "$W/official" rev-list --count "$UPSTREAM_REVIEWED..HEAD" 2>/dev/null || echo "?")
echo "main at $(git -C "$W/official" rev-parse --short HEAD), reviewed up to ${UPSTREAM_REVIEWED:0:7}: $N new commits"
if [ "$N" != 0 ]; then
  echo; echo "| commit | date | change | kernel files | also changed by our series |"; echo "|---|---|---|---|---|"
  OURS=$(find "$SRC/kernel/patches" -name '*.patch' -not -path '*/mwifiex/*' -exec sed -n 's|^+++ b/||p' {} + | sort -u)
  for c in $(git -C "$W/official" rev-list --reverse "$UPSTREAM_REVIEWED..HEAD"); do
    # the kernel files whose part of linux.patch this commit changed
    F=$(python3 - "$W/official" "$c" <<'PY'
import bisect, re, subprocess, sys
repo, c = sys.argv[1:]
def git(*a):
    return subprocess.run(["git", "-C", repo, *a], capture_output=True, text=True, errors="replace").stdout
def headers(rev):
    pos, names = [], []
    for n, line in enumerate(git("show", f"{rev}:linux.patch").splitlines(), 1):
        m = re.match(r"diff --git a/\S+ b/(\S+)", line)
        if m:
            pos.append(n); names.append(m.group(1))
    return pos, names
old, new = headers(c + "^"), headers(c)
def owner(h, n):
    i = bisect.bisect_right(h[0], n) - 1
    return h[1][i] if i >= 0 else None
files = set()
for line in git("diff", "-U0", c + "^", c, "--", "linux.patch").splitlines():
    m = re.match(r"@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@", line)
    if not m:
        continue
    o, oc, n, nc = int(m[1]), int(m[2] or 1), int(m[3]), int(m[4] or 1)
    files |= {owner(old, x) for x in range(o, o + oc)} | {owner(new, x) for x in range(n, n + nc)}
print(" ".join(sorted(f for f in files if f)))
PY
)
    both=$(for f in $F; do echo "$OURS" | grep -qx "$f" && echo "$f"; done | tr '\n' ' ')
    echo "| $(git -C "$W/official" log -1 --format='%h | %as | %s' "$c") | $(echo "$F" | wc -w) | ${both:--} |"
  done
fi

. "$SRC/loader/pins.env"
echo; echo "## Loader: loader/patches on $LOADER_REPO main"
git clone -q "https://github.com/$LOADER_REPO" "$W/loader"
LH=$(git -C "$W/loader" rev-parse --short HEAD)
echo "upstream main at $LH (built on ${LOADER_COMMIT:0:7}); $(git -C "$W/loader" rev-list --count "$LOADER_COMMIT..HEAD" 2>/dev/null || echo "?") new commits"
echo; echo "| patch | on main $LH |"; echo "|---|---|"
for p in "$SRC"/loader/patches/*.patch; do
  if git -C "$W/loader" -c user.name=a -c user.email=a@a am -q --3way "$p" >/dev/null 2>&1; then r="applies"
  else git -C "$W/loader" am --abort >/dev/null 2>&1; r="**conflicts**"; fi
  echo "| ${p##*/} | $r |"
done

echo; echo "## Other pins"
C=$(sed -n 's/^COMMIT=//p' "$SRC/image/build_files/fetch-bt-sync.sh")
echo "- pairing importer (image/build_files/fetch-bt-sync.sh): $(git -C "$W/official" rev-list --count "$C..HEAD" -- bluetooth 2>/dev/null || echo "?") new commits to bluetooth/ upstream"
B=$(sed -n 's/^BUILDER_COMMIT=\([0-9a-f]*\).*/\1/p' "$SRC/kernel/build.sh")
git clone -q https://github.com/ps5-linux/ps5-linux-image "$W/builder"
echo "- image builder (kernel/build.sh): $(git -C "$W/builder" rev-list --count "$B..HEAD" -- docker build_image.sh boot 2>/dev/null || echo "?") new commits to the kernel build"
