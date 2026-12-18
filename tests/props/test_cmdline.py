"""Kernel options on the boot partition across updates: the image's own replace the old ones, the user's stay."""
import os, sys, unittest
from hypothesis import given, strategies as st

sys.path.insert(0, os.path.dirname(__file__))
from common import PROFILE, load_script

sync = load_script("ps5_bootc_sync", os.environ.get("MUTANT", "image/features/updates/files/usr/bin/ps5-bootc-sync"))

word = st.text("abcdefghij_.=0123456789", min_size=1, max_size=10)
option = word | st.sampled_from(["root=UUID=r", "rw", "quiet", "ostree=/ostree/boot.0/default/a/0",
                                 "ostree=/ostree/boot.1/default/b/0", "amdgpu.ps5_cu_unlock=3", "ttm.pages_limit=2621440"])
options = st.lists(option, max_size=8, unique=True)


class Cmdline(unittest.TestCase):
    @PROFILE
    @given(old=options, new=options, user=options)
    def test_update(self, old, new, user):
        user = [t for t in user if t not in old]
        current = " ".join(old + user)
        merged = sync.merge_cmdline(current, " ".join(old), " ".join(new)).split()
        mine = [t for t in user if t not in new and not t.startswith(("root=", "ostree="))]
        self.assertEqual(merged[:len(new)], new, "the image's options come first, all of them")
        self.assertEqual(merged[len(new):], mine, "the user's own options are kept, in their order")
        for t in set(old) - set(new) - set(user):
            self.assertNotIn(t, merged, "an option the image dropped is gone (v2.x, newkarg test)")

    @PROFILE
    @given(old=options, new=options, user=options)
    def test_twice_is_once(self, old, new, user):
        """ps5-bootc-sync runs at boot and at shutdown: the second run must not change anything."""
        once = sync.merge_cmdline(" ".join(old + user), " ".join(old), " ".join(new))
        self.assertEqual(sync.merge_cmdline(once, " ".join(new), " ".join(new)), once)

    @PROFILE
    @given(new=options, user=options)
    def test_one_root(self, new, user):
        """Two root= or ostree= options would start whichever the kernel reads last."""
        merged = sync.merge_cmdline(" ".join(user), "", " ".join(new)).split()
        for key in ("root=", "ostree="):
            self.assertLessEqual(sum(t.startswith(key) for t in merged), max(1, sum(t.startswith(key) for t in new)))


if __name__ == "__main__":
    unittest.main()
