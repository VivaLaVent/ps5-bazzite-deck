# Releasing

`bash tools/release.sh vX.Y[.Z]` tags the release; `.github/workflows/release.yml` does the rest. The pre-release is public with its notes at once, and files are added as they're built: the kernel RPM, the bootc disk image, the bazzite-bootc-loader. The kernel builds on this PC's self-hosted runner; `release.sh` starts it if needed and stops it again after the kernel job. `gh workflow run release.yml -f tag=vX.Y -f hosted=true` uses GitHub's runner instead.

Tests: `.github/workflows/tests.yml` runs `bootc/tests` and the property tests (`bash bootc/tests/props/run.sh`, about a minute) on every push and pull request.

Before tagging: the CHANGELOG entry and `docs/release-notes/vX.Y.md`, cumulative since the last release people actually ran. Its sections, rendered in this order by `tools/release_notes.py`: **What's new** (Discord posts this part), **bootc** with *New install* and *Updating*, **Problems** (rollback, the previous stable version), **Known issues**, **What to test**, **Sharing logs**. Written plainly, without "we" or "our".


Releases kept on GitHub: the current stable and the previous stable as the fallback, plus open pre-releases. `docs/release-notes/` keeps the sources of the pages that still change, the previous stable release and newer: an older page already points at the current release and stays as it is.

A failed part doesn't need a full rebuild: `gh workflow run release.yml -f tag=vX.Y -f resume=true` reuses the kernel RPM on the release and the `:vX.Y` image, and redoes the disk image and loader.

A new release's kernel becomes the kernel of `:beta` as soon as it is built (`pin-kernel.yml` from `release.yml`), and both images are rebuilt. After testers confirm: `gh release edit vX.Y --prerelease=false --latest`; `pin-kernel.yml` then pins it for `:stable` (and `:beta`, unless a newer pre-release is there) and rebuilds both. Both images are rebuilt every Monday with Bazzite's base updates, or with `gh workflow run bootc-build-image.yml`: `:stable` from the stable release's tag (only the pins come from `main`), `:beta` from `main`. A fix reaches Stable with the next stable release.

Who tests what before a pre-release is promoted: [testing.md](testing.md).

## Upstreaming

`tools/upstream-pr.sh` turns a patch into a pull request against a ps5-linux-patches-style repository (`--repo`). rmux's, the original target, was removed from GitHub in November 2026.

## X.Y releases rebase

Every X.Y release (not X.Y.Z) starts from the newest upstream loader, and from rmux's newest kernel branch while it was published. His repository was removed from GitHub in November 2026: `build.sh` takes his branch from our mirror, [VivaLaVent/ps5-linux-patches-rmux](https://github.com/VivaLaVent/ps5-linux-patches-rmux), at the pinned commit, and the kernel base moves only by our own choice now.

1. Run **Upstream audit** (Actions, or `bash tools/audit-upstream.sh`): which of `patches/` and `loader/patches/` still apply, which upstream already has, which conflict.
2. Drop what upstream has, port what conflicts, move the pins (`build.sh`: branch, commit and `KERNEL_TAG`; `loader/pins.env`).
3. Compile the changed files, then release as a pre-release for FLAVA3, Verde, Pro and original-PS5 testers.

The kernel is named `<version>-viva` (for example `7.3.6-viva`).

Promote a tested pre-release with `bash tools/release.sh --promote vX.Y[.Z]`: it marks the release Latest and re-renders every release page, because each page names the current stable release and pre-release. Only the newest pre-release, while it is newer than the stable one, shows "Known issues" and "What to test"; every other page links to the current releases instead.

The kernel is only rebuilt when `build.sh` or a file in `patches/` changes; otherwise the RPM of the release built from the same files is reused (`linux-ps5-kernel.inputs`), which saves the kernel's 13 minutes.

The loader is only rebuilt when `loader/pins.env`, `loader/build.sh` or a file in `loader/patches/` changes; otherwise the last release's ELF is reused. A rebuild needs the pinned commit from `LOADER_REPO`, and soniciso1's repository no longer has `18e3757` (its history was rewritten in November 2026): leave those files byte-identical, comments included, until `LOADER_REPO` points at a repository that has the commit.
