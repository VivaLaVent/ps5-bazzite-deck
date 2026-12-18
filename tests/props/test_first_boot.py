"""ps5-first-boot on any install's history: 2 GB VRAM once (v3.4.4), a size the user chose since is kept, the Pro's
old 80 °C limit removed once (v3.4.1), and a second run changes nothing."""
import os, re, shutil, subprocess, sys, tempfile, unittest
from hypothesis import example, given, strategies as st

sys.path.insert(0, os.path.dirname(__file__))
from common import PROFILE, repo_file

SCRIPT = os.environ.get("MUTANT", repo_file("image/features/install/files/usr/bin/ps5-first-boot"))
LIB = repo_file("image/features/base/files/usr/libexec/ps5")
TWO_GB = "0x80000000"
LIMIT = "ps5_gpufreq.temp_limit=80"


def snapshot(root):
    out = {}
    for d, _, files in os.walk(root):
        for f in files:
            p = os.path.join(d, f)
            out[os.path.relpath(p, root)] = open(p, "rb").read()
    return out


class FirstBoot(unittest.TestCase):
    @PROFILE
    @given(vram=st.none() | st.sampled_from(["0x40000000\n", TWO_GB + "\n", "0x20000000\n", "0x180000000\n", "0x40000000", "junk\n"]),
           markers=st.sets(st.sampled_from(["vram-1g", "vram-2g", "pro-limit-85"])),
           esp=st.sampled_from(["efi", "boot/efi", None]), gpu=st.sampled_from(["0x13da", "0x13dc", "0x13fb", "0x13db", None]),
           opts=st.lists(st.sampled_from(["quiet", LIMIT, "ps5_gpufreq.temp_limit=75", "amdgpu.ps5_cu_unlock=3", "rootwait"]),
                         max_size=4), second=st.sampled_from(["", f"# {LIMIT}\n"]))
    # the cases each rule is about, so they are always among the examples
    @example(vram=None, markers=set(), esp="efi", gpu="0x13fb", opts=[LIMIT], second="")
    @example(vram=None, markers=set(), esp="boot/efi", gpu="0x13dc", opts=["quiet", LIMIT, "rootwait"], second="")
    @example(vram="0x20000000\n", markers={"vram-1g"}, esp="efi", gpu=None, opts=[], second="")
    @example(vram="0x40000000\n", markers={"vram-1g"}, esp="efi", gpu=None, opts=[], second="")
    def test_first_boot(self, vram, markers, esp, gpu, opts, second):
        r = tempfile.mkdtemp()
        try:
            state = os.path.join(r, "var/lib/ps5-bazzite-deck")
            os.makedirs(state)
            for m in markers:
                open(os.path.join(state, m), "w").close()
            if esp:
                os.makedirs(os.path.join(r, esp))
                open(os.path.join(r, esp, "cmdline.txt"), "w").write(" ".join(opts) + "\n" + second)
                if vram is not None:
                    open(os.path.join(r, esp, "vram.txt"), "w").write(vram)
            if gpu:
                os.makedirs(os.path.join(r, "sys/bus/pci/devices/0000:20:00.0"))
                open(os.path.join(r, "sys/bus/pci/devices/0000:20:00.0/device"), "w").write(gpu + "\n")
            before = snapshot(r)
            run = lambda: subprocess.run(["bash", SCRIPT], env={**os.environ, "PS5_ROOT": r, "PS5_LIB": LIB}, capture_output=True, timeout=30)
            self.assertEqual(run().returncode, 0)
            after = snapshot(r)
            self.assertEqual(run().returncode, 0)
            self.assertEqual(snapshot(r), after, "a second run changes nothing")
            if not esp:
                self.assertEqual({k: v for k, v in after.items()}, before, "no boot partition: nothing to do")
                return
            new_vram = after.get(f"{esp}/vram.txt", b"").decode().strip()
            old = (vram or "").strip()
            self.assertIn("var/lib/ps5-bazzite-deck/vram-2g", after)
            if "vram-2g" in markers or ("vram-1g" in markers and old != "0x40000000"):
                self.assertEqual(after.get(f"{esp}/vram.txt"), before.get(f"{esp}/vram.txt"), "the user's size is kept")
            else:
                self.assertEqual(new_vram, TWO_GB, "2 GB: 1 GB froze games (v3.4.4)")
            line, rest = after[f"{esp}/cmdline.txt"].decode().split("\n", 1)
            self.assertEqual(rest, second, "only the first line is the command line")
            pro = gpu in ("0x13da", "0x13dc")
            if pro and "pro-limit-85" not in markers:
                # the one this script once added; a second copy is the user's own
                want = list(opts)
                if LIMIT in want:
                    want.remove(LIMIT)
                self.assertEqual(line.split(), want, "the 80 °C limit goes, nothing else")
            else:
                self.assertEqual(line, " ".join(opts))
        finally:
            shutil.rmtree(r)


class DiskImage(unittest.TestCase):
    def test_disk_image_vram_matches_first_boot(self):
        """v3.4.3 (#105): the disk image wrote 6 GB while first boot set the default, for the second start only."""
        img = open(repo_file("image/disk/finish-disk-image.sh")).read()
        fb = open(repo_file("image/features/install/files/usr/bin/ps5-first-boot")).read()
        written = re.findall(r"echo (0x[0-9a-f]+) > \"\$M/esp/vram.txt\"", img)
        self.assertEqual(written, re.findall(r"echo (0x[0-9a-f]+) > \"\$E/vram.txt\"", fb))


if __name__ == "__main__":
    unittest.main()
