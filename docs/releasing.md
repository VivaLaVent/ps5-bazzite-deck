# Releasing

1. Write the CHANGELOG entry (`## [vX.Y.Z] – unreleased`) and `docs/release-notes/vX.Y.Z.md`, cumulative since the
   release people actually run: **What's new** (Discord posts this part), **Known issues** and **What to test**.
   Keep it short: at most five tests, and only the known issues of this version. Older ones go on the wiki's
   [Known issues](https://wiki.ps5-linux.eu/troubleshooting/known-issues).
   `tools/release_notes.py` adds the same Install, Update, Problems and Files to every page. Plainly, without "we".
2. `bash tools/release.sh vX.Y.Z` dates the entry, tags, and starts the self-hosted runner for the kernel (and
   stops it after the kernel job). `release.yml` does the rest: the pre-release is public with its notes at once, and
   the kernel RPM, loader and disk image are added as they're built. `gh workflow run release.yml -f tag=vX.Y.Z -f
   hosted=true` builds the kernel on GitHub's runner instead.
3. A release's kernel becomes `:beta`'s as soon as it's built (`pin-kernel.yml`), and both images are rebuilt.
4. After testers confirm (see [testing.md](testing.md)): `bash tools/release.sh --promote vX.Y.Z` marks it Latest and
   re-renders every page; `pin-kernel.yml` then pins its kernel for `:stable` and builds the disk image again for
   Stable.

Only the newest pre-release, while it's newer than the stable one, shows Known issues and What to test; every other
page links to the current releases. `docs/release-notes/` keeps the sources of the pages that still change: the
previous stable release and newer.

Releases kept on GitHub: every stable release and the open pre-release; older pre-releases are deleted
(`gh release delete vX.Y.Z --yes`). Git tags stay: `:stable` builds from the stable release's tag.

Tests (`tests.yml`) run `tests/*.sh` and the property tests (`bash tests/props/run.sh`, about a minute) on every push
and pull request.

Bazzite's own updates come through `bazzite-base.yml`, every Monday: `:beta` moves to Bazzite's newest image, `:stable`
to the one `:beta` has had for a week (`BASE_DIGEST` and `BETA_BASE_DIGEST` in `image/pins.env`), and both are rebuilt:
`:stable` from the stable release's tag with `main`'s pins, `:beta` from `main`. A release is built on Beta's. For a
Bazzite update that breaks something, revert the "pins:" commit and run `gh workflow run image.yml`: do it on Beta within
the week, and Stable never gets it. A fix of our own reaches Stable with the next stable release.

A failed part doesn't need a full rebuild: `gh workflow run release.yml -f tag=vX.Y.Z -f resume=true` reuses the
kernel RPM and the `:vX.Y.Z` image and redoes the disk image and loader.

## What is rebuilt

- The kernel only when a file in `kernel/` changes; otherwise the RPM of the release built from the same files is
  reused (`linux-ps5-kernel.inputs`), which saves its 13 minutes. It's named `<version>-viva` (`7.3.8-viva`).
- The loader only when a file in `loader/` changes (`*.elf.inputs`). A rebuild needs the pinned commit from
  `LOADER_REPO`: if that repository rewrites its history, leave `loader/` byte-identical, comments included, until the
  pin names a commit it has. That happened to soniciso1's `18e3757`: v3.3.1 to v3.4.6 and v3.4.10 reused the ELF
  built from it, kept on the v3.4.5 release, because no loader patch could ship without a buildable base. From v3.4.11
  the pin is the official loader again. Before moving the pin, check the new base still has what the image relies on:
  the dumped files appended to the initrd (`0005`; the image no longer stages the PS5 Pro GPU firmware from the boot
  partition), the PS5 Pro GPU firmware offsets, and a memory map that keeps reserved what the console still uses.

## X.Y releases rebase

Every X.Y release (not X.Y.Z) starts from the newest upstream loader and kernel patches. rmux's repository was removed
from GitHub in November 2026: his patch set is kept in this repository (`kernel/base`, see its `PROVENANCE.md`),
so the kernel base moves only by our own choice.

1. Run **Upstream audit** (Actions, or `bash tools/audit-upstream.sh`): the commits on ps5-linux/ps5-linux-patches
   since the last review (`kernel/upstream.env`), and which of `loader/patches/` still apply.
2. Review the new kernel commits in `kernel/UPSTREAM.md` (port, hold, have, n/a) and move `UPSTREAM_REVIEWED`; port
   what we take as our own patches; for the loader, drop what upstream has, port what conflicts, move
   `loader/pins.env`.
3. Compile the changed files, then release as a pre-release for FLAVA3, VERDE, Pro and original-PS5 testers.
