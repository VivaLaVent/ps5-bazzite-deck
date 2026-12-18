"""Warm reboot without the boot USB drive (#120): ps5-kexec takes the newest boot entry whose files exist."""
import os, shutil, sys, tempfile, unittest
from hypothesis import given, strategies as st

sys.path.insert(0, os.path.dirname(__file__))
from common import PROFILE, load_script

kexec = load_script("ps5_kexec", os.environ.get("MUTANT", "image/features/reboot/files/usr/bin/ps5-kexec"))

entry = st.fixed_dictionaries({
    "version": st.integers(0, 9) | st.just("x"), "files": st.booleans(), "options": st.booleans(),
    "prefix": st.sampled_from(["", "/boot"])})


class Kexec(unittest.TestCase):
    @PROFILE
    @given(entries=st.lists(entry, max_size=5))
    def test_newest_complete_entry(self, entries):
        boot = tempfile.mkdtemp()
        try:
            os.makedirs(os.path.join(boot, "loader/entries"))
            for i, e in enumerate(entries):
                d = os.path.join(boot, f"ostree/default-{i}")
                os.makedirs(d)
                if e["files"]:
                    for f in ("vmlinuz", "initramfs.img"):
                        open(os.path.join(d, f), "w").write(f"{f}-{i}")
                with open(os.path.join(boot, f"loader/entries/ostree-{i}.conf"), "w") as f:
                    f.write(f"title {i}\nversion {e['version']}\n" + (f"options ostree=/x/{i}\n" if e["options"] else "") +
                            f"linux {e['prefix']}/ostree/default-{i}/vmlinuz\ninitrd {e['prefix']}/ostree/default-{i}/initramfs.img\n")
            got = kexec.bls_target(boot)
            usable = [(int(e["version"]) if e["version"] != "x" else 0, i) for i, e in enumerate(entries)
                      if e["files"] and e["options"]]
            if not usable:
                self.assertIsNone(got)
                return
            best = max(v for v, _ in usable)
            kernel, initrd, cmdline, _ = got
            i = int(cmdline.rsplit("/", 1)[1])
            self.assertIn((best, i), usable, "the newest entry that can boot")
            self.assertEqual(open(kernel).read(), f"vmlinuz-{i}")
            self.assertEqual(open(initrd).read(), f"initramfs.img-{i}", "kernel and initrd of the same entry")
        finally:
            shutil.rmtree(boot)


if __name__ == "__main__":
    unittest.main()
