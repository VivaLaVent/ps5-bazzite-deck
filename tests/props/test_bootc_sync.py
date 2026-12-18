"""ps5-bootc-sync under any sequence of upgrades, rollbacks, pins, boot partition sizes and cut-off runs (#125)."""
import builtins, contextlib, errno, hashlib, io, json, os, shutil, sys, tempfile, unittest
from hypothesis import strategies as st
from hypothesis.stateful import RuleBasedStateMachine, invariant, precondition, rule

sys.path.insert(0, os.path.dirname(__file__))
from common import PROFILE, load_script

# MUTANT: a modified copy to check that these tests catch what they are meant to
sync = load_script("ps5_bootc_sync", os.environ.get("MUTANT", "image/features/updates/files/usr/bin/ps5-bootc-sync"))
CL = 4096  # FAT cluster
USER_OPT = "amdgpu.ps5_cu_unlock=3"


def h(n):
    return hashlib.sha256(str(n).encode()).hexdigest()


def blocks(n):
    return -(-n // CL) * CL


def enospc(path):
    return OSError(errno.ENOSPC, "No space left on device", path)


class PowerCut(BaseException):
    """Not an OSError: the script must not be able to catch it, as it can't catch a power cut."""


class Disk:
    """A boot partition of `cap` bytes, rounded to clusters as on FAT. `lie` is free space the partition reports
    but doesn't have; `cut` is the number of writes before the power goes."""

    def __init__(self, root, cap):
        self.root, self.cap, self.lie, self.cut = root, cap, 0, None

    def mine(self, p):
        return os.path.abspath(p).startswith(self.root + os.sep)

    def used(self, skip=None):
        n = 0
        for d, dirs, files in os.walk(self.root):
            n += CL * len(dirs)
            n += sum(blocks(os.path.getsize(os.path.join(d, f))) for f in files if os.path.join(d, f) != skip)
        return n

    def room(self, path):
        return self.cap - self.used(skip=os.path.abspath(path))

    def tick(self):
        if self.cut is not None:
            self.cut -= 1
            return self.cut < 0
        return False

    @contextlib.contextmanager
    def enforced(self):
        real_copy, real_open, real_mkdir = shutil.copyfile, builtins.open, os.mkdir
        disk = self

        def copyfile(src, dst, **kw):
            if not disk.mine(dst):
                return real_copy(src, dst, **kw)
            size, room = os.path.getsize(src), disk.room(dst)
            cut = disk.tick()
            if blocks(size) > room or cut:
                part = max(0, room // CL * CL) if not cut else size // 2
                with real_open(src, "rb") as f, real_open(dst, "wb") as g:
                    g.write(f.read(min(part, size)))
                raise PowerCut() if cut else enospc(dst)
            return real_copy(src, dst, **kw)

        class Capped(io.StringIO):
            def __init__(self, path, mode):
                super().__init__()
                self.path, self.mode = path, mode
                if disk.tick():
                    raise PowerCut()
                if disk.room(path) < CL:
                    raise enospc(path)
                real_open(path, mode).close()

            def __exit__(self, *exc):
                data = self.getvalue()
                fits = blocks(len(data.encode())) <= disk.room(self.path)
                with real_open(self.path, self.mode, encoding="utf-8", newline="\n") as f:
                    f.write(data if fits else "")
                if not fits and exc[0] is None:
                    raise enospc(self.path)

        def opener(path, mode="r", *a, **kw):
            if disk.mine(path) and ("w" in mode or "a" in mode) and "b" not in mode:
                return Capped(path, mode)
            return real_open(path, mode, *a, **kw)

        def mkdir(path, *a, **kw):
            if disk.mine(path):
                if disk.tick():
                    raise PowerCut()
                if disk.room(path) < CL:
                    raise enospc(path)
            return real_mkdir(path, *a, **kw)

        shutil.copyfile, sync.open, os.mkdir = copyfile, opener, mkdir
        sync.free_space = lambda esp: (disk.cap - disk.used() + disk.lie, CL)
        try:
            yield
        finally:
            shutil.copyfile, os.mkdir = real_copy, real_mkdir
            del sync.open


class Upgrades(RuleBasedStateMachine):
    def __init__(self):
        super().__init__()
        self.tmp = tempfile.mkdtemp()
        self.boot, self.esp = os.path.join(self.tmp, "boot"), os.path.join(self.tmp, "esp")
        os.makedirs(os.path.join(self.boot, "loader", "entries"))
        os.makedirs(self.esp)
        self.disk = Disk(self.esp, 120 * CL)
        self.order, self.pinned, self.sizes, self.n, self.user_opt, self.last = [], set(), {}, 0, False, None

    def teardown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    # ostree's side: the deployments and their boot entries
    def write_entries(self):
        d = os.path.join(self.boot, "loader", "entries")
        for f in os.listdir(d):
            os.remove(os.path.join(d, f))
        for i, n in enumerate(self.order):
            with open(os.path.join(d, f"ostree-{n}.conf"), "w") as f:
                f.write(f"title Bazzite {n}\nversion {len(self.order) - i}\n"
                        f"options root=UUID=r rw ostree=/ostree/boot.0/default/{h(n)}/0\n"
                        f"linux /ostree/default-{h(n)}/vmlinuz\ninitrd /ostree/default-{h(n)}/initramfs.img\n")

    @rule(kernel=st.integers(1, 12), initrd=st.integers(1, 30))
    def upgrade(self, kernel, initrd):
        self.n += 1
        n = self.n
        d = os.path.join(self.boot, "ostree", f"default-{h(n)}")
        os.makedirs(d)
        for name, word, size in (("vmlinuz", "kernel", kernel), ("initramfs.img", "initrd", initrd)):
            with open(os.path.join(d, name), "w") as f:
                f.write(f"{word}-{n}\n".ljust(size * CL - 100, "."))
        self.sizes[n] = blocks(kernel * CL - 100) + blocks(initrd * CL - 100)
        # ostree keeps the new default, the previous one and anything pinned
        self.order = [n] + [m for i, m in enumerate(self.order) if i == 0 or m in self.pinned]
        self.write_entries()

    @precondition(lambda self: len(self.order) > 1)
    @rule()
    def rollback(self):
        self.order[0], self.order[1] = self.order[1], self.order[0]
        self.write_entries()

    @precondition(lambda self: self.order)
    @rule(data=st.data())
    def pin(self, data):
        self.pinned.add(data.draw(st.sampled_from(self.order)))

    @precondition(lambda self: len(self.order) > 1)
    @rule(data=st.data())
    def undeploy(self, data):
        n = data.draw(st.sampled_from(self.order[1:]))
        self.order.remove(n)
        self.pinned.discard(n)
        self.write_entries()

    def slack(self):
        return (16 + 4 * (len(self.order) - 1)) * CL

    @rule(clusters=st.integers(8, 200))
    def resize(self, clusters):
        self.disk.cap = clusters * CL

    @precondition(lambda self: self.order)
    @rule()
    def resize_to_just_fit_the_default(self):
        self.disk.cap = self.sizes[self.order[0]] + self.root_files_size() + self.slack()

    @precondition(lambda self: self.order)
    @rule()
    def resize_to_just_fit_everything(self):
        self.disk.cap = sum(self.sizes[m] for m in self.order) + self.slack()

    @precondition(lambda self: os.path.exists(os.path.join(self.esp, "cmdline.txt")) and not self.user_opt)
    @rule()
    def user_option(self):
        p = os.path.join(self.esp, "cmdline.txt")
        if self.disk.room(p) >= CL:
            with open(p) as f:
                line = f.read().strip()
            with open(p, "w") as f:
                f.write(f"{line} {USER_OPT}\n")
            self.user_opt = True

    @precondition(lambda self: self.order)
    @rule(size=st.integers(1, 20))
    def debris(self, size):
        """What older versions, or a run killed half-way, leave behind."""
        junk = [os.path.join(self.esp, "initrd.img.new"), os.path.join(self.esp, "ostree", "." + h(self.n)[:12], "vmlinuz")]
        for p in junk:
            if self.disk.room(p) >= (size + 1) * CL:
                os.makedirs(os.path.dirname(p), exist_ok=True)
                with open(p, "w") as f:
                    f.write("junk".ljust(size * CL, "."))

    @precondition(lambda self: len(self.order) > 1 and os.path.exists(os.path.join(self.esp, sync.STATE)))
    @rule()
    def state_behind(self):
        """v3.4.5 and older wrote the state last: a run cut off after the kernel swap left it naming the previous one."""
        with open(os.path.join(self.esp, sync.STATE), "w") as f:
            f.write('{"default": "%s", "options": ""}\n' % h(self.order[1])[:12])

    @precondition(lambda self: self.order)
    @rule(lie=st.integers(0, 40), cut=st.none() | st.integers(0, 8))
    def run_sync(self, lie, cut):
        self.disk.lie, self.disk.cut = lie * CL, cut
        before, root_old = self.disk.cap, self.root_files_size()
        try:
            with self.disk.enforced(), contextlib.redirect_stdout(io.StringIO()):
                ret = sync.sync(self.boot, self.esp, False, sysroot=self.tmp)
        except PowerCut:
            return
        finally:
            self.disk.cut = None
        assert ret in (0, 1), ret
        self.last = ret
        default, others = self.order[0], self.order[1:]
        slack = self.slack() + self.disk.lie
        if ret == 0:
            assert self.owner("bzImage") == default, "a successful sync boots the default"
            assert not self.leftovers(), self.leftovers()
            # the state file is swapped in with the kernel: warm reboot (--is-current) trusts the partition by it
            with open(os.path.join(self.esp, sync.STATE)) as f:
                assert json.load(f)["default"] == h(default)[:12], "the state names what the root holds"
            ids = [h(m)[:12] for m in others]
            assert self.copies() == set(ids[:len(self.copies())]), f"newest copies first: {self.copies()} of {ids}"
        if self.sizes[default] + root_old + slack <= before:
            assert ret == 0, f"the default fits ({self.sizes[default]} + {root_old} + slack of {before}) but sync failed"
        if ret == 0 and self.sizes[default] + sum(self.sizes[m] for m in others) + slack <= before:
            assert self.copies() == {h(m)[:12] for m in others}, f"room for every copy: {self.copies()} {others}"

    # what the PS5 loader would boot
    def read(self, *p):
        with open(os.path.join(self.esp, *p)) as f:
            return f.read()

    def owner(self, *p):
        if not os.path.exists(os.path.join(self.esp, *p)):
            return None
        text = self.read(*p)
        if p[-1] == "cmdline.txt":
            hit = [n for n in range(1, self.n + 1) if f"/{h(n)}/" in text]
            return hit[0] if hit else "none"
        if not text.endswith("."):
            return "torn"
        word = text.split("\n", 1)[0].split("-")
        return int(word[1]) if len(word) == 2 and word[1].isdigit() else "torn"

    def root_files_size(self):
        return sum(blocks(os.path.getsize(os.path.join(self.esp, f)))
                   for f in ("bzImage", "initrd.img") if os.path.exists(os.path.join(self.esp, f)))

    def copies(self):
        d = os.path.join(self.esp, "ostree")
        return {x for x in os.listdir(d) if not x.startswith(".")} if os.path.isdir(d) else set()

    def leftovers(self):
        out = []
        for d, dirs, files in os.walk(self.esp):
            out += [os.path.join(d, x) for x in files if x.endswith(".new")]
            out += [os.path.join(d, x) for x in dirs if x.startswith(".")]
        return out

    @invariant()
    def never_a_mixed_set(self):
        """#125: the loader never finds a kernel, initrd and cmdline.txt from different deployments, or a torn one."""
        root = [self.owner(f) for f in ("bzImage", "initrd.img", "cmdline.txt")]
        if root[0] is not None or root[1] is not None:
            assert root[0] == root[1] == root[2] and root[0] not in ("torn", "none"), f"boot partition root: {root}"
        for c in self.copies():
            got = [self.owner("ostree", c, f) for f in ("vmlinuz", "initramfs.img", "cmdline.txt")]
            assert got[0] == got[1] == got[2] and got[0] not in (None, "torn", "none"), f"ostree/{c}: {got}"
            assert h(got[0])[:12] == c, f"ostree/{c} holds deployment {got[0]}"

    @invariant()
    def user_option_never_lost(self):
        if self.user_opt:
            assert USER_OPT in self.read("cmdline.txt"), "the user's kernel option was dropped"


TestUpgrades = Upgrades.TestCase
TestUpgrades.settings = PROFILE


class Scenarios(unittest.TestCase):
    """Sequences too specific for the random walk to find often."""

    def walk(self, steps):
        m = Upgrades()
        try:
            for name, kw in steps:
                getattr(m, name)(**kw)
                m.never_a_mixed_set()
                m.user_option_never_lost()
            return m
        finally:
            m.teardown()

    def test_jerkiz_125(self):
        """#125: 3.4.4, 3.4.3 and v2.13 pinned, sets of ~122 MB on a 501 MB partition, then an upgrade to 3.4.5."""
        steps = [("resize", {"clusters": 200})]
        for _ in range(3):
            steps += [("upgrade", {"kernel": 4, "initrd": 26}), ("run_sync", {"lie": 0, "cut": None})]
            steps += [("pin", {"data": _Fixed(-1)})]
        steps += [("resize", {"clusters": 123}), ("upgrade", {"kernel": 4, "initrd": 26}),
                  ("run_sync", {"lie": 0, "cut": None})]
        m = self.walk(steps)
        self.assertEqual(m.last, 0)

    def test_pinned_copy_gives_way_to_the_default(self):
        steps = [("resize", {"clusters": 200}), ("upgrade", {"kernel": 2, "initrd": 20}),
                 ("run_sync", {"lie": 0, "cut": None}), ("pin", {"data": _Fixed(0)}),
                 ("upgrade", {"kernel": 2, "initrd": 20}), ("run_sync", {"lie": 0, "cut": None}),
                 ("upgrade", {"kernel": 2, "initrd": 20}), ("resize_to_just_fit_the_default", {}),
                 ("run_sync", {"lie": 0, "cut": None})]
        self.assertEqual(self.walk(steps).last, 0)

    def test_wrong_free_space(self):
        """The partition reporting far more room than it has: rollback copies still give way to the default, and
        ROLLBACK.txt still gets written, at every size where the default fits."""
        for clusters in range(70, 150):
            m = Upgrades()
            try:
                m.resize(clusters=400)
                for k, i in ((2, 20), (2, 18), (2, 16)):
                    m.upgrade(kernel=k, initrd=i)
                    m.run_sync(lie=0, cut=None)
                    m.pin(data=_Fixed(0))
                m.upgrade(kernel=2, initrd=14)
                root = m.root_files_size()
                m.resize(clusters=clusters)
                m.run_sync(lie=1000, cut=None)
                m.never_a_mixed_set()
                if m.sizes[m.order[0]] + root + 16 * CL <= clusters * CL:
                    self.assertEqual(m.last, 0, f"{clusters} clusters")
                    self.assertTrue(os.path.exists(os.path.join(m.esp, "ROLLBACK.txt")))
            finally:
                m.teardown()

    def test_kargs_change_keeps_a_rollback(self):
        """A deployment with the same kernel and initrd and other options (rpm-ostree kargs, an update that
        changed neither) still gets its rollback copy, with its own options (lost in a v3.4.6 draft)."""
        t = tempfile.mkdtemp()
        try:
            boot, esp = os.path.join(t, "boot"), os.path.join(t, "esp")
            k = os.path.join(boot, f"ostree/default-{h('k')}")
            os.makedirs(os.path.join(boot, "loader/entries"))
            os.makedirs(k)
            os.makedirs(esp)
            open(os.path.join(k, "vmlinuz"), "w").write("kernel")
            open(os.path.join(k, "initramfs.img"), "w").write("initrd")

            def deploy(entries):
                d = os.path.join(boot, "loader/entries")
                for f in os.listdir(d):
                    os.remove(os.path.join(d, f))
                for i, (n, opts) in enumerate(entries):
                    open(os.path.join(d, f"ostree-{n}.conf"), "w").write(
                        f"title {n}\nversion {len(entries) - i}\noptions ostree=/ostree/boot.0/default/{h('k')}/{n} {opts}\n"
                        f"linux /ostree/default-{h('k')}/vmlinuz\ninitrd /ostree/default-{h('k')}/initramfs.img\n")
                with contextlib.redirect_stdout(io.StringIO()):
                    self.assertEqual(sync.sync(boot, esp, False, sysroot=t), 0)

            deploy([("a", "quiet")])
            deploy([("b", "quiet bad=1"), ("a", "quiet")])
            copy = os.path.join(esp, "ostree", h("k")[:12])
            self.assertEqual(open(os.path.join(copy, "cmdline.txt")).read().split(), [f"ostree=/ostree/boot.0/default/{h('k')}/a", "quiet"])
            self.assertIn("Previous: a", open(os.path.join(esp, "ROLLBACK.txt")).read())
            self.assertIn("bad=1", open(os.path.join(esp, "cmdline.txt")).read())
        finally:
            shutil.rmtree(t)


class _Fixed:
    """Stands in for hypothesis' data.draw: always the item at this index."""

    def __init__(self, i):
        self.i = i

    def draw(self, strategy):
        return strategy.elements[self.i] if hasattr(strategy, "elements") else strategy.wrapped_strategy.elements[self.i]

if __name__ == "__main__":
    unittest.main()
