#!/usr/bin/python3
"""Bazzite Portal for the PS5: adds the page in ps5.yml and takes out what can't work here.

  python3 -I portal.py /usr/share/yafti/yafti.yml ps5.yml
"""
import os, sys
import yaml

# each needs something the PS5 doesn't have
DROP = {
    # an image without the PS5 kernel, through bazzite-rollback-helper, which build.sh switches off
    "rebase-bazzite-stable", "rebase-bazzite-testing", "rollback-bazzite",
    # GRUB
    "hide-grub", "grub-timeout", "regenerate-grub",
    # UEFI
    "Reboot to UEFI", "boot-to-windows",
    # another graphics chip
    "configure-amd-hdmi21", "update-nvidia-runtime", "intel-i915-sleep-fix",
}


def merge(portal, page):
    """The Portal with the page in second place; also the ids that Bazzite no longer has."""
    if not isinstance(portal, dict) or not portal.get("screens"):
        raise ValueError("no screens in Bazzite's file: its format has changed")
    seen, screens = set(), []
    for screen in portal["screens"]:
        actions = screen.get("actions") or []
        seen |= {a.get("id") for a in actions}
        left = [a for a in actions if a.get("id") not in DROP]
        # a page that held nothing else goes too
        if left or not actions:
            screens.append({**screen, "actions": left} if actions else screen)
    screens = [s for s in screens if s.get("title") != page["title"]]
    return {**portal, "screens": screens[:1] + [page] + screens[1:]}, sorted(DROP - seen)


def main():
    path, page = sys.argv[1:]
    with open(path, encoding="utf-8") as f:
        portal = yaml.safe_load(f)
    with open(page, encoding="utf-8") as f:
        portal, missing = merge(portal, yaml.safe_load(f))
    for name in missing:
        print(f"::warning::Bazzite Portal has no '{name}' any more: check portal.py's list")
    with open(path + ".new", "w", encoding="utf-8") as f:
        yaml.safe_dump(portal, f, allow_unicode=True, sort_keys=False, width=1000)
    os.chmod(path + ".new", 0o644)
    os.replace(path + ".new", path)


if __name__ == "__main__":
    main()
