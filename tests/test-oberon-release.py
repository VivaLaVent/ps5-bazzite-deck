#!/usr/bin/env python3
"""Offline release integration tests. No actual sysfs, firmware or boot writes."""
import contextlib
import importlib.machinery
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
FEATURES = ROOT / 'image/features'


class ImageRoot:
    """The image's / as build.sh lays the feature folders over it: a file resolves to its feature's copy."""
    def __init__(self, rel=''):
        self.rel = rel

    def __truediv__(self, part):
        rel = f'{self.rel}/{part}'.strip('/')
        hits = [p for p in FEATURES.glob(f'*/files/{rel}') if p.is_file()]
        return hits[0] if len(hits) == 1 else ImageRoot(rel)


IMAGE = ImageRoot()
BIN = IMAGE / 'usr/bin'
POLICY_PATH = IMAGE / 'usr/share/ps5-bazzite-deck/retired-kargs.json'


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


settings = load('settings', IMAGE/'usr/libexec/ps5/oberon-power-settings')
sync = load('sync', BIN/'ps5-bootc-sync')
# Restore's upstream entry point is unconditional; load its functions only.
restore = {}
exec(compile((BIN/'ps5-kargs-restore').read_text().replace('sys.exit(main())', ''),
             'ps5-kargs-restore', 'exec'), restore)
policy = json.loads(POLICY_PATH.read_text())


class Migration(unittest.TestCase):
    def test_duplicates_and_retired_keys(self):
        args = 'root=UUID=x idle=halt idle=halt console=tty0 idle=poll mp1.oberon_c17_auto_policy=1 mp1.oberon_c17_auto_policy=0 ttm.pages_limit=123 cpufreq.default_governor=performance mp1.oberon_graphics_max_mw=150000'
        actual = sync.merge_cmdline(args, '', args, policy).split()
        self.assertEqual(actual, ['root=UUID=x','console=tty0','idle=poll','ttm.pages_limit=123','cpufreq.default_governor=performance','mp1.oberon_graphics_max_mw=150000'])
        self.assertEqual(restore['migration_flags'](args.split(),policy).count('--delete-if-present=idle=halt'),2)
        self.assertEqual(sync.merge_cmdline(' '.join(actual),' '.join(actual),' '.join(actual),policy),' '.join(actual))

    def test_retired_power_arguments(self):
        args = ('quiet mp1.oberon_adaptive_power=1 mp1.oberon_boost_target_c=80 '
                'amdgpu.ps5_gfx_coarse_trial=10 mp1.oberon_graphics_max_mw=173000')
        self.assertEqual(sync.merge_cmdline(args, '', args, policy),
                         'quiet mp1.oberon_graphics_max_mw=173000')
        self.assertEqual(sync.merge_cmdline('quiet hdmi.vrr_after_link=0 hdmi.flava3_hdcp=2', '',
                                          'quiet', policy),
                         'quiet hdmi.flava3_hdcp=2')

    def test_usb_only_retired(self):
        self.assertEqual(sync.merge_cmdline('quiet idle=halt custom=1 idle=halt','quiet','quiet',policy),'quiet custom=1')

    def test_older_rollback_retains_original(self):
        self.assertEqual(sync.merge_cmdline('quiet','quiet','quiet idle=halt'),'quiet idle=halt')
        with tempfile.TemporaryDirectory() as d:
            entry={'options':'ostree=/ostree/boot.1/default/abc/0'}
            self.assertEqual(sync.target_policy(d,entry),{})
            p=Path(d)/'ostree/boot.1/default/abc/0/usr/share/ps5-bazzite-deck/retired-kargs.json'
            p.parent.mkdir(parents=True)
            p.write_text(json.dumps(policy))
            self.assertEqual(sync.target_policy(d,entry),policy)
            self.assertEqual(sync.target_policy(d,{'options':'ostree=/ostree/boot.0/default/old/0'}),{})

    def test_actual_sync_preserves_old_rollback(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d); boot=p/'boot'; esp=p/'esp'; sysroot=p/'sysroot'
            entries=boot/'loader/entries'; entries.mkdir(parents=True); esp.mkdir()
            for label,version,h in [('old',1,'a'*64),('new',2,'b'*64)]:
                k=boot/f'ostree/ps5-{h}'; k.mkdir(parents=True)
                (k/'vmlinuz').write_text(label+'-kernel'); (k/'initramfs.img').write_text(label+'-initrd')
                alias=f'ostree=/ostree/boot.1/default/{h}/0'
                (entries/f'{label}.conf').write_text(f'title {label}\nversion {version}\nlinux /ostree/ps5-{h}/vmlinuz\ninitrd /ostree/ps5-{h}/initramfs.img\noptions {alias} quiet idle=halt idle=halt\n')
            pp=sysroot/f'ostree/boot.1/default/{"b"*64}/0/usr/share/ps5-bazzite-deck/retired-kargs.json'
            pp.parent.mkdir(parents=True); pp.write_text(json.dumps(policy))
            (esp/'cmdline.txt').write_text('idle=halt custom=1\n')
            with patch.object(sync.os,'sync'),contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(sync.sync(str(boot),str(esp),False,sysroot=str(sysroot)),0)
            self.assertNotIn('idle=halt',(esp/'cmdline.txt').read_text().split())
            self.assertIn('custom=1',(esp/'cmdline.txt').read_text().split())
            self.assertTrue(sync.is_current(str(boot),str(esp),str(sysroot)))
            self.assertEqual((esp/'ostree'/('a'*12)/'cmdline.txt').read_text().split().count('idle=halt'),2)

    def test_migrate_and_restore_missing(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d); (p/'kargs').mkdir(); (p/'kargs'/'10.toml').write_text('kargs = ["quiet", "idle=halt", "console=tty0"]\n')
            (p/'cmdline').write_text('quiet idle=halt idle=halt custom=1\n')
            pp=p/'usr/share/ps5-bazzite-deck/retired-kargs.json'; pp.parent.mkdir(parents=True); pp.write_text(json.dumps(policy))
            args=['ps5-kargs-restore','--image','test','--cmdline',str(p/'cmdline'),'--kargs-dir',str(p/'kargs'),'--state',str(p/'state'),'--policy-root',str(p)]
            with patch('sys.argv',args),patch('subprocess.run',return_value=subprocess.CompletedProcess([],0)) as run,contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(restore['main'](),0)
                run.assert_called_once_with(['rpm-ostree','kargs','--delete-if-present=idle=halt','--delete-if-present=idle=halt','--append-if-missing=console=tty0'])
            self.assertEqual(json.loads((p/'state').read_text())['cmdline'],['quiet','custom=1','console=tty0'])

    def test_default_kargs_readback(self):
        # The running cmdline may already have been fixed on the USB, while the
        # default deployment still has retired tokens. Migrate that default.
        with tempfile.TemporaryDirectory() as d:
            p=Path(d); (p/'kargs').mkdir(); (p/'kargs'/'10.toml').write_text('kargs = ["quiet"]\n'); (p/'cmdline').write_text('quiet\n')
            pp=p/'usr/share/ps5-bazzite-deck/retired-kargs.json'; pp.parent.mkdir(parents=True); pp.write_text(json.dumps(policy))
            args=['ps5-kargs-restore','--cmdline',str(p/'cmdline'),'--kargs-dir',str(p/'kargs'),'--state',str(p/'state'),'--policy-root',str(p)]
            status=json.dumps({'deployments':[{'checksum':'new','booted':True}]})
            def result(stdout=''):
                return subprocess.CompletedProcess([],0,stdout=stdout)
            for post,expected in [('quiet',0),('quiet idle=halt',1)]:
                (p/'state').unlink(missing_ok=True)
                with patch('sys.argv',args),patch('subprocess.run',side_effect=[result(status),result(status),result('quiet idle=halt idle=halt'),result(),result(post)]) as run,contextlib.redirect_stdout(io.StringIO()):
                    self.assertEqual(restore['main'](),expected)
                    self.assertEqual(run.call_args_list[3].args[0],['rpm-ostree','kargs','--delete-if-present=idle=halt','--delete-if-present=idle=halt'])
                self.assertEqual((p/'state').exists(),expected==0)

    def test_pending_rollback_not_modified(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d); (p/'kargs').mkdir(); (p/'kargs'/'10.toml').write_text('kargs = ["quiet"]\n'); (p/'cmdline').write_text('idle=halt\n')
            pp=p/'usr/share/ps5-bazzite-deck/retired-kargs.json'; pp.parent.mkdir(parents=True); pp.write_text(json.dumps(policy))
            args=['ps5-kargs-restore','--cmdline',str(p/'cmdline'),'--kargs-dir',str(p/'kargs'),'--state',str(p/'state'),'--policy-root',str(p)]
            status=json.dumps({'deployments':[{'checksum':'old','booted':False},{'checksum':'new','booted':True}]})
            with patch('sys.argv',args),patch('subprocess.run',return_value=subprocess.CompletedProcess([],0,stdout=status)) as run,contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(restore['main'](),0)
                self.assertTrue(all(call.args[0][1:] == ['status','--json'] for call in run.call_args_list))
            self.assertFalse((p/'state').exists())


class Governor(unittest.TestCase):
    @contextlib.contextmanager
    def fake(self, governor='schedutil', cmdline='', saved=False,
             cpu_governors='oberon schedutil performance',
             gpu_governors='simple_ondemand performance'):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d); done=p/'done'; conf=p/'saved'; cl=p/'cmdline'
            if saved: conf.touch()
            cl.write_text(cmdline)
            def read(path):
                values = {
                    settings.POL/'scaling_governor': governor,
                    settings.POL/'scaling_available_governors': cpu_governors,
                    settings.GPU/'available_governors': gpu_governors,
                    cl: cmdline,
                }
                if path not in values:
                    raise AssertionError(f'Unexpected read in governor fixture: {path}')
                return values[path]
            with patch.object(settings,'BOOT_DONE',done),patch.object(settings,'SAVED',conf),patch.object(settings,'CMDLINE',cl),patch.object(settings,'read',side_effect=read),patch.object(settings,'wait_ready') as ready,patch.object(settings,'set_mode') as mode,patch.object(settings,'restore',return_value=saved) as saved_restore,contextlib.redirect_stdout(io.StringIO()):
                yield ready,mode,saved_restore

    def test_automatic_only_once(self):
        with self.fake() as (ready,mode,saved):
            settings.boot_default(); settings.boot_default()
            mode.assert_called_once_with('universal'); ready.assert_called_once(); saved.assert_called_once()

    def test_unavailable_default_governor_retains_existing(self):
        for caps in ({'cpu_governors': 'schedutil performance'},
                     {'gpu_governors': 'performance'}):
            with self.subTest(caps=caps), self.fake(**caps) as (ready,mode,saved):
                settings.boot_default(); settings.boot_default()
                ready.assert_called_once(); mode.assert_not_called(); saved.assert_called_once()
                self.assertTrue(settings.BOOT_DONE.exists())

    def test_existing_conventional_governor(self):
        with self.fake(governor='performance') as (_,mode,saved):
            settings.boot_default(); mode.assert_not_called(); saved.assert_called_once()

    def test_explicit_boot_governor(self):
        with self.fake(cmdline='cpufreq.default_governor=schedutil') as (ready,mode,saved):
            settings.boot_default(); ready.assert_not_called(); mode.assert_not_called(); saved.assert_called_once()

    def test_retired_oberon_boot_argument(self):
        with self.fake(cmdline='cpufreq.default_governor=oberon') as (_,mode,saved):
            settings.boot_default(); mode.assert_called_once_with('universal'); saved.assert_called_once()

    def test_saved_precedence(self):
        with self.fake(saved=True) as (ready,mode,saved):
            settings.boot_default(); saved.assert_called_once(); ready.assert_not_called(); mode.assert_not_called()

    def test_failed_readiness_can_retry(self):
        with self.fake() as (ready,mode,saved):
            ready.side_effect=[RuntimeError('not ready'),None]
            with self.assertRaises(RuntimeError): settings.boot_default()
            self.assertFalse(settings.BOOT_DONE.exists())
            settings.boot_default(); settings.boot_default()
            self.assertEqual(ready.call_count,2); mode.assert_called_once_with('universal')

    def test_unsupported_backend_does_not_write(self):
        with patch.object(settings,'supported',return_value=False),patch.object(settings,'write') as write,contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(settings.main(['mode','universal']),1); write.assert_not_called()

    def test_faulted_read_only_diagnostics(self):
        with patch.object(settings,'supported',return_value=False),patch.object(settings,'status') as status,patch.object(settings,'write') as write:
            self.assertEqual(settings.main(['status']),0)
            status.assert_called_once(); write.assert_not_called()
        with patch.object(settings,'state',return_value={'faulted':'1'}),patch.object(settings,'supported',return_value=False),patch.object(settings.time,'sleep') as sleep:
            with self.assertRaisesRegex(RuntimeError,'faulted'):
                settings.wait_ready()
            sleep.assert_not_called()

    def test_explicit_on_preserves_governor(self):
        for governor in ('oberon','performance','schedutil'):
            with self.subTest(governor=governor),patch.object(settings,'state',return_value={'owner':'host','faulted':'0','suspended':'0'}),patch.object(settings,'read',side_effect=lambda path: governor if path == settings.POL/'scaling_governor' else '1'),patch.object(settings,'write') as write,patch.object(settings,'tuned_isolate') as isolate,contextlib.redirect_stdout(io.StringIO()):
                settings.enable_boost()
                if governor == 'oberon':
                    write.assert_called_once_with(settings.CPU/'boost','1'); isolate.assert_called_once()
                else:
                    write.assert_not_called(); isolate.assert_not_called()
        with patch.object(settings,'state',return_value={'owner':'unknown','faulted':'1'}),patch.object(settings,'write') as write:
            with self.assertRaises(RuntimeError): settings.enable_boost()
            write.assert_not_called()

    def test_readiness_requires_capability(self):
        with patch.object(settings,'supported',return_value=False),patch.object(settings,'state',return_value={'owner':'host','faulted':'0','suspended':'0'}),patch.object(settings.time,'sleep') as sleep:
            with self.assertRaisesRegex(RuntimeError,'not ready'):
                settings.wait_ready()
            self.assertEqual(sleep.call_count,30)

    def test_power_limit_from_kernel(self):
        with patch.object(settings,'read',return_value='173000'):
            self.assertEqual(settings.power_limit_mw(),173000)
        with patch.object(settings,'read',return_value='225000'):
            self.assertEqual(settings.power_limit_mw(),225000)
        with patch.object(settings,'read',return_value=None),patch.object(settings,'power_tuning_supported',return_value=True):
            self.assertEqual(settings.power_limit_mw(),225000)
        with patch.object(settings,'read',return_value='invalid'):
            self.assertEqual(settings.power_limit_mw(),173000)

    def test_reported_stock_ceiling_blocks_above_stock(self):
        with patch.object(settings,'power_tuning_supported',return_value=True),patch.object(settings,'power_limit_mw',return_value=173000),patch.object(settings.Path,'exists',return_value=True),patch.object(settings,'write') as write:
            with self.assertRaisesRegex(RuntimeError,'173 W'):
                settings.set_graphics_allowance('200')
            write.assert_not_called()
        with patch.object(settings,'power_tuning_supported',return_value=True),patch.object(settings,'power_limit_mw',return_value=173000),patch.object(settings.Path,'exists',return_value=True),patch.object(settings,'read',return_value='173000'),patch.object(settings,'write') as write,contextlib.redirect_stdout(io.StringIO()):
            settings.set_graphics_allowance('173')
            write.assert_called_once_with(settings.PARAM/'oberon_graphics_max_mw','173000')

    def test_qualified_ceiling_accepts_explicit_extended_requests(self):
        for watts in ('173', '200', '225'):
            with self.subTest(watts=watts),patch.object(settings,'power_tuning_supported',return_value=True),patch.object(settings,'power_limit_mw',return_value=225000),patch.object(settings.Path,'exists',return_value=True),patch.object(settings,'read',return_value=str(int(watts)*1000)),patch.object(settings,'write') as write,contextlib.redirect_stdout(io.StringIO()):
                settings.set_graphics_allowance(watts)
                write.assert_called_once_with(settings.PARAM/'oberon_graphics_max_mw',str(int(watts)*1000))
        with patch.object(settings,'power_tuning_supported',return_value=True),patch.object(settings,'power_limit_mw',return_value=225000),patch.object(settings.Path,'exists',return_value=True),patch.object(settings,'write') as write:
            with self.assertRaisesRegex(RuntimeError,'225 W'):
                settings.set_graphics_allowance('226')
            write.assert_not_called()
        with patch.object(settings,'power_tuning_supported',return_value=False),patch.object(settings.Path,'exists',return_value=True),patch.object(settings,'write') as write:
            with self.assertRaises(RuntimeError):
                settings.set_graphics_allowance('225')
            write.assert_not_called()

    def test_boot_unit_and_doc_conventions(self):
        unit=(IMAGE/'etc/systemd/system/ps5-perf.service').read_text()
        self.assertIn('After=systemd-modules-load.service sys-kernel-debug.mount',unit)
        self.assertIn('ExecStart=/usr/bin/ps5-perf boot',unit)
        self.assertNotIn(chr(0x2014),(ROOT/'docs/oberon-power-management.md').read_text())

    def test_shell_boot_dispatch(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d); cap=p/'supported'; exe=p/'backend'; conf=p/'conf'; script=p/'perf'
            exe.write_text('#!/bin/sh\nprintf "backend: %s\\n" "$*"\n'); exe.chmod(0o755)
            dev=p/'root/sys/bus/pci/devices/0000:20:00.0/device'; dev.parent.mkdir(parents=True)
            def gpu(device):dev.write_text(f'0x{device}\n')
            gpu('13fb')
            src=(BIN/'ps5-perf').read_text().replace('/sys/module/mp1/parameters/oberon_supported',str(cap)).replace('/usr/libexec/ps5/oberon-power-settings',str(exe)).replace('/etc/ps5-bazzite-deck/perf.conf',str(conf)).replace('/sys/',str(p)+'/fake-sys/')
            script.write_text(src); script.chmod(0o755); env=dict(os.environ,PATH=str(p)+':'+os.environ['PATH'],PS5_LIB=str(FEATURES/'base/files/usr/libexec/ps5'),PS5_ROOT=str(p/'root'))
            (p/'sudo').write_text('#!/bin/sh\nexec "$@"\n'); (p/'sudo').chmod(0o755)
            def run(arg):return subprocess.run(['sh',str(script),arg],capture_output=True,text=True,env=env,check=True).stdout
            cap.write_text('Y\n'); conf.write_text('ENABLED=1\nCPU_BOOST=1\nPRO_BOOST=0\n')
            self.assertIn('backend: boot-default',run('boot'))
            self.assertNotIn('backend:',run('apply'))
            self.assertIn('backend: status',run('status'))
            self.assertIn('backend: enable-boost',run('on'))
            self.assertIn('ENABLED=1',conf.read_text())
            conf.write_text('ENABLED=0\nCPU_BOOST=1\nPRO_BOOST=0\n'); self.assertNotIn('backend:',run('boot'))
            conf.write_text('ENABLED=1\nCPU_BOOST=0\nPRO_BOOST=0\n'); self.assertNotIn('backend:',run('boot'))
            conf.write_text('ENABLED=1\nCPU_BOOST=1\nPRO_BOOST=0\n'); cap.write_text('N\n'); self.assertIn('backend: boot-default',run('boot')); self.assertIn('backend: status',run('status')); self.assertNotIn('backend:',run('apply'))
            cap.unlink(); self.assertNotIn('backend:',run('boot')); self.assertNotIn('backend:',run('status'))
            cap.write_text('N\n'); gpu('9999'); self.assertNotIn('backend:',run('boot'))
            for device in ('13fb','13fc','13db'):
                gpu(device)
                for capability in ('Y','N'):
                    cap.write_text(capability+'\n')
                    self.assertIn('backend: boot-default',run('boot'))
                    self.assertIn('backend: status',run('status'))
            cap.write_text('Y\n'); gpu('13da'); self.assertNotIn('backend:',run('boot'))
            gpu('13dc'); self.assertNotIn('backend:',run('boot'))


class PowerPersistence(unittest.TestCase):
    @contextlib.contextmanager
    def fake(self, watts=200000, ceiling=225000, qualified=True):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            param, cpu, gpu = (root / name for name in ('param', 'cpu', 'gpu'))
            pol = cpu / 'policy0'
            for path in (param, pol, gpu):
                path.mkdir(parents=True)
            for path, value in (
                (param / 'oberon_supported', 'Y'),
                (param / 'oberon_power_tuning_supported', 'Y' if qualified else 'N'),
                (param / 'oberon_graphics_limit_mw', str(ceiling)),
                (param / 'oberon_graphics_max_mw', str(watts)),
                (pol / 'scaling_governor', 'oberon'),
                (pol / 'scaling_available_governors', 'oberon schedutil performance'),
                (gpu / 'governor', 'simple_ondemand'),
                (gpu / 'available_governors', 'simple_ondemand performance'),
                (cpu / 'boost', '1'),
                (root / 'cmdline', ''),
            ):
                path.write_text(value + '\n')
            with patch.multiple(settings, PARAM=param, CPU=cpu, POL=pol, GPU=gpu,
                                SAVED=root/'config'/'power.json', BOOT_DONE=root/'done',
                                CMDLINE=root/'cmdline'), \
                 patch.object(settings, 'state', return_value={'owner':'host','faulted':'0','suspended':'0'}), \
                 patch.object(settings, 'wait_ready'), patch.object(settings, 'set_mode') as mode, \
                 contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                yield param, mode

    def test_save_restore(self):
        for watts in (60000, 173000, 200001, 225000):
            with self.subTest(watts=watts), self.fake(watts=watts) as (param, mode):
                settings.save()
                expected = {'mode':'universal','watts_mw':watts,'adaptive':'N','target':85}
                self.assertEqual(json.loads(settings.SAVED.read_text()), expected)
                (param/'oberon_graphics_max_mw').write_text('173000')
                settings.boot_default()
                settings.boot_default()
                self.assertEqual((param/'oberon_graphics_max_mw').read_text().strip(), str(watts))
                mode.assert_called_once_with('universal')

    def test_legacy_and_unknown_fields_preserve_mode(self):
        with self.fake() as (param, mode):
            settings.SAVED.parent.mkdir()
            raw = json.dumps({'mode':'host-balanced','watts_mw':173000,
                              'adaptive':'Y','target':80,'future':{'ignored':True}})
            settings.SAVED.write_text(raw)
            settings.boot_default()
            self.assertEqual(settings.SAVED.read_text(), raw)
            self.assertEqual((param/'oberon_graphics_max_mw').read_text().strip(), '173000')
            mode.assert_called_once_with('host-balanced')

    def test_bad_wattage_preserves_valid_mode(self):
        for watts in (225001, '173000', True, None):
            with self.subTest(watts=watts), self.fake() as (param, mode):
                settings.SAVED.parent.mkdir()
                raw = json.dumps({'mode':'host-balanced','watts_mw':watts})
                settings.SAVED.write_text(raw)
                settings.boot_default()
                self.assertEqual(settings.SAVED.read_text(), raw)
                self.assertEqual((param/'oberon_graphics_max_mw').read_text().strip(), '200000')
                mode.assert_called_once_with('host-balanced')

    def test_bad_mode_preserves_valid_wattage(self):
        with self.fake() as (param, mode), patch.object(settings, 'tuned_isolate'):
            settings.SAVED.parent.mkdir()
            raw = json.dumps({'mode':'not-a-mode','watts_mw':173000})
            settings.SAVED.write_text(raw)
            settings.boot_default()
            self.assertEqual(settings.SAVED.read_text(), raw)
            self.assertEqual((param/'oberon_graphics_max_mw').read_text().strip(), '173000')
            mode.assert_not_called()

    def test_malformed_profile_is_not_deleted(self):
        with self.fake() as (param, mode), patch.object(settings, 'tuned_isolate'):
            settings.SAVED.parent.mkdir()
            settings.SAVED.write_text('{')
            settings.boot_default()
            self.assertEqual(settings.SAVED.read_text(), '{')
            self.assertEqual((param/'oberon_graphics_max_mw').read_text().strip(), '200000')
            mode.assert_not_called()

    def test_unavailable_capability_preserves_profile(self):
        with self.fake() as (param, mode):
            settings.SAVED.parent.mkdir()
            data = json.dumps({'mode':'universal','watts_mw':173000})
            settings.SAVED.write_text(data)
            (param/'oberon_supported').write_text('N')
            with self.assertRaises(RuntimeError):
                settings.boot_default()
            self.assertEqual(settings.SAVED.read_text(), data)
            self.assertFalse(settings.BOOT_DONE.exists())
            mode.assert_not_called()

    def test_unqualified_stock_profile(self):
        with self.fake(qualified=False) as (_, mode):
            settings.save()
            self.assertEqual(json.loads(settings.SAVED.read_text())['watts_mw'], 173000)
            with patch.object(settings, 'write') as write:
                settings.restore()
                write.assert_not_called()
            mode.assert_called_once_with('universal')

    def test_status_omits_retired_controls(self):
        with self.fake(), patch.object(settings, 'fan', return_value='10% PWM duty'), \
                patch.object(settings, 'tuned_isolation_status', return_value='isolated'), \
                contextlib.redirect_stdout(io.StringIO()) as out:
            settings.status()
            self.assertIn('Requested graphics allowance:', out.getvalue())
            for label in ('Active graphics allowance:', 'Adaptive power', 'BOOST temperature target', 'Allowance status:'):
                self.assertNotIn(label, out.getvalue())


class TuneDIsolation(unittest.TestCase):
    @contextlib.contextmanager
    def services(self, pre_masked=(), inactive=()):
        # Model systemd's state transitions; the production helper is exercised.
        states = {unit: {'LoadState':'loaded','UnitFileState':'enabled',
                         'ActiveState':'inactive' if unit in inactive else 'active'}
                  for unit in settings.TUNED_UNITS}
        for unit in pre_masked:
            states[unit].update(LoadState='masked', UnitFileState='masked-runtime', ActiveState='inactive')
        calls = []
        def ctl(*args):
            calls.append(args)
            for st in (states[unit] for unit in args[1:] if unit != '--runtime'):
                if args[0] == 'mask':
                    st.update(LoadState='masked', UnitFileState='masked-runtime')
                elif args[0] == 'unmask':
                    if st['UnitFileState'] == 'masked-runtime':
                        st.update(LoadState='loaded', UnitFileState='enabled')
                elif args[0] == 'stop':
                    st['ActiveState'] = 'inactive'
                elif args[0] == 'start':
                    if st['LoadState'] == 'masked':
                        raise RuntimeError('masked')
                    st['ActiveState'] = 'active'
                else:
                    raise AssertionError(args)
        with tempfile.TemporaryDirectory() as d,patch.object(settings,'TUNED_STATE',Path(d)/'state.json'),patch.object(settings,'tuned_state',side_effect=lambda u: dict(states[u])),patch.object(settings,'systemctl',side_effect=ctl) as command:
            yield states,calls,command,ctl

    def test_mask_and_restore_only_owned_units(self):
        with self.services(pre_masked=('tuned-ppd.service',)) as (states,calls,_,ctl):
            settings.tuned_isolate(); settings.tuned_isolate()
            self.assertEqual(calls,[('mask','--runtime','tuned.service'),('stop','tuned.service')])
            self.assertEqual(settings.tuned_isolation_status(),'isolated')
            settings.tuned_restore()
            self.assertEqual(calls[-2:],[('unmask','--runtime','tuned.service'),('start','tuned.service')])
            self.assertFalse(settings.TUNED_STATE.exists())
            self.assertEqual(states['tuned-ppd.service']['UnitFileState'],'masked-runtime')

    def test_both_units_in_one_call(self):
        # systemd reloads all units after every mask call, which holds up the start
        with self.services() as (states,calls,_,ctl):
            settings.tuned_isolate()
            self.assertEqual(calls,[('mask','--runtime',*settings.TUNED_UNITS),('stop',*settings.TUNED_UNITS)])
            self.assertEqual(settings.tuned_isolation_status(),'isolated')
            self.assertEqual(settings.tuned_records(),{unit:{'owned':True,'running':True} for unit in settings.TUNED_UNITS})

    def test_external_mask_changes_nothing(self):
        with self.services() as (states,calls,_,ctl):
            states['tuned.service'].update(LoadState='masked', UnitFileState='masked')
            with self.assertRaisesRegex(RuntimeError,'externally masked'): settings.tuned_isolate()
            self.assertEqual(calls,[])
            self.assertFalse(settings.TUNED_STATE.exists())

    def test_revalidate_stale_journal(self):
        with self.services() as (states,calls,_,ctl):
            settings.tuned_isolate()
            ctl('unmask','--runtime','tuned.service'); ctl('start','tuned.service')
            self.assertEqual(settings.tuned_isolation_status(),'not isolated')
            settings.tuned_isolate()
            self.assertEqual(calls[-2:],[('mask','--runtime','tuned.service'),('stop','tuned.service')])
            self.assertEqual(settings.tuned_isolation_status(),'isolated')
            settings.tuned_restore()
            self.assertTrue(all(st['ActiveState']=='active' for st in states.values()))

    def test_inactive_services_are_not_started(self):
        with self.services(inactive=settings.TUNED_UNITS) as (states,calls,_,ctl):
            settings.tuned_isolate(); settings.tuned_restore()
            self.assertFalse(any(c[0]=='start' for c in calls))
            self.assertTrue(all(st['ActiveState']=='inactive' for st in states.values()))

    def test_interrupted_stop_can_retry(self):
        with self.services() as (states,calls,command,ctl):
            def fail(*args):
                if args[0]=='stop': raise RuntimeError('interrupted')
                ctl(*args)
            command.side_effect=fail
            with self.assertRaisesRegex(RuntimeError,'interrupted'): settings.tuned_isolate()
            self.assertTrue(settings.tuned_records()['tuned-ppd.service']['owned'])
            command.side_effect=ctl
            settings.tuned_isolate(); settings.tuned_restore()
            self.assertFalse(settings.TUNED_STATE.exists())
            self.assertTrue(all(st['ActiveState']=='active' for st in states.values()))

    def test_failed_restore_keeps_restart_pending(self):
        with self.services() as (states,calls,command,ctl):
            settings.tuned_isolate()
            def fail(*args):
                if args[0]=='start': raise RuntimeError('start failed')
                ctl(*args)
            command.side_effect=fail
            with self.assertRaisesRegex(RuntimeError,'start failed'): settings.tuned_restore()
            self.assertEqual(settings.tuned_records()['tuned.service'],{'owned':False,'running':True})
            command.side_effect=ctl
            settings.tuned_restore()
            self.assertFalse(settings.TUNED_STATE.exists())
            self.assertTrue(all(st['ActiveState']=='active' for st in states.values()))

    def test_mask_not_confirmed_blocks_isolation(self):
        with self.services() as (states,calls,command,ctl):
            command.side_effect=lambda *args: None
            with self.assertRaisesRegex(RuntimeError,'isolation not confirmed'): settings.tuned_isolate()
            self.assertTrue(settings.TUNED_STATE.exists())

    def test_invalid_state_not_used(self):
        with self.services() as (states,calls,command,ctl):
            settings.TUNED_STATE.write_text('{"unrelated.service":{"owned":true,"running":true}}')
            with self.assertRaisesRegex(RuntimeError,'Invalid TuneD state'): settings.tuned_restore()
            command.assert_not_called()

    def test_persistent_admin_mask_survives_restore(self):
        with self.services() as (states,calls,command,ctl):
            settings.tuned_isolate()
            states['tuned.service']['UnitFileState']='masked'
            settings.tuned_restore()
            self.assertEqual(states['tuned.service']['UnitFileState'],'masked')
            self.assertNotIn(('start','tuned.service'),calls)

    def test_old_kernel_protection_still_respected(self):
        base={'owner':'host','faulted':'0','suspended':'0'}
        self.assertTrue(settings.healthy(base))
        for field in ('thermal_recovery_active','thermal_guard_active'):
            self.assertFalse(settings.healthy(dict(base, **{field:'1'})))

    def test_mode_transitions(self):
        with patch.object(settings,'tuned_isolate') as isolate,patch.object(settings,'tuned_restore') as restore,patch.object(settings,'set_mode_checked') as mode:
            settings.set_mode('universal'); settings.set_mode('host-balanced')
            isolate.assert_called_once(); restore.assert_called_once()
            self.assertEqual([c.args for c in mode.call_args_list],[('universal',),('host-balanced',)])

    def test_missing_services(self):
        with tempfile.TemporaryDirectory() as d,patch.object(settings,'TUNED_STATE',Path(d)/'state.json'),patch.object(settings,'tuned_state',return_value={'LoadState':'not-found'}),patch.object(settings,'systemctl') as ctl:
            settings.tuned_isolate(); settings.tuned_restore(); ctl.assert_not_called()

    def test_failed_mode_restores_services(self):
        with patch.object(settings,'tuned_isolate'),patch.object(settings,'tuned_restore') as restore,patch.object(settings,'read',return_value='schedutil'),patch.object(settings,'set_mode_checked',side_effect=RuntimeError('not ready')):
            with self.assertRaisesRegex(RuntimeError,'not ready'):
                settings.set_mode('universal')
            restore.assert_called_once()


if __name__ == '__main__':
    unittest.main(verbosity=2)
