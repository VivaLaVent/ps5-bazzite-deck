# PS5 Bazzite Deck

[Bazzite](https://bazzite.gg) in Steam Deck mode for the PlayStation 5: Bazzite Deck as it ships, plus what the PS5's
hardware and its controller need and the optimizations that make games run well on it. It runs from a USB drive or the
M.2 slot and starts in Game Mode, with the KDE desktop one click away. The PS5's own system stays untouched.

Not affiliated with Bazzite, Universal Blue or Sony. Ask here or on Discord, not in Bazzite's channels.

> **I currently don't have a PS5 to test on.** Every release is tested by the community before it reaches Stable. If PS5 Bazzite Deck is useful to you, a [donation on Ko-fi](https://ko-fi.com/vivalavent) would help me get a console again. Thank you!

## Install and use

- [Wiki](https://wiki.ps5-linux.eu/choose/bazzite-deck): requirements, install, updating, troubleshooting
- [Releases](https://github.com/VivaLaVent/ps5-bazzite-deck/releases): use the one marked **Latest**; **Pre-release** builds are for testing
- [Changelog](CHANGELOG.md)
- Fresh installs log in as **ps5** / **ps5**, and SSH is on: change the password with `passwd` after the first start
- Updates: Steam's **Settings → System** or `sudo bootc upgrade`; back: `sudo bootc rollback` (by itself after two starts in a row that end in the emergency shell). Steam's OS Update Channel switches between Stable and Beta

## This repository

| Folder | What it builds |
|---|---|
| `kernel/` | the PS5 kernel: Linux and `kernel/patches/series` (rmux's PS5 patch set first), built by `kernel/build.sh` in `kernel/builder` |
| `loader/` | bazzite-bootc-loader: the official ps5-linux-loader with `loader/patches` |
| `image/` | the image: `Containerfile`, the PS5 files, one folder per feature (`features/`), RADV with DirectMesh (`mesa/`), MangoHud (`mangohud/`), drivers (`kmods/`), the disk image (`disk/`) |
| `tools/` | what you run yourself (`ps5-report.sh`, `ps5-m2-install.sh`, `gpt-first-lba.py`) and the release scripts |
| `tests/` | script tests and property tests (`bash tests/props/run.sh`) |
| `docs/` | [where things are](docs/layout.md), [how it's built](docs/building.md) and what it changes in Bazzite Deck, [releasing](docs/releasing.md), [testing](docs/testing.md), release notes |

## Community

[Discord](https://discord.gg/RquF23vt7y) (help in `#bazzite-problems`) · [Ko-fi](https://ko-fi.com/vivalavent) · [Credits](https://wiki.ps5-linux.eu/credits)

## License

The project's own scripts and tooling are under the [BSD Zero Clause License](LICENSE), the most permissive terms, no attribution required. The patches under `loader/`, `kernel/`, `image/mesa/` and `image/mangohud/` are modifications of their upstream projects (the ps5-linux loader, the Linux kernel, Mesa, MangoHud) and stay under those projects' licenses: the kernel patches are GPL-2.0-only, see [kernel/LICENSE.md](kernel/LICENSE.md).
