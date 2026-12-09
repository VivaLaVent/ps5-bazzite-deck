"""What ps5-report saves for a bug report: no full Bluetooth or network address, no display serial (#121)."""
import base64, os, re, subprocess, sys, unittest
from hypothesis import given, strategies as st

sys.path.insert(0, os.path.dirname(__file__))
from common import PROFILE, repo_file

REPORT = os.environ.get("MUTANT", repo_file("tools/ps5-report.sh"))
FULL = re.compile(r"[0-9A-Fa-f]{2}([:_-])(?:[0-9A-Fa-f]{2}\1){4}[0-9A-Fa-f]{2}")


def run(flag, data):
    return subprocess.run(["bash", REPORT, flag], input=data, capture_output=True, check=True, timeout=30).stdout


def mask(text):
    return run("--mask", text.encode("utf-8", "surrogateescape")).decode("utf-8", "surrogateescape")


octet = st.integers(0, 255).map(lambda n: f"{n:02x}")
mac = st.tuples(st.lists(octet, min_size=6, max_size=6), st.sampled_from(":_-"), st.booleans()).map(
    lambda t: (t[1].join(t[0]).upper() if t[2] else t[1].join(t[0])))
# what surrounds addresses in btmgmt, bluetoothd and kernel lines, word characters right before them included
around = st.sampled_from(["addr ", "dev_", "/org/bluez/hci0/dev_", "hci0:", "0", "a", "[", " (", "=", "\n", "", "x1"])
filler = st.text(st.characters(blacklist_characters=":_-\x1b", blacklist_categories=("Cs", "Co")), max_size=30)


class Mask(unittest.TestCase):
    @PROFILE
    @given(parts=st.lists(st.tuples(filler, around, mac), min_size=1, max_size=5), tail=filler)
    def test_no_address_survives(self, parts, tail):
        text = "".join(f + a + m for f, a, m in parts) + tail
        out = mask(text)
        self.assertIsNone(FULL.search(out), f"a full address in the saved file: {out!r}")
        for _, _, m in parts:
            sep = m[2]
            self.assertIn(m[:9] + sep.join(["xx"] * 3), out, "the maker part stays, for telling chips apart")

    @PROFILE
    @given(text=filler)
    def test_other_text_untouched(self, text):
        self.assertEqual(mask(text), text)

    @PROFILE
    @given(parts=st.lists(st.tuples(filler, around, mac), max_size=4))
    def test_twice_is_once(self, parts):
        once = mask("".join(f + a + m for f, a, m in parts))
        self.assertEqual(mask(once), once)

    def test_run_from_a_pipe(self):
        """The release notes run it as bash <(curl ...): the script can't be read a second time, so a filter that
        starts the script again gets an empty one and saves an empty file (a v3.4.6 draft did)."""
        out = subprocess.run(["bash", "-c", 'bash <(cat "$1") --mask', "_", REPORT], input=b"addr AA:BB:CC:DD:EE:FF\n",
                             capture_output=True, check=True, timeout=30).stdout
        self.assertEqual(out, b"addr AA:BB:CC:xx:xx:xx\n")
        self.assertNotIn("BASH_SOURCE", open(REPORT, encoding="utf-8").read())

    def test_colours_and_glyphs(self):
        self.assertEqual(mask("\x1b[1;32mok\x1b[0m  Wi-Fi"), "ok Wi-Fi")


descriptor = st.one_of(
    st.tuples(st.just(b"\0\0\0\xff\0"), st.binary(min_size=13, max_size=13)).map(b"".join),  # serial number text
    st.tuples(st.just(b"\0\0\0\xfc\0"), st.binary(min_size=13, max_size=13)).map(b"".join),  # display name
    st.binary(min_size=18, max_size=18))


class Edid(unittest.TestCase):
    @PROFILE
    @given(head=st.binary(min_size=54, max_size=54), descs=st.lists(descriptor, min_size=4, max_size=4),
           tail=st.binary(min_size=2, max_size=2), ext=st.sampled_from([b"", bytes(128)]) | st.binary(min_size=128, max_size=128))
    def test_no_serial(self, head, descs, tail, ext):
        edid = head + b"".join(descs) + tail + ext
        out = base64.b64decode(run("--edid", edid))
        self.assertEqual(len(out), len(edid))
        self.assertEqual(out[12:16], bytes(4), "the serial number field is zero")
        for i in range(54, 126, 18):
            if edid[i:i + 4] == b"\0\0\0\xff":
                self.assertEqual(out[i + 5:i + 18], b"\n" + b" " * 12, "the serial text is blank")
            else:
                self.assertEqual(out[i:i + 18], edid[i:i + 18], "other descriptors stay as they are")
        self.assertEqual(sum(out[:128]) % 256, 0, "the checksum still adds up, so the EDID still decodes")
        self.assertEqual(out[:12] + out[16:54] + out[128:], edid[:12] + edid[16:54] + edid[128:])

    @PROFILE
    @given(edid=st.binary(max_size=127))
    def test_short(self, edid):
        self.assertEqual(base64.b64decode(run("--edid", edid)), edid)


if __name__ == "__main__":
    unittest.main()


plain = st.sampled_from(["quiet", "rhgb", "rootwait", "mitigations=off", "idle=halt", "init_on_alloc=0", "tsc=nowatchdog",
                         "ttm.pages_limit=2621440", "transparent_hugepage=always", "console=ttyTitania0", "console=tty0"])


def report_kargs(entries, cmdline):
    import tempfile
    with tempfile.TemporaryDirectory() as d:
        with open(os.path.join(d, "10-ps5.toml"), "w") as f:
            f.write("kargs = [" + ", ".join(f'"{e}"' for e in entries) + "]\n")
        with open(os.path.join(d, "cmdline"), "w") as f:
            f.write(" ".join(cmdline) + "\n")
        out = subprocess.run(["bash", REPORT, "--kargs", d, os.path.join(d, "cmdline")], capture_output=True, text=True,
                             check=True, timeout=30).stdout
    added = re.search(r"kernel options added: (.*)", out).group(1).split()
    m = re.search(r"image kernel options missing: (.*)", out)
    return [] if added == ["none"] else added, m.group(1).split() if m else []


class Kargs(unittest.TestCase):
    """dirtymisfit, 8 Dec: Bazzite's "quiet rhgb" is one kargs.d entry, and ps5-report called both missing while
    both were on the command line."""

    @PROFILE
    @given(opts=st.lists(plain, min_size=1, max_size=8, unique=True), joins=st.lists(st.booleans(), max_size=8),
           drop=st.sets(st.integers(0, 7)), extra=st.lists(st.sampled_from(["hdmi.tmds_khz=600000", "nomodeset"]),
                                                              unique=True), order=st.randoms(use_true_random=False))
    def test_missing_is_what_was_dropped(self, opts, joins, drop, extra, order):
        entries = [opts[0]]
        for o, j in zip(opts[1:], joins + [False] * len(opts)):
            if j:
                entries[-1] += " " + o
            else:
                entries.append(o)
        cmdline = [o for i, o in enumerate(opts) if i not in drop] + extra
        order.shuffle(cmdline)
        added, missing = report_kargs(entries, ["rw", "root=UUID=1"] + cmdline)
        self.assertEqual(sorted(missing), sorted(o for i, o in enumerate(opts) if i in drop))
        self.assertEqual(sorted(added), sorted(extra))

    def test_changed_value_is_not_missing(self):
        added, missing = report_kargs(["quiet rhgb", "ttm.pages_limit=2621440"], ["quiet", "rhgb", "ttm.pages_limit=999"])
        self.assertEqual((added, missing), (["ttm.pages_limit=999"], []))
