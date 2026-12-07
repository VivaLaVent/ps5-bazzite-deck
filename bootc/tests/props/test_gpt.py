"""gpt-first-lba.py on any partition layout (v2.11: PS5 system software 4.x needs first usable LBA 34)."""
import os, shutil, subprocess, sys, tempfile, unittest
from hypothesis import given, settings, strategies as st

sys.path.insert(0, os.path.dirname(__file__))
from common import PROFILE, repo_file

TOOL = os.environ.get("MUTANT", repo_file("bootc/tools/gpt-first-lba.py"))
SFDISK = shutil.which("sfdisk") or "/usr/sbin/sfdisk"
TYPES = ["21686148-6449-6E6F-744E-656564454649", "C12A7328-F81F-11D2-BA4B-00A0C93EC93B",
         "0FC63DAF-8483-4772-8E79-3D69D8477DE4", "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7"]


def sh(*cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, timeout=60, **kw)


def layout(img):
    out = sh(SFDISK, "-d", img).stdout.splitlines()
    return [l.split(", uuid=")[0] for l in out if l.startswith(img)]


def changed_sectors(a, b):
    out, step = set(), 1 << 20
    for off in range(0, len(a), step):
        if a[off:off + step] != b[off:off + step]:
            out |= {(off + i) // 512 for i in range(min(step, len(a) - off)) if a[off + i] != b[off + i]}
    return out


def first_lba(img):
    return next(l.split(": ")[1] for l in sh(SFDISK, "-d", img).stdout.splitlines() if l.startswith("first-lba"))


@unittest.skipUnless(os.path.exists(SFDISK), "needs sfdisk")
class Gpt(unittest.TestCase):
    @settings(PROFILE, max_examples=min(PROFILE.max_examples, 40))
    @given(mib=st.integers(8, 96), first=st.sampled_from([2048, 4096, 34, 40]), grow=st.integers(0, 64),
           parts=st.lists(st.tuples(st.integers(1, 30), st.sampled_from(TYPES)), min_size=1, max_size=5))
    def test_any_layout(self, mib, first, grow, parts):
        d = tempfile.mkdtemp()
        try:
            img = os.path.join(d, "a.img")
            with open(img, "wb") as f:
                f.truncate(mib << 20)
            spec = f"label: gpt\nfirst-lba: {first}\n" + "".join(f"size={s}M, type={t}\n" for s, t in parts)
            if sh(SFDISK, "-q", img, input=spec).returncode:
                return  # more partitions than the disk holds
            before, orig = layout(img), open(img, "rb").read()
            if grow:  # flashed to a bigger drive: the backup header is no longer at the end
                with open(img, "ab") as f:
                    f.truncate((mib + grow) << 20)
                orig = open(img, "rb").read()
            r = sh(sys.executable, TOOL, img, "--apply")
            self.assertEqual(r.returncode, 0, r.stderr)
            after = open(img, "rb").read()
            self.assertEqual(first_lba(img), "34")
            self.assertEqual(layout(img), before, "partitions untouched")
            self.assertEqual(sh(SFDISK, "--verify", img).returncode, 0, "both headers and checksums valid")
            self.assertLessEqual(changed_sectors(orig, after), {1, (mib << 11) - 1}, "only the two header sectors change")
            sh(sys.executable, TOOL, img, "--first-lba", str(first), "--apply")
            self.assertEqual(open(img, "rb").read(), orig, "undo restores every byte")
        finally:
            shutil.rmtree(d)


if __name__ == "__main__":
    unittest.main()
