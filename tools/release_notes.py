#!/usr/bin/env python3
"""Render docs/release-notes/<tag>.md with the release's files and update GitHub.

  python3 tools/release_notes.py [tag ...] [--dry-run]
"""
import json, os, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

REPO = "VivaLaVent/ps5-bazzite-deck"
DISCORD = "https://discord.gg/RquF23vt7y"
KOFI = "https://ko-fi.com/vivalavent"
SRC = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RELEASES = f"https://github.com/{REPO}/releases"
NO_PS5 = (f"> **I currently don't have a PS5 to test on.** Every release is tested by the community before it reaches Stable. "
          f"If PS5 Bazzite Deck is useful to you, a [donation on Ko-fi]({KOFI}) would help me get a console again. Thank you!\n")
# the same on every page: written once here, not in each release's notes
UPDATE = ("## Update\n`sudo bootc upgrade`, then start with the loader. From v3.6 on, Steam's own update button does the same "
          "(Settings → System). The loader isn't part of an update: change it when What's new says so.\n\n"
          "Stable follows the release marked **Latest**, Beta the newest pre-release: Steam → Settings → System → OS Update "
          "Channel, or `sudo bootc switch ghcr.io/vivalavent/ps5-bazzite-bootc:beta` (or `:stable`).\n")
PROBLEMS = ("## Problems\n- `sudo bootc rollback`, then power off and start with the loader.\n"
            "- It doesn't start at all: follow `ROLLBACK.txt` on the drive's boot partition.\n"
            f"- Report it in [Discord]({DISCORD}) with the file this saves, and paste its `SUMMARY` line:\n"
            "```\nbash <(curl -fsSL https://raw.githubusercontent.com/VivaLaVent/ps5-bazzite-deck/main/tools/ps5-report.sh)\n```\n")


def install(tag):
    img = f"ps5-bazzite-deck-bootc-{tag}.img"
    return ("## Install\nA USB drive or SSD of 64 GB or more; flashing erases it.\n\n"
            f"1. Extract `{img}.7z.001` with [7-Zip](https://www.7-zip.org). The first line of `{img}.sha256` is the image's SHA-256.\n"
            "2. Flash the `.img` with [balenaEtcher](https://etcher.balena.io), not Rufus. If Windows offers to format the drive, "
            "choose **Cancel**.\n"
            f"3. Start it with `bazzite-bootc-loader-{tag}.elf`. The first start takes a few minutes.\n")


def version(tag):
    return tuple(int(x) for x in tag[1:].split("."))


def tags():
    d = os.path.join(SRC, "docs/release-notes")
    t = [f[:-3] for f in os.listdir(d) if re.fullmatch(r"v\d+\.\d+(?:\.\d+)?\.md", f)]
    return sorted(t, key=version)


def release_states():
    rows = json.loads(gh("release", "list", "--repo", REPO, "--limit", "300", "--json", "tagName,isPrerelease,isLatest,isDraft"))
    rows = [r for r in rows if not r["isDraft"] and re.fullmatch(r"v\d+\.\d+(?:\.\d+)?", r["tagName"])]
    stable = next((r["tagName"] for r in rows if r["isLatest"]), None)
    pre = max((r["tagName"] for r in rows if r["isPrerelease"]), key=version, default=None)
    if pre and stable and version(pre) < version(stable):
        pre = None
    return stable, pre, {r["tagName"]: r["isPrerelease"] for r in rows}


def gh(*args):
    r = subprocess.run(["gh", *args], capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(r.stderr.strip())
    return r.stdout


def section(text, name):
    m = re.search(rf"^## {re.escape(name)}\n(.*?)(?=^## |\Z)", text, re.S | re.M)
    return m.group(1).strip() if m else ""


def files_section(tag, assets):
    known = [
        (f"ps5-bazzite-deck-bootc-{tag}.img.sha256", "checksums of the image and its volumes"),
        (f"bazzite-bootc-loader-{tag}.elf", "the PS5 Linux loader for this release: the official ps5-linux-loader with this project's patches, which also hands Linux "
                                            "the PS5 Pro GPU firmware, the Wi-Fi firmware and the console's Bluetooth pairings"),
        (f"bazzite-bootc-loader-{tag}.elf.sha256", "loader checksum"),
        (f"bazzite-bootc-loader-{tag}.elf.inputs", "what the loader was built from; an unchanged loader is reused by the next release"),
        ("linux-ps5-kernel.inputs", "what the kernel was built from; an unchanged kernel is reused by the next release"),
    ] + [(a, "PS5 Linux kernel RPM (used by the image build)") for a in sorted(assets) if a.endswith(".rpm")]
    vols = sorted(a for a in assets if re.fullmatch(rf"ps5-bazzite-deck-bootc-{re.escape(tag)}\.img\.7z\.\d{{3}}", a))
    lines = [f"- `ps5-bazzite-deck-bootc-{tag}.img.7z.*` – disk image, 7-Zip multi-volume (extract from `.001`)"] if vols else []
    lines += [f"- `{name}` – {desc}" for name, desc in known if name in assets]
    used = set(vols) | {name for name, _ in known}
    lines += [f"- `{a}`" for a in sorted(assets) if a not in used]
    return "## Files\n" + "\n".join(lines) + "\n"


def status(tag, stable, pre, prerelease):
    if tag in (stable, pre):
        return ""
    if prerelease.get(tag):
        return (f"> **This pre-release has been superseded.** The current stable release is always [here]({RELEASES}/latest); "
                f"newer pre-releases are at the top of [all releases]({RELEASES}).\n")
    return f"> **This is not the current release.** The current stable release is always [here]({RELEASES}/latest).\n"


def render(tag, stable=None, pre=None, prerelease=None):
    assets = [a["name"] for a in json.loads(gh("release", "view", tag, "--repo", REPO, "--json", "body,assets"))["assets"]]
    per = open(os.path.join(SRC, "docs/release-notes", f"{tag}.md"), encoding="utf-8").read()
    testing = tag == pre
    issues = [l for l in section(per, "Known issues").splitlines() if l.startswith("- ")] if testing else []
    known = ("## Known issues\n" + "\n".join(issues) + "\n") if issues else ""

    new = section(per, "What's new")
    if (prerelease or {}).get(tag) is False:
        # promoted: the notes were written for the pre-release, the page is a stable release's now
        new = re.sub(r"\APre-release on top of ", "On top of ", new)
    tests = section(per, "What to test") if testing else ""
    parts = [status(tag, stable, pre, prerelease or {}) + NO_PS5, "## What's new\n" + new + "\n", known,
             f"## What to test\n{tests}\n" if tests else "", install(tag), UPDATE, PROBLEMS, files_section(tag, assets)]
    return "\n".join(p for p in parts if p)


def publish(tag, stable, pre, prerelease, out, dry):
    """One page: (message, failed)."""
    try:
        notes = render(tag, stable, pre, prerelease)
        path = os.path.join(out, f"{tag}.md")
        open(path, "w", encoding="utf-8").write(notes)
        if dry:
            return f"rendered {tag} -> {path}", False
        gh("release", "edit", tag, "--repo", REPO, "--notes-file", path)
        return f"updated {tag}", False
    except RuntimeError as e:
        # a tag without a release is expected; any other failure has to fail the workflow (#121)
        if "not found" in str(e).lower():
            return f"skip {tag}: no release", False
        return f"FAILED {tag}: {e}", True


def main():
    dry = "--dry-run" in sys.argv
    out = tempfile.mkdtemp(prefix="release-notes-")
    stable, pre, prerelease = release_states()
    todo = [a for a in sys.argv[1:] if not a.startswith("--")] or tags()
    # pages are independent and each waits on two or three gh calls: one after another took a minute at every release
    with ThreadPoolExecutor(8) as pool:
        results = list(pool.map(lambda t: publish(t, stable, pre, prerelease, out, dry), todo))
    for msg, _ in results:
        print(msg)
    failed = [t for t, (_, bad) in zip(todo, results) if bad]
    if failed:
        sys.exit(f"release notes not updated: {' '.join(failed)}")


if __name__ == "__main__":
    main()
