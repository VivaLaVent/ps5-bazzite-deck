"""Things that must agree across files, each one broken once before."""
import glob, os, re, sys, unittest

sys.path.insert(0, os.path.dirname(__file__))
from common import repo_file


def read(path):
    return open(repo_file(path), encoding="utf-8").read()


def version(tag):
    return tuple(int(x) for x in tag[1:].split("."))


class GpuIds(unittest.TestCase):
    """v3.0.2 (#78): DirectMesh's PCI list, the session generator and ps5-directmesh each knew different GPU ids."""

    def ids(self, path, pattern):
        text = read(path)
        m = re.search(pattern, text)
        self.assertTrue(m, f"{path}: no GPU id list found")
        return m

    def test_directmesh(self):
        mesa = set(re.findall(r"^\+\s+case 0x(13[0-9a-f]{2}):", read("bootc/mesa/directmesh/0001-ps5-pci-id.patch"), re.M))
        for path in ("bootc/system_files/usr/lib/systemd/user-environment-generators/60-ps5-directmesh",
                     "bootc/system_files/usr/bin/ps5-directmesh"):
            alts = self.ids(path, r"0x13\(([0-9a-f|]+)\)").group(1).split("|")
            self.assertEqual({"13" + a for a in alts}, mesa, path)

    def test_pro(self):
        for path in ("bootc/system_files/usr/bin/ps5-perf", "bootc/system_files/usr/bin/ps5-first-boot", "tools/ps5-report.sh"):
            self.assertRegex(read(path), r"13d\[ac\]", f"{path}: the Pro is 13da and 13dc")


class Changelog(unittest.TestCase):
    def test_headings(self):
        """#121: a CHANGELOG edit replaced the v3.4.3 heading."""
        # "unreleased" is the next release's entry until tools/release.sh dates it
        heads = re.findall(r"^## \[(v[\d.]+)\] – (?:\d{4}-\d{2}-\d{2}|unreleased)$", read("CHANGELOG.md"), re.M)
        self.assertEqual(len(heads), len(set(heads)), "each version once")
        self.assertEqual(heads, sorted(heads, key=version, reverse=True), "newest first")
        for f in glob.glob(repo_file("docs/release-notes/v*.md")):
            tag = os.path.basename(f)[:-3]
            self.assertIn(tag, heads, f"{tag} has release notes but no CHANGELOG entry")


class Writing(unittest.TestCase):
    def test_no_em_dashes(self):
        files = ["README.md", "CHANGELOG.md", "bootc/README.md"] + glob.glob(repo_file("docs/**/*.md"), recursive=True) \
            + glob.glob(repo_file("bootc/docs/*.md"))
        for f in files:
            self.assertNotIn("\u2014", open(repo_file(f), encoding="utf-8").read(), f)


class ModuleOptions(unittest.TestCase):
    """Every option of our kernel code that the image, the scripts or the docs name has to exist, or setting it
    does nothing (removed switches were still in ps5-report and the notes, v3.3)."""
    # defined in rmux's linux.patch, which isn't in this repository
    RMUX = {("amdgpu", "ps5_cu_unlock"), ("amdgpu", "force_1080p"), ("amdgpu", "ps5_vram_limit")}

    def defined(self):
        out = set()
        series = re.findall(r"^([^#\s]+\.patch)", read("patches/series"), re.M)
        for p in series:
            for name in re.findall(r"^\+.*module_param(?:_named|_cb|_array)?\(\s*(\w+)", read(f"patches/{p}"), re.M):
                out.add(name)
        return out

    def used(self):
        files = ["tools/ps5-report.sh", "README.md", "bootc/README.md"] + \
            glob.glob(repo_file("bootc/system_files/**/*"), recursive=True) + glob.glob(repo_file("docs/*.md"))
        out = set()
        for f in files:
            f = repo_file(f)
            if not os.path.isfile(f):
                continue
            text = open(f, encoding="utf-8", errors="replace").read()
            out |= {(m, p, f) for m, p in re.findall(r"\b(hdmi|ps5_fan|ps5_rtc|ps5_gpufreq|amdgpu)\.(\w+)=", text)}
            out |= {(m, p, f) for m, p in re.findall(r"/sys/module/(\w+)/parameters/(\w+)", text)}
            for m, rest in re.findall(r"P=/sys/module/(\w+)/parameters(.*?)(?:\n\S|\Z)", text, re.S):
                out |= {(m, p, f) for p in re.findall(r"\$P/(\w+)", rest)}
                for names in re.findall(r"for f in ([\w ]+); do[^\n]*\$P/\$f", rest):
                    out |= {(m, p, f) for p in names.split()}
        ours = {"hdmi", "ps5_fan", "ps5_rtc", "ps5_gpufreq", "amdgpu", "btusb", "btmtk", "ps5_s2idle"}
        return {(m, p, f) for m, p, f in out if m in ours and (m != "amdgpu" or p.startswith("ps5_"))}

    def test_options_exist(self):
        have = self.defined()
        missing = sorted(f"{m}.{p} in {os.path.relpath(f, repo_file(''))}" for m, p, f in self.used()
                         if p not in have and (m, p) not in self.RMUX)
        self.assertEqual(missing, [])


if __name__ == "__main__":
    unittest.main()
