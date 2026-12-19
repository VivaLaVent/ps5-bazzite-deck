"""Things that must agree across files, each one broken once before."""
import glob, os, re, subprocess, sys, tempfile, unittest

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

    MODEL = "image/features/base/files/usr/libexec/ps5/model.sh"

    def model_ids(self, name):
        """GPU ids model.sh maps to a model name."""
        out = set()
        for ids, model in re.findall(r"^\s+((?:0x13[0-9a-f]{2}\|?)+)\) echo (\w+) ;;$", read(self.MODEL), re.M):
            if model == name:
                out |= {i[2:] for i in ids.split("|")}
        return out

    def model(self, files):
        """What the library's three functions say for a fake root holding these files."""
        with tempfile.TemporaryDirectory() as root:
            for path, value in files.items():
                os.makedirs(os.path.dirname(root + path), exist_ok=True)
                with open(root + path, "w", encoding="utf-8") as f:
                    f.write(value + "\n")
            script = '. "$1"; ps5_model; ps5_is_oberon && echo oberon; ps5_is_pro && echo pro; true'
            run = subprocess.run(["sh", "-c", script, "sh", repo_file(self.MODEL)], env={"PS5_ROOT": root},
                                 capture_output=True, text=True, check=True)
            self.assertEqual(run.stderr, "")
            return run.stdout.split()

    def test_library(self):
        """kf-r06: a rename turned ps5_model into ps5_ps5_model; only the ps5_is_* helpers were checked."""
        gpu = "/sys/bus/pci/devices/0000:20:00.0/device"
        self.assertEqual(self.model({gpu: "0x13fb"}), ["original", "oberon"])
        self.assertEqual(self.model({gpu: "0x13db"}), ["revised", "oberon"])
        self.assertEqual(self.model({gpu: "0x13dc"}), ["pro", "pro"])
        self.assertEqual(self.model({}), ["unknown"])
        self.assertEqual(self.model({"/sys/firmware/ps5/model": "pro", gpu: "0x13fb"}), ["pro", "pro"], "the kernel's answer first")

    def test_directmesh(self):
        mesa = set(re.findall(r"^\+\s+case 0x(13[0-9a-f]{2}):", read("image/mesa/directmesh/0001-ps5-pci-id.patch"), re.M))
        self.assertEqual(self.model_ids("original") | self.model_ids("revised"), mesa, "Oberon in model.sh")
        for path in ("image/features/graphics/files/usr/lib/systemd/user-environment-generators/60-ps5-directmesh",
                     "image/features/graphics/files/usr/bin/ps5-directmesh"):
            self.assertIn("ps5_is_oberon", read(path), path)

    def test_pro(self):
        self.assertEqual(self.model_ids("pro"), {"13da", "13dc"}, "the Pro is 13da and 13dc")
        for path in ("image/features/power/files/usr/bin/ps5-perf", "image/features/install/files/usr/bin/ps5-first-boot",
                     "image/features/bluetooth/files/usr/bin/ps5-bt-address"):
            self.assertIn("ps5_is_pro", read(path), path)
        self.assertRegex(read("tools/ps5-report.sh"), r"13d\[ac\]", "ps5-report: the Pro is 13da and 13dc")
        self.assertIn("/sys/firmware/ps5/model", read("tools/ps5-report.sh"), "ps5-report: the kernel's answer first")

    def test_kernel_agrees(self):
        """One mapping of GPU IDs to models: the kernel's ps5_identity() and model.sh's fallback say the same."""
        body = read("kernel/patches/20-platform/ps5-identity.patch").split("ps5_model_from_gpu(u16 device)")[1]
        body = body.split("default:")[0]
        kernel = {}
        for ids, model in re.findall(r"((?:\+\s+case PS5_GPU_ID_\w+:\n)+)\+\s+return PS5_MODEL_(\w+);", body):
            kernel[model.lower()] = set(re.findall(r"_(13[0-9A-F]{2}):", ids))
        for name in ("original", "revised", "pro"):
            self.assertEqual({i.upper() for i in self.model_ids(name)}, kernel[name], name)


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
        files = ["README.md", "CHANGELOG.md"] + glob.glob(repo_file("docs/**/*.md"), recursive=True)
        for f in files:
            self.assertNotIn("\u2014", open(repo_file(f), encoding="utf-8").read(), f)


class ModuleOptions(unittest.TestCase):
    """Every option of our kernel code that the image, the scripts or the docs name has to exist, or setting it
    does nothing (removed switches were still in ps5-report and the notes, v3.3)."""
    def defined(self):
        out = set()
        series = re.findall(r"^([^#\s]+\.patch)", read("kernel/patches/series"), re.M)
        for p in [f"patches/{p}" for p in series]:
            for name in re.findall(r"^\+.*module_param(?:_named|_cb|_array)?\(\s*(\w+)", read(f"kernel/{p}"), re.M):
                out.add(name)
        return out

    def used(self):
        files = ["tools/ps5-report.sh", "README.md"] + \
            glob.glob(repo_file("image/features/*/files/**/*"), recursive=True) + glob.glob(repo_file("docs/*.md"))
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
                         if p not in have)
        self.assertEqual(missing, [])


if __name__ == "__main__":
    unittest.main()
