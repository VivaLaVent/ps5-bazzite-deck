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
IMAGE = ROOT / 'image/system_files'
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
        args = 'root=UUID=x idle=halt idle=halt console=tty0 idle=poll mp1.oberon_c17_auto_policy=1 mp1.oberon_c17_auto_policy=0 ttm.pages_limit=123 cpufreq.default_governor=performance mp1.oberon_mbox_stats=1'
        actual = sync.merge_cmdline(args, '', args, policy).split()
        self.assertEqual(actual, ['root=UUID=x','console=tty0','idle=poll','ttm.pages_limit=123','cpufreq.default_governor=performance','mp1.oberon_mbox_stats=1'])
        self.assertEqual(restore['migration_flags'](args.split(),policy).count('--delete-if-present=idle=halt'),2)
        self.assertEqual(sync.merge_cmdline(' '.join(actual),' '.join(actual),' '.join(actual),policy),' '.join(actual))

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
    def fake(self, governor='schedutil', cmdline='', saved=False):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d); done=p/'done'; conf=p/'saved'; cl=p/'cmdline'
            if saved: conf.touch()
            cl.write_text(cmdline)
            def read(path):
                return governor if path == settings.POL/'scaling_governor' else path.read_text().strip()
            with patch.object(settings,'BOOT_DONE',done),patch.object(settings,'SAVED',conf),patch.object(settings,'CMDLINE',cl),patch.object(settings,'read',side_effect=read),patch.object(settings,'wait_ready') as ready,patch.object(settings,'set_mode') as mode,patch.object(settings,'restore') as saved_restore,contextlib.redirect_stdout(io.StringIO()):
                yield ready,mode,saved_restore

    def test_automatic_only_once(self):
        with self.fake() as (ready,mode,saved):
            settings.boot_default(); settings.boot_default()
            mode.assert_called_once_with('universal'); ready.assert_called_once(); saved.assert_not_called()

    def test_existing_conventional_governor(self):
        with self.fake(governor='performance') as (_,mode,saved):
            settings.boot_default(); mode.assert_not_called(); saved.assert_not_called()

    def test_explicit_boot_governor(self):
        with self.fake(cmdline='cpufreq.default_governor=schedutil') as (ready,mode,saved):
            settings.boot_default(); ready.assert_not_called(); mode.assert_not_called(); saved.assert_not_called()

    def test_retired_oberon_boot_argument(self):
        with self.fake(cmdline='cpufreq.default_governor=oberon') as (_,mode,saved):
            settings.boot_default(); mode.assert_called_once_with('universal'); saved.assert_not_called()

    def test_saved_precedence(self):
        with self.fake(saved=True) as (ready,mode,saved):
            settings.boot_default(); saved.assert_called_once(); ready.assert_not_called(); mode.assert_not_called()

    def test_failed_readiness_not_reapplied(self):
        with self.fake() as (ready,mode,saved):
            ready.side_effect=RuntimeError('not ready')
            with self.assertRaises(RuntimeError): settings.boot_default()
            settings.boot_default()
            ready.assert_called_once(); mode.assert_not_called()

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
            with self.subTest(governor=governor),patch.object(settings,'state',return_value={'owner':'host','faulted':'0','suspended':'0','thermal_recovery_active':'0'}),patch.object(settings,'read',side_effect=lambda path: governor if path == settings.POL/'scaling_governor' else '1'),patch.object(settings,'write') as write,contextlib.redirect_stdout(io.StringIO()):
                settings.enable_boost()
                if governor == 'oberon':
                    write.assert_called_once_with(settings.CPU/'boost','1')
                else:
                    write.assert_not_called()
        with patch.object(settings,'state',return_value={'owner':'unknown','faulted':'1'}),patch.object(settings,'write') as write:
            with self.assertRaises(RuntimeError): settings.enable_boost()
            write.assert_not_called()

    def test_readiness_requires_capability(self):
        with patch.object(settings,'supported',return_value=False),patch.object(settings,'state',return_value={'owner':'host','faulted':'0','suspended':'0','thermal_recovery_active':'0'}),patch.object(settings.time,'sleep') as sleep:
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
                settings.set_param('gpu-watts','200')
            write.assert_not_called()
        with patch.object(settings,'power_tuning_supported',return_value=True),patch.object(settings,'power_limit_mw',return_value=173000),patch.object(settings.Path,'exists',return_value=True),patch.object(settings,'read',return_value='173000'),patch.object(settings,'write') as write,contextlib.redirect_stdout(io.StringIO()):
            settings.set_param('gpu-watts','173')
            write.assert_called_once_with(settings.PARAM/'oberon_graphics_max_mw','173000')

    def test_qualified_ceiling_accepts_explicit_extended_requests(self):
        for watts in ('173', '200', '225'):
            with self.subTest(watts=watts),patch.object(settings,'power_tuning_supported',return_value=True),patch.object(settings,'power_limit_mw',return_value=225000),patch.object(settings.Path,'exists',return_value=True),patch.object(settings,'read',return_value=str(int(watts)*1000)),patch.object(settings,'write') as write,contextlib.redirect_stdout(io.StringIO()):
                settings.set_param('gpu-watts',watts)
                write.assert_called_once_with(settings.PARAM/'oberon_graphics_max_mw',str(int(watts)*1000))
        with patch.object(settings,'power_tuning_supported',return_value=True),patch.object(settings,'power_limit_mw',return_value=225000),patch.object(settings.Path,'exists',return_value=True),patch.object(settings,'write') as write:
            with self.assertRaisesRegex(RuntimeError,'225 W'):
                settings.set_param('gpu-watts','226')
            write.assert_not_called()
        with patch.object(settings,'power_tuning_supported',return_value=False),patch.object(settings.Path,'exists',return_value=True),patch.object(settings,'write') as write:
            with self.assertRaises(RuntimeError):
                settings.set_param('gpu-watts','225')
            write.assert_not_called()

    def test_boot_unit_and_doc_conventions(self):
        unit=(IMAGE/'etc/systemd/system/ps5-perf.service').read_text()
        self.assertIn('After=systemd-modules-load.service sys-kernel-debug.mount',unit)
        self.assertIn('ExecStart=/usr/bin/ps5-perf boot',unit)
        self.assertNotIn(chr(0x2014),(ROOT/'docs/oberon-experimental.md').read_text())

    def test_shell_boot_dispatch(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d); cap=p/'supported'; exe=p/'backend'; conf=p/'conf'; pci=p/'lspci'; script=p/'perf'
            exe.write_text('#!/bin/sh\nprintf "backend: %s\\n" "$*"\n'); exe.chmod(0o755)
            pci.write_text('#!/bin/sh\necho "20:00.0 0300: 1002:13fb"\n'); pci.chmod(0o755)
            src=(BIN/'ps5-perf').read_text().replace('/sys/module/mp1/parameters/oberon_supported',str(cap)).replace('/usr/libexec/ps5/oberon-power-settings',str(exe)).replace('/etc/ps5-bazzite-deck/perf.conf',str(conf)).replace('/sys/',str(p)+'/fake-sys/')
            script.write_text(src); script.chmod(0o755); env=dict(os.environ,PATH=str(p)+':'+os.environ['PATH'])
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
            cap.write_text('N\n'); pci.write_text('#!/bin/sh\necho "20:00.0 0300: 1002:9999"\n'); self.assertNotIn('backend:',run('boot'))
            for device in ('13fb','13fc','13db'):
                pci.write_text(f'#!/bin/sh\necho "20:00.0 0300: 1002:{device}"\n')
                for capability in ('Y','N'):
                    cap.write_text(capability+'\n')
                    self.assertIn('backend: boot-default',run('boot'))
                    self.assertIn('backend: status',run('status'))
            cap.write_text('Y\n'); pci.write_text('#!/bin/sh\necho "20:00.0 0300: 1002:13da"\n'); self.assertNotIn('backend:',run('boot'))
            pci.write_text('#!/bin/sh\necho "20:00.0 0300: 1002:13dc"\n'); self.assertNotIn('backend:',run('boot'))


if __name__ == '__main__':
    unittest.main(verbosity=2)
