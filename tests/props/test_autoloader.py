"""ps5_autoloader/ on the boot partition (#77, v3.4.1): opt-in, and only our own line in autoload.txt changes."""
import contextlib, io, os, shutil, sys, tempfile, unittest
from hypothesis import given, strategies as st

sys.path.insert(0, os.path.dirname(__file__))
from common import PROFILE, load_script

sync = load_script("ps5_bootc_sync", os.environ.get("MUTANT", "image/features/updates/files/usr/bin/ps5-bootc-sync"))

version = st.lists(st.integers(0, 12), min_size=2, max_size=3).map(lambda v: "v" + ".".join(map(str, v)))
ours = version.map(lambda v: f"bazzite-bootc-loader-{v}.elf") | st.just("bazzite-bootc-loader.elf")
theirs = st.sampled_from(["ftpsrv.elf", "etaHEN.bin", "kstuff.elf", "# a comment", "", "bazzite-bootc-loader-v3.elf.bak",
                          "websrv.elf", "bazzite-bootc-loader-old.elf"])


class Autoloader(unittest.TestCase):
    @PROFILE
    @given(image=ours, folder=st.booleans(), txt=st.none() | st.lists(ours | theirs, max_size=6),
           extra=st.lists(ours, max_size=3, unique=True))
    def test_autoloader(self, image, folder, txt, extra):
        t = tempfile.mkdtemp()
        try:
            esp, root = os.path.join(t, "esp"), os.path.join(t, "root")
            src = os.path.join(root, "usr/share/ps5-bazzite-deck/loader")
            os.makedirs(src)
            os.makedirs(esp)
            open(os.path.join(src, image), "w").write("elf " + image)
            d = os.path.join(esp, "ps5_autoloader")
            if folder:
                os.makedirs(d)
                for e in extra:
                    open(os.path.join(d, e), "w").write("old " + e)
                if txt is not None:
                    open(os.path.join(d, "autoload.txt"), "w").write("\n".join(txt) + "\n")
            before = {f: open(os.path.join(d, f)).read() for f in os.listdir(d)} if folder else None
            with contextlib.redirect_stdout(io.StringIO()):
                sync.autoloader(esp, root, False)

            if not folder:
                self.assertFalse(os.path.exists(d), "the folder is opt-in: never created (v3.4.1)")
                return
            after = {f: open(os.path.join(d, f)).read() for f in os.listdir(d)}
            is_ours = lambda l: sync.OUR_LOADER.match(l.strip())
            if txt is not None and not any(is_ours(l) for l in txt):
                self.assertEqual(after, before, "a user's own autoloader setup is left alone")
                return
            want = [image if is_ours(l) else l for l in (txt if txt is not None else [image])]
            self.assertEqual(after["autoload.txt"].split("\n")[:-1], want, "only our lines change, in place")
            self.assertEqual(after[image], "elf " + image)
            self.assertEqual([f for f in after if is_ours(f)], [image], "one loader of ours in the folder")
            for f in before:
                if not is_ours(f) and f != "autoload.txt":
                    self.assertEqual(after[f], before[f])
        finally:
            shutil.rmtree(t)


if __name__ == "__main__":
    unittest.main()
