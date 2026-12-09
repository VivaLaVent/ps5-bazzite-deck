"""Release pages for any set of releases (v3.4): only the newest pre-release, while newer than the stable release,
shows Known issues and What to test; every other old page links to the current one by a link that never goes stale."""
import contextlib, io, json, os, shutil, sys, tempfile, unittest
from hypothesis import given, strategies as st

sys.path.insert(0, os.path.dirname(__file__))
from common import PROFILE, load_script

LATEST = "https://github.com/VivaLaVent/ps5-bazzite-deck/releases/latest"
versions = st.lists(st.tuples(st.integers(2, 4), st.integers(0, 9), st.integers(0, 3)), min_size=1, max_size=8,
                    unique=True).map(lambda vs: [f"v{a}.{b}" + (f".{c}" if c else "") for a, b, c in vs])


@st.composite
def releases(draw):
    tags = draw(versions)
    pre = {t: draw(st.booleans()) for t in tags}
    stables = [t for t in tags if not pre[t]]
    # GitHub's "latest" is a stable release, normally the newest; a promoted older one is possible
    latest = draw(st.sampled_from(stables)) if stables else None
    return tags, pre, latest


class ReleaseNotes(unittest.TestCase):
    @PROFILE
    @given(rel=releases())
    def test_pages(self, rel):
        tags, pre, latest = rel
        rn = load_script("release_notes", os.environ.get("MUTANT", "tools/release_notes.py"))
        src = tempfile.mkdtemp()
        try:
            os.makedirs(os.path.join(src, "docs/release-notes"))
            for t in tags:
                with open(os.path.join(src, "docs/release-notes", f"{t}.md"), "w") as f:
                    f.write(f"## What's new\nPre-release on top of v1.0.\n\n- {t} things\n\n## Known issues\n- {t} issue\n\n## What to test\n- {t} test\n")
            rn.SRC = src

            def gh(*args):
                if args[:2] == ("release", "list"):
                    return json.dumps([{"tagName": t, "isPrerelease": pre[t], "isLatest": t == latest, "isDraft": False}
                                       for t in tags])
                if args[:2] == ("release", "view"):
                    return json.dumps({"body": "", "assets": [{"name": f"bazzite-bootc-loader-{args[2]}.elf"}]})
                raise AssertionError(args)
            rn.gh = gh

            stable, current_pre, prerelease = rn.release_states()
            pages = {t: rn.render(t, stable, current_pre, prerelease) for t in rn.tags()}
            testing = [t for t, p in pages.items() if "## Known issues" in p or "## What to test" in p]
            newest_pre = max((t for t in tags if pre[t]), key=rn.version, default=None)
            if newest_pre and (latest is None or rn.version(newest_pre) > rn.version(latest)):
                self.assertEqual(testing, [newest_pre])
            else:
                self.assertEqual(testing, [], "no page asks for testing when no pre-release is newer than stable")
            for t, p in pages.items():
                self.assertIn(f"{t} things", p)
                # a promoted release's page no longer calls it a pre-release (v3.4.5's did)
                self.assertEqual("Pre-release on top of" in p, pre[t])
                # install, update and problems come from the renderer, once per page, for this page's own files
                for head in ("## Install", "## Update", "## Problems", "## Files"):
                    self.assertEqual(p.count(head + "\n"), 1, head)
                self.assertIn(f"`ps5-bazzite-deck-bootc-{t}.img.7z.001`", p)
                self.assertIn(f"`bazzite-bootc-loader-{t}.elf`", p)
                if t not in (latest, current_pre):
                    self.assertIn(LATEST, p, f"{t} is old: it points at the current release")
                for other in tags:
                    if other != t:
                        self.assertNotIn(f"/releases/tag/{other}", p, "no version-specific links that go stale")
                self.assertNotIn("\u2014", p, "no em dashes")
        finally:
            shutil.rmtree(src)


class Publish(unittest.TestCase):
    @PROFILE
    @given(outcome=st.dictionaries(st.sampled_from([f"v3.{i}" for i in range(12)]),
                                   st.sampled_from(["ok", "not found", "HTTP 502"]), min_size=1))
    def test_failures_fail_the_workflow(self, outcome):
        """#121: a page that couldn't be updated used to pass silently; a tag without a release is fine."""
        rn = load_script("release_notes", os.environ.get("MUTANT", "tools/release_notes.py"))
        rn.release_states = lambda: (None, None, {})
        rn.render = lambda tag, *a: "notes"

        def gh(*args):
            if args[:2] == ("release", "edit") and outcome[args[2]] != "ok":
                raise RuntimeError(outcome[args[2]])
        rn.gh = gh
        sys.argv = ["release_notes.py"] + list(outcome)
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            try:
                rn.main()
                code = 0
            except SystemExit as e:
                code = e.code
        lines = out.getvalue().splitlines()
        self.assertEqual([l.split()[1].rstrip(":") for l in lines], list(outcome), "one line per page, in order")
        bad = [t for t, o in outcome.items() if o == "HTTP 502"]
        if bad:
            self.assertIn(" ".join(bad), str(code))
        else:
            self.assertEqual(code, 0)


if __name__ == "__main__":
    unittest.main()
