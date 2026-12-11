// ps5-kexec-load: load the previous deployment and kexec into it, for an automatic M.2 rollback from the
// initramfs (90ps5-rollback). It does what ps5-kexec's Python "load" does, without Python, so it can run in
// the dracut emergency path where no interpreter is present: it re-appends the loader-injected PS5 Pro GPU
// firmware to the initrd in memory (the loader provides firmware the stock initrd does not carry), calls
// kexec_file_load, and on success triggers the kexec reboot. On any failure it returns non-zero and changes
// nothing, so the caller falls back to a normal reboot and the loader boots the previous deployment from the
// path-override.txt written before this ran.
//
// Usage: ps5-kexec-load <kernel> <initrd> <cmdline-file> <firmware-root>
//   firmware-root holds lib/firmware/amdgpu/viola_<part>.bin (for example /usr, where the loader places them
//   in the initramfs, or /run/ps5). If the firmware is absent the initrd is loaded unchanged, as ps5-kexec does.
// Set PS5_KEXEC_DUMP=<path> to write the composed initrd there and exit 0 instead of calling kexec, for tests.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/reboot.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

#ifndef __NR_kexec_file_load
#define __NR_kexec_file_load 320 // x86_64
#endif

static const char *GPU_FW[] = {"ce", "me", "mec", "mec2", "pfp", "rlc", "sdma", "sdma1"};

struct buf {
    unsigned char *p;
    size_t len, cap;
};

static void die(const char *msg) {
    fprintf(stderr, "ps5-kexec-load: %s: %s\n", msg, strerror(errno));
    exit(1);
}

static void bput(struct buf *b, const void *d, size_t n) {
    if (b->len + n > b->cap) {
        b->cap = (b->len + n) * 2 + 4096;
        b->p = realloc(b->p, b->cap);
        if (!b->p)
            die("realloc");
    }
    memcpy(b->p + b->len, d, n);
    b->len += n;
}

static void bpad(struct buf *b) {
    unsigned char z = 0;
    while (b->len % 4)
        bput(b, &z, 1);
}

// One newc (cpio) entry, matching ps5-kexec: header, NUL-terminated name, pad to 4, data, pad to 4.
static void cpio_entry(struct buf *b, unsigned ino, unsigned mode, const char *name,
                       const unsigned char *data, size_t dlen) {
    size_t nl = strlen(name) + 1;
    unsigned nlink = (mode & 040000) ? 2 : 1;
    unsigned f[13] = {ino, mode, 0, 0, nlink, 0, (unsigned)dlen, 0, 0, 0, 0, (unsigned)nl, 0};
    char h[6 + 13 * 8 + 1];
    int off = sprintf(h, "070701");
    for (int i = 0; i < 13; i++)
        off += sprintf(h + off, "%08X", f[i]);
    bput(b, h, (size_t)off);
    bput(b, name, nl);
    bpad(b);
    if (dlen) {
        bput(b, data, dlen);
        bpad(b);
    }
}

static unsigned char *readall(const char *path, size_t *out) {
    int fd = open(path, O_RDONLY);
    if (fd < 0)
        return NULL;
    struct stat st;
    if (fstat(fd, &st) || st.st_size < 0) {
        close(fd);
        return NULL;
    }
    unsigned char *p = malloc(st.st_size ? (size_t)st.st_size : 1);
    if (!p) {
        close(fd);
        return NULL;
    }
    size_t got = 0;
    while (got < (size_t)st.st_size) {
        ssize_t r = read(fd, p + got, (size_t)st.st_size - got);
        if (r < 0) {
            free(p);
            close(fd);
            return NULL;
        }
        if (r == 0)
            break;
        got += (size_t)r;
    }
    close(fd);
    *out = got;
    return p;
}

// Returns an fd positioned at 0 to hand kexec_file_load: the plain initrd when the firmware is absent, or a
// memfd holding the initrd with the PS5 Pro GPU firmware appended as a newc archive.
static int build_initrd(const char *initrd, const char *fwroot) {
    char paths[8][512];
    int have = 1;
    for (int i = 0; i < 8; i++) {
        snprintf(paths[i], sizeof paths[i], "%s/lib/firmware/amdgpu/viola_%s.bin", fwroot, GPU_FW[i]);
        if (access(paths[i], R_OK))
            have = 0;
    }
    if (!have)
        return open(initrd, O_RDONLY);

    size_t blen;
    unsigned char *base = readall(initrd, &blen);
    if (!base)
        return -1;
    struct buf a = {0};
    const char *dirs[] = {"usr", "usr/lib", "usr/lib/firmware", "usr/lib/firmware/amdgpu"};
    unsigned ino = 1;
    for (int i = 0; i < 4; i++)
        cpio_entry(&a, ino++, 040755, dirs[i], NULL, 0);
    for (int i = 0; i < 8; i++) {
        size_t dlen;
        unsigned char *d = readall(paths[i], &dlen);
        if (!d) {
            free(base);
            free(a.p);
            return -1;
        }
        char name[320];
        snprintf(name, sizeof name, "usr/lib/firmware/amdgpu/viola_%s.bin", GPU_FW[i]);
        cpio_entry(&a, ino++, 0100644, name, d, dlen);
        free(d);
    }
    cpio_entry(&a, 0, 0, "TRAILER!!!", NULL, 0);

    struct buf out = {0};
    bput(&out, base, blen);
    bpad(&out);
    bput(&out, a.p, a.len);
    free(base);
    free(a.p);

    const char *dump = getenv("PS5_KEXEC_DUMP");
    if (dump && *dump) {
        int fd = open(dump, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd < 0 || write(fd, out.p, out.len) != (ssize_t)out.len)
            die("dump");
        close(fd);
        free(out.p);
        return -2; // signals the caller to exit 0 without kexec
    }

    int mfd = memfd_create("initrd", 0);
    if (mfd < 0) {
        free(out.p);
        return -1;
    }
    if (write(mfd, out.p, out.len) != (ssize_t)out.len) {
        close(mfd);
        free(out.p);
        return -1;
    }
    free(out.p);
    lseek(mfd, 0, SEEK_SET);
    return mfd;
}

static char *read_cmdline(const char *path, size_t *len) {
    size_t n;
    unsigned char *p = readall(path, &n);
    if (!p)
        return NULL;
    while (n && (p[n - 1] == '\n' || p[n - 1] == '\r' || p[n - 1] == ' ' || p[n - 1] == '\t'))
        n--;
    char *c = malloc(n + 1);
    if (!c) {
        free(p);
        return NULL;
    }
    memcpy(c, p, n);
    c[n] = 0;
    free(p);
    *len = n + 1; // kexec_file_load wants the trailing NUL counted
    return c;
}

int main(int argc, char **argv) {
    if (argc != 5) {
        fprintf(stderr, "usage: ps5-kexec-load <kernel> <initrd> <cmdline-file> <firmware-root>\n");
        return 2;
    }
    const char *kernel = argv[1], *initrd = argv[2], *cmdfile = argv[3], *fwroot = argv[4];

    size_t clen;
    char *cmd = read_cmdline(cmdfile, &clen);
    if (!cmd) {
        fprintf(stderr, "ps5-kexec-load: cannot read cmdline %s\n", cmdfile);
        return 1;
    }
    int kfd = open(kernel, O_RDONLY);
    if (kfd < 0) {
        fprintf(stderr, "ps5-kexec-load: kernel %s: %s\n", kernel, strerror(errno));
        return 1;
    }
    int ifd = build_initrd(initrd, fwroot);
    if (ifd == -2) // PS5_KEXEC_DUMP path: initrd written, nothing to boot
        return 0;
    if (ifd < 0) {
        fprintf(stderr, "ps5-kexec-load: initrd %s: %s\n", initrd, strerror(errno));
        return 1;
    }
    long r = syscall(__NR_kexec_file_load, kfd, ifd, (unsigned long)clen, cmd, 0UL);
    if (r != 0) {
        fprintf(stderr, "ps5-kexec-load: kexec_file_load: %s\n", strerror(errno));
        return 1;
    }
    sync();
    reboot(LINUX_REBOOT_CMD_KEXEC);
    fprintf(stderr, "ps5-kexec-load: kexec reboot: %s\n", strerror(errno));
    return 1;
}
