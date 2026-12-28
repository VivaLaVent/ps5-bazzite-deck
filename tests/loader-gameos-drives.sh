#!/usr/bin/env bash
# Intent: GameOS repaired its storage after Linux because the loader left its drives mounted. loader/patches/0006 unmounts
# them on the way into rest mode: only once GameOS is frozen (earlier, the console never goes to sleep), newest mount first,
# and never a USB drive. Runs the patch's own C file against a simulated console, timed like a recorded rest on 13.60.
set -uo pipefail
SRC=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
(cd "$T" && git init -q && git apply --include='*gameos_drives*' "$SRC"/loader/patches/0006-*.patch) || exit 1

mkdir -p "$T/inc/sys" "$T/inc/ps5"
for h in sys/param sys/mount sys/proc sys/sysctl sys/user ps5/kernel; do echo '#include "console.h"' > "$T/inc/$h.h"; done
cat > "$T/inc/console.h" <<'C'
#pragma once
#include <sys/types.h>
enum { CTL_KERN = 1, KERN_PROC = 14, KERN_PROC_PROC = 8, SRUN = 2, SSTOP = 4, MNT_NOWAIT = 2, MNT_RDONLY = 1, MNT_FORCE = 0x80000 };
struct kinfo_proc { int ki_structsize; char ki_stat; char ki_comm[20]; };
struct statfs { const char *f_fstypename, *f_mntfromname, *f_mntonname; unsigned long f_flags; };
int sysctl(int *, unsigned, void *, size_t *, void *, size_t);
int getfsstat(struct statfs *, long, int);
int unmount(const char *, int);
int kernel_set_ucred_authid(pid_t, unsigned long);
int console_sleep(unsigned);
#define usleep console_sleep
C
cat > "$T/console.c" <<'C'
#include "console.h"
#include "gameos_drives.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static long now; // ms since the rest was asked for
static const struct statfs mounts[] = {
    {"exfatfs", "/dev/md0", "/", MNT_RDONLY},
    {"devfs", "devfs", "/dev", 0},
    {"ufs", "/dev/ssd0.system_data", "/system_data", 0},
    {"bfs", "ssd0.user", "/user", 0},
    {"exfatfs", "/dev/ssd0.update", "/update", 0},
    {"ufs", "/dev/md32", "/system_data/eap/rodata", 0},
    {"exfatfs", "/dev/da1p2", "/mnt/usb0", 0},
    {"bfs", "/dev/ssd1.user", "/mnt/ext1", 0},
    {"nullfs", "/user/data", "/mnt/sandbox/data", 0},
    {"tmpfs", "tmpfs", "/mnt/sandbox/tmp", 0},
};
static int add(struct kinfo_proc *p, const char *name, int stopped) {
  p->ki_structsize = sizeof(*p);
  p->ki_stat = stopped ? SSTOP : SRUN;
  strcpy(p->ki_comm, name);
  return 1;
}
int sysctl(int *mib, unsigned n, void *buf, size_t *size, void *a, size_t b) {
  (void)mib; (void)n; (void)a; (void)b;
  struct kinfo_proc p[3];
  int k = 0, never = getenv("NEVER") != NULL, blip = now >= 500 && now < 700;
  memset(p, 0, sizeof(p));
  k += add(p + k, "SceShellCore", !never && now >= 13500);
  if (!getenv("NO_SYSCORE")) k += add(p + k, "SceSysCore.elf", blip || now >= 13600);
  k += add(p + k, "payload.elf", 0);
  if (buf) memcpy(buf, p, k * sizeof(*p));
  *size = k * sizeof(*p);
  return 0;
}
int getfsstat(struct statfs *buf, long size, int flags) {
  (void)flags;
  if (buf) memcpy(buf, mounts, sizeof(mounts));
  return !buf || size >= (long)sizeof(mounts) ? (int)(sizeof(mounts) / sizeof(*mounts)) : 0;
}
int unmount(const char *path, int flags) {
  if (now < 13700 || now > 24000) printf("AT-%ld ", now); // the suspend call; the payload was last seen running
  printf("%s%s ", path, flags == MNT_FORCE ? "" : "?");
  return -1; // a refused unmount must not stop the others
}
int kernel_set_ucred_authid(pid_t pid, unsigned long id) { (void)pid; (void)id; return 0; }
int console_sleep(unsigned us) { now += us / 1000; return 0; }
int main(void) { unmount_gameos_drives(); printf("%s\n", now > 130000 ? "TOO LONG" : "back"); }
C
gcc -std=gnu2x -Wall -Wextra -Werror -D_GNU_SOURCE -I"$T/inc" -I"$T/include" "$T/source/gameos_drives.c" "$T/console.c" -o "$T/console" || exit 1

check "GameOS's writable drives, newest first, after the freeze" "$("$T/console")" \
  "/mnt/ext1 /system_data/eap/rodata /update /user /system_data back"
check "GameOS never freezes: nothing is unmounted" "$(NEVER=1 "$T/console")" "back"
check "a process it waits for is missing: nothing is unmounted" "$(NO_SYSCORE=1 "$T/console")" "back"
exit $fail
