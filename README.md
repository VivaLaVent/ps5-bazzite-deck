# PS5 Bazzite Deck

[Bazzite](https://bazzite.gg) in Steam Deck mode for the PlayStation 5. It runs from a USB drive or the M.2 slot and starts in Game Mode, with the KDE desktop one click away. The PS5's own system stays untouched.

Not affiliated with Bazzite, Universal Blue or Sony. Ask here or on Discord, not in Bazzite's channels.

> **I currently don't have a PS5 to test on.** Every release is tested by the community before it reaches Stable. If PS5 Bazzite Deck is useful to you, a [donation on Ko-fi](https://ko-fi.com/vivalavent) would help me get a console again. Thank you!

## Install

- [Wiki](https://wiki.ps5-linux.eu/choose/bazzite-deck): requirements, install, troubleshooting
- [Releases](https://github.com/VivaLaVent/ps5-bazzite-deck/releases): use the one marked **Latest**; **Pre-release** builds are for testing
- [Changelog](CHANGELOG.md)
- Fresh installs log in as **ps5** / **ps5**, and SSH is on: change the password with `passwd` after the first start

## Updates

The system is one bootc image: `sudo bootc upgrade` updates it, `sudo bootc rollback` goes back. Steam's OS Update Channel switches between Stable and Beta. Start it with bazzite-bootc-loader from the same release. Details: [bootc/README.md](bootc/README.md).

## Community

[Discord](https://discord.gg/RquF23vt7y) (help in `#bazzite-problems`) · [Ko-fi](https://ko-fi.com/vivalavent) · [Credits](https://wiki.ps5-linux.eu/credits)
