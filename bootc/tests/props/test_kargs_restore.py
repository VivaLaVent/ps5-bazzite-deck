"""ps5-kargs-restore (#112, #129) over any history of images, upgrades that drop options and options the user
removed or changed: what an upgrade dropped comes back, what the user did stays."""
import os, sys, unittest
from hypothesis import given, strategies as st

sys.path.insert(0, os.path.dirname(__file__))
from common import PROFILE, load_script

OPTS = ["quiet", "rhgb", "mitigations=off", "ttm.pages_limit=2621440", "init_on_alloc=0", "console=ttyTitania0",
        "console=tty0", "idle=halt"]
base_st = st.lists(st.sampled_from(OPTS), min_size=1, max_size=8, unique=True)


def load():
    # the script ends in sys.exit(main()): loaded with main() stubbed out by argv that only prints help would exit,
    # so its functions are taken from the source instead
    src = open(os.path.join(os.path.dirname(__file__), "..", "..", "system_files/usr/bin/ps5-kargs-restore")
               if "MUTANT" not in os.environ else os.environ["MUTANT"]).read()
    ns = {}
    exec(compile(src.replace("sys.exit(main())", ""), "ps5-kargs-restore", "exec"), ns)
    return ns


K = load()


class KargsRestore(unittest.TestCase):
    @PROFILE
    @given(base=base_st, data=st.data())
    def test_one_decision(self, base, data):
        cmdline = data.draw(st.lists(st.sampled_from(OPTS + ["ttm.pages_limit=3000000", "foo=1"]), unique=True))
        state = data.draw(st.none() | st.fixed_dictionaries({
            "image": st.sampled_from(["A", "B"]), "base": base_st,
            "cmdline": st.lists(st.sampled_from(OPTS), unique=True)}))
        add = K["to_restore"](base, cmdline, "A", state)
        self.assertLessEqual(set(add), set(base), "only the image's own options are ever added")
        self.assertFalse(set(add) & set(cmdline), "never an option that is already there")
        self.assertEqual(len(add), len(set(add)))
        if state and state["image"] == "A":
            self.assertEqual(add, [], "same image as the last start: what is missing was removed by the user")
        if state is None:
            for k in base:
                if k not in cmdline and not K["satisfied"](k, base, cmdline):
                    self.assertIn(k, add, "no history: every missing option is added")

    @PROFILE
    @given(base=base_st, data=st.data())
    def test_history(self, base, data):
        """Starts in sequence: each is an upgrade that may drop options, or a start on the same image after the user
        deleted one. What the tool appends is on the command line of the following start, as rpm-ostree does."""
        # the tool has run once on this install: with no record at all it adds every missing option, by design
        cmdline, image, deleted = list(base), 0, set()
        state = {"image": "0", "base": list(base), "cmdline": list(base)}
        for _ in range(data.draw(st.integers(1, 6))):
            dropped = set()
            if data.draw(st.booleans()):
                image += 1   # rpm-ostree upgrade: the new deployment may lack some of the image's options
                dropped = set(data.draw(st.lists(st.sampled_from(base), unique=True))) - deleted
                cmdline = [k for k in cmdline if k not in dropped]
            elif data.draw(st.booleans()) and cmdline:
                gone = data.draw(st.sampled_from(cmdline))   # rpm-ostree kargs --delete on this image
                # with nothing pending to restore, as the tool's notes say for a delete
                cmdline = [k for k in cmdline if k != gone]
                deleted.add(gone)
            add = K["to_restore"](base, cmdline, str(image), state)
            for k in deleted:
                self.assertNotIn(k, add, f"{k} was deleted by the user and must stay deleted")
            for k in dropped:
                if not K["satisfied"](k, base, cmdline):
                    self.assertIn(k, add, f"{k} was dropped by the upgrade and must come back")
            # the record main() writes: the command line with what was just added
            cmdline = cmdline + add
            state = {"image": str(image), "base": list(base), "cmdline": list(cmdline)}


if __name__ == "__main__":
    unittest.main()
