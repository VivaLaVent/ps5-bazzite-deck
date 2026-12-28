#!/usr/bin/env bash
# Intent: loader/patches/0007 has no address for the IW620's Bluetooth firmware, it finds it in the PS5 system's kernel by
# its form. A wrong match would be sent to the module after a reset, and a read past the kernel's data can stop the console.
# Runs the patch's own C file against made-up kernels: no real image is needed.
set -uo pipefail
SRC=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
(cd "$T" && git init -q && git apply --include='*bluetooth_firmware*' "$SRC"/loader/patches/0007-*.patch) || exit 1

cat > "$T/include/utils.h" <<'C'
#pragma once
#include <stdint.h>
#define ALIGN_UP(size, align) (((size) + (align)-1) & ~((align)-1))
void kread(uint64_t va, void *dst, uint64_t len);
uint64_t vtophys(uint64_t va);
C
cat > "$T/kernel.c" <<'C'
#include "bluetooth_firmware.h"
#include "utils.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define BASE 0xffffffff81000000ull
#define SIZE (8u << 20)
static uint8_t mem[SIZE];
static uint64_t mapped = SIZE;
uint64_t vtophys(uint64_t va) { return va >= BASE && va - BASE < mapped ? va - BASE + 0x1000 : 0; }
void kread(uint64_t va, void *dst, uint64_t len) {
  if (va < BASE || va - BASE + len > mapped) { puts("PANIC"); exit(1); }
  memcpy(dst, mem + (va - BASE), len);
}
// blocks of 0x200 bytes, the last ones shorter, then the last-block command: `size` bytes in all
static void image(uint32_t at, uint32_t size) {
  for (uint32_t left = size - 16; left; ) {
    uint32_t n = left > 0x210 ? 0x210 : left;
    if (left - n && left - n < 32) n -= 32;
    uint32_t h[4] = {1, 0x100000, n - 16, 0xdeadbeef};
    memcpy(mem + at, h, 16);
    at += n, left -= n;
  }
  uint32_t h[4] = {4, 0, 0, 0xdeadbeef};
  memcpy(mem + at, h, 16);
}
int main(int argc, char **argv) {
  uint64_t va = 0, start = 0;
  uint32_t x = 1;
  for (uint32_t i = 0; i < SIZE; i++) mem[i] = (x = x * 1103515245 + 12345) >> 16;
  for (uint32_t i = 0; i < 1u << 20; i += 4) memcpy(mem + SIZE / 2 + i, &(uint32_t){i % 12}, 4); // tables of small numbers
  for (int i = 1; i + 1 < argc; i += 2) {
    uint32_t a = strtoul(argv[i], 0, 0), b = strtoul(argv[i + 1], 0, 0);
    if (!strcmp(argv[i], "start")) start = b;
    else if (!strcmp(argv[i], "mapped")) mapped = b;
    else if (!strcmp(argv[i], "break")) mem[b] = 99;
    else image(a, b);
  }
  uint32_t size = find_iw620_bluetooth_firmware(BASE + start, BASE + SIZE, &va);
  if (size) printf("%#x %#x\n", (unsigned)(va - BASE), size); else puts("none");
}
C
gcc -std=gnu2x -O1 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize=alignment -I"$T/include" "$T/source/bluetooth_firmware.c" "$T/kernel.c" -o "$T/kernel" || exit 1

check "the size of 13.60, in the middle of other data" "$("$T/kernel" 0x503c20 0x29e94)" "0x503c20 0x29e94"
check "no image" "$("$T/kernel")" "none"
check "a larger image before it isn't taken, nor its end" "$("$T/kernel" 0x100000 0x7a248 0x600000 0x29e94)" "0x600000 0x29e94"
check "only a larger image" "$("$T/kernel" 0x100000 0x7a248)" "none"
check "the search starts at an image that just ended" "$("$T/kernel" 0x100000 0x7a248 0x17a250 0x29e94 start 0x17a248)" "0x17a250 0x29e94"
check "a small image is skipped" "$("$T/kernel" 0x100000 0x8000 0x200000 0x29e94)" "0x200000 0x29e94"
check "a broken chain is no image" "$("$T/kernel" 0x100000 0x29e94 break $((0x100000 + 0x210 * 300)))" "none"
check "an image cut off by unmapped memory: no match, no read past it" "$("$T/kernel" 0x100000 0x29e94 mapped 0x120000)" "none"
check "nothing mapped" "$("$T/kernel" mapped 0)" "none"
exit $fail
