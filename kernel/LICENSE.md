# License

Everything under `kernel/` modifies the Linux kernel and is licensed under the
GNU General Public License, version 2 only (`GPL-2.0-only`), the same as the
kernel itself. The full text is in [COPYING](COPYING). Individual source files
keep their own `SPDX-License-Identifier` lines; a few files carried by the
patches are `MIT` or `GPL-2.0`, as marked in them.

The kernel patches build on work from these projects, which keep their own
copyright and credit:

- the Linux kernel: https://kernel.org
- rmux's ps5-linux-patches (withdrawn November 2026), kept unchanged in the
  `rmux-*.patch` files of the series ([base/PROVENANCE.md](base/PROVENANCE.md))
- ps5-linux/ps5-linux-patches: https://github.com/ps5-linux/ps5-linux-patches

Each patch's header names where its changes came from.

The BSD Zero Clause License in the repository root covers the project's own
scripts and tooling only, not this directory.
