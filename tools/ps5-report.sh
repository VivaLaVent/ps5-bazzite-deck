#!/bin/bash
# the filters the saved file goes through: functions, because the script is also run as bash <(curl ...), which
# can't be read a second time; --mask, --edid and --kargs run one on its own for tests/props
# Bluetooth and network addresses keep their maker part only (#121), however they are written: aa:bb:..,
# BlueZ's dev_AA_BB_.. and aa-bb-..; also the terminal's colours and icon glyphs
mask() { python3 -c '
import re, sys
t = sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
t = re.sub(r"\x1b\[[0-9;]*m", "", t)
t = re.sub(r"([0-9A-Fa-f]{2}([:_-])[0-9A-Fa-f]{2}\2[0-9A-Fa-f]{2}\2)[0-9A-Fa-f]{2}\2[0-9A-Fa-f]{2}\2[0-9A-Fa-f]{2}",
           lambda m: m.group(1) + "xx" + m.group(2) + "xx" + m.group(2) + "xx", t)
t = re.sub("[-\U000f0000-\U000ffffd] ", "", t)
sys.stdout.buffer.write(t.encode("utf-8", "surrogateescape"))'; }
# the display without its serial number (bytes 12-15 and its serial text), the checksum corrected (#121)
edid() { python3 -c '
import base64, sys
e = bytearray(sys.stdin.buffer.read())
if len(e) >= 128:
    e[12:16] = bytes(4)
    for i in range(54, 126, 18):
        if e[i:i + 3] == bytes(3) and e[i + 3] == 0xff:
            e[i + 5:i + 18] = b"\n" + b" " * 12
    e[127] = -sum(e[:127]) & 0xff
print(base64.b64encode(bytes(e)).decode())'; }
# is hci0's page scan on: the adapter hears a paired controller's PS button (BlueZ and the kernel switch it)
bt_listens() { python3 -I -c '
import fcntl, socket, struct
info = bytearray(128)
try:
    with socket.socket(31, socket.SOCK_RAW, 1) as s:
        fcntl.ioctl(s, 0x800448d3, info)
    print("yes" if struct.unpack_from("<I", info, 16)[0] & 8 else "no")
except OSError:
    print("no adapter")'
}
# the kernel options changed on this console. One kargs.d entry can hold several ("quiet rhgb", Bazzite's), and a
# value changed on purpose counts as there, the way ps5-kargs-restore sees it
kargs() { python3 - "$@" << 'PYEOF'
import glob, shlex, sys, tomllib
base = [k for f in sorted(glob.glob(sys.argv[1] + "/*.toml")) for e in tomllib.load(open(f, "rb")).get("kargs", [])
        for k in shlex.split(e)]
cmd = open(sys.argv[2]).read().split()
key = lambda k: k.partition("=")[0]
own = ("root=", "boot=", "ostree=", "console=", "ps5_gpufreq.temp_limit=")
extra = [t for t in cmd if t not in base and t != "rw" and not t.startswith(own)]
print("  kernel options added: " + (" ".join(extra) or "none"))
# an upgrade with rpm-ostree instead of bootc doesn't apply the image's own arguments (#112)
missing = [k for k in dict.fromkeys(base) if k not in cmd
           and not (sum(key(b) == key(k) for b in base) == 1 and any(key(t) == key(k) for t in cmd))]
if missing:
    print("  image kernel options missing: " + " ".join(missing))
    print("    (removed on purpose? if not: sudo rpm-ostree kargs " + " ".join("--append-if-missing=" + k for k in missing) + ")")
PYEOF
}
# T1 collector: embedded to retain installed and bash <(curl ...) report operation.
# Workers are independent; only allowlisted output is emitted and the normal mask applies.
telemetry_cpu_collect() {
  local -a runner=(timeout -k 2s 40s python3 -I - --seconds 5)
  if [ "$1" = sudo ]; then runner=(sudo -n "${runner[@]}"); fi
  "${runner[@]}" <<'PS5_CPU_PY'
#!/usr/bin/env python3
"""Bounded CLK-01 evidence capture via the existing Linux perf MSR PMU.
No forced workload, frequency or idle policy changes. Busy clock = APERF/MPERF x measured TSC rate
(MPERF counts at the TSC rate: qualified on original Oberon 13fb, CLK-01, 18 Dec 2026).
"""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import time

CPU = Path('/sys/devices/system/cpu')
EVENTS = ('aperf', 'mperf', 'tsc')


def read(p):
    try:
        return p.read_text().strip()
    except OSError as exc:
        return {'errno': exc.errno}


def snapshot(cpus):
    policies = {}
    for p in sorted((CPU / 'cpufreq').glob('policy[0-9]*')):
        policies[p.name] = {a: read(p / a) for a in (
            'affected_cpus', 'scaling_cur_freq', 'cpuinfo_avg_freq',
            'scaling_governor', 'scaling_min_freq', 'scaling_max_freq')}
    idle = {}
    for n in cpus:
        d = CPU / f'cpu{n}'
        idle[str(n)] = {s.name: {a: read(s / a) for a in ('name', 'time', 'usage')}
                        for s in sorted((d / 'cpuidle').glob('state[0-9]*'))}
    stat = read(Path('/proc/stat'))
    return {'monotonic_ns': time.monotonic_ns(), 'policy': policies,
            'cpuidle': idle, 'proc_stat_cpu': [l for l in stat.splitlines()
                if re.match(r'^cpu(?:\d+)?\s', l)] if isinstance(stat, str) else stat,
            'owner_policy': read(Path('/sys/kernel/debug/ps5_mp1/clock_policy')),
            'proc_cpuinfo_mhz': cpuinfo_mhz()}


def cpuinfo_mhz():
    """/proc/cpuinfo 'cpu MHz' per logical CPU (the kernel's own APERF/MPERF sample)."""
    out, cpu = {}, None
    try:
        for line in Path('/proc/cpuinfo').read_text().splitlines():
            k, _, v = line.partition(':')
            if k.strip() == 'processor':
                cpu = v.strip()
            elif k.strip() == 'cpu MHz' and cpu is not None:
                out[cpu] = float(v)
    except (OSError, ValueError):
        pass
    return out


def reference_qualified():
    """CLK-01 qualified the MPERF=TSC reference on the original Oberon GPU (1002:13fb) only."""
    for d in Path('/sys/bus/pci/devices').glob('*'):
        if read(d / 'vendor') == '0x1002' and read(d / 'device') == '0x13fb':
            return True
    return False


def parse(stderr):
    rows = {}
    duplicate = set()
    seen = set()
    for line in stderr.splitlines():
        f = [x.strip() for x in line.split(';')]
        if len(f) < 6 or not re.fullmatch(r'CPU\d+', f[0]):
            continue
        match = re.fullmatch(r'msr/(aperf|mperf|tsc)/', f[3])
        if not match:
            continue
        cpu, event = f[0], match[1]
        key = (cpu, event)
        if key in seen:
            duplicate.add(cpu)
        seen.add(key)
        try:
            count, ns, pct = int(f[1]), int(f[4]), float(f[5])
        except ValueError:
            continue
        if count < 0 or ns <= 0 or not 99.9 <= pct <= 100:
            continue
        rows.setdefault(cpu, {})[event] = {'count': count, 'running_ns': ns, 'running_pct': pct}
    result = {}
    for cpu, r in rows.items():
        if cpu in duplicate or set(r) != set(EVENTS):
            continue
        ns = [r[e]['running_ns'] for e in EVENTS]
        if max(ns) - min(ns) > max(ns)*0.01:
            continue
        a, m, t = [r[e]['count'] for e in EVENTS]
        if not a or not m or not t:
            continue
        ref = t / r['tsc']['running_ns'] * 1000
        result[cpu] = {'raw': r, 'aperf_over_mperf': a/m,
                       'mperf_over_tsc': m/t, 'tsc_mhz': ref}
        # CLK-01: APERF counts core cycles and MPERF counts at the TSC rate while in C0, so
        # APERF/MPERF x TSC rate is the clock while busy, and MPERF/TSC is the C0 residency.
        # Below 0.1% C0 the counts are too small to be meaningful; raw counters are kept.
        if m/t >= 0.001:
            result[cpu]['estimate_status'] = 'measured'
            result[cpu]['active_mhz'] = a/m*ref
        else:
            result[cpu]['estimate_status'] = 'c0-too-brief'
    return result


def topology(cpus):
    return {str(n): {key: read(CPU / f'cpu{n}' / 'topology' / key)
                     for key in ('physical_package_id', 'core_id', 'thread_siblings_list')}
            for n in cpus}


def public_snapshot(meta):
    """Stable output shape, without raw journal/policy strings or inferred idle clocks."""
    rows, cores = [], {}
    ratios = meta.get('ratios', {}) if meta.get('status') == 'complete' else {}
    mhz = meta.get('after', {}).get('proc_cpuinfo_mhz', {})
    for cpu in meta.get('expected_affinity_cpus', []):
        r = ratios.get(f'CPU{cpu}', {})
        topology = meta.get('topology', {}).get(str(cpu), {})
        row = {'logical_cpu': cpu, 'topology': topology,
               'status': r.get('estimate_status', 'counter-unavailable'),
               'c0_residency': r.get('mperf_over_tsc'),
               'tsc_reference_mhz': r.get('tsc_mhz'),
               'aperf_mperf_ratio': r.get('aperf_over_mperf'),
               'active_mhz': r.get('active_mhz'),
               'proc_cpuinfo_mhz': mhz.get(str(cpu))}
        rows.append(row)
        if row['active_mhz'] is not None:
            c = cores.setdefault(str(topology.get('core_id')), {'cpus': [], 'active_mhz': [], 'c0_residency': []})
            c['cpus'].append(cpu); c['active_mhz'].append(row['active_mhz']); c['c0_residency'].append(row['c0_residency'])
    return {'schema': 'ps5-cpu-clock-snapshot/2', 'kernel': meta.get('kernel'),
            'reference_qualified': meta.get('reference_qualified'),
            'core_ranking_itmt': meta.get('core_ranking_itmt'),
            'cores': {k: {'cpus': v['cpus'], 'active_mhz': max(v['active_mhz']),
                          'c0_residency': max(v['c0_residency'])} for k, v in cores.items()},
            'status': meta.get('status'), 'seconds_requested': meta.get('seconds_requested'),
            'online_cpu_list': meta.get('online_cpu_list'),
            'scope': 'logical CPUs in collector affinity; not independent physical-core calibration',
            'estimate_note': meta.get('estimate_note'), 'cpus': rows}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--seconds', type=int, default=5, choices=range(2,31))
    args = parser.parse_args()
    if os.geteuid() != 0:
        parser.error('run with sudo')
    cpus = sorted(os.sched_getaffinity(0))
    topo_before = topology(cpus)
    online_before = read(CPU / 'online')
    perf = shutil.which('perf')
    events = {e: read(Path('/sys/bus/event_source/devices/msr/events') / e) for e in EVENTS}
    meta = {'schema': 'ps5-cpu-counter-capture/4', 'kernel': os.uname().release,
            'reference_qualified': reference_qualified(),
            'core_ranking_itmt': read(Path('/sys/kernel/debug/x86/sched_itmt_enabled')),
            'boot_id': read(Path('/proc/sys/kernel/random/boot_id')),
            'seconds_requested': args.seconds, 'events': events,
            'expected_affinity_cpus': cpus, 'before': snapshot(cpus),
            'estimate_note': 'active_mhz = APERF/MPERF x measured TSC rate while in C0; c0_residency = MPERF/TSC. MPERF/TSC reference equality qualified on original Oberon 13fb (CLK-01, 18 Dec 2026); reference_qualified=false means unverified on this model. Not electrical residency; scaling_cur_freq is one value per policy and cannot show core 0.'}
    out = err = ''
    if not perf or not all(isinstance(v,str) and re.fullmatch(r'event=0x[0-9a-fA-F]+',v) for v in events.values()):
        meta['status'] = 'perf or named events unavailable'
    else:
        cmd = [perf,'stat','-a','-A','-x',';','--no-big-num','-e',','.join('msr/'+e+'/' for e in EVENTS),'--','sleep',str(args.seconds)]
        try:
            proc = subprocess.run(cmd,capture_output=True,text=True,timeout=args.seconds+20,env=dict(os.environ,LC_ALL='C'))
            out,err = proc.stdout,proc.stderr
            meta['returncode'] = proc.returncode
            meta['ratios'] = parse(err) if proc.returncode == 0 else {}
            meta['status'] = 'complete' if proc.returncode == 0 else 'perf failed'
        except (OSError, subprocess.TimeoutExpired) as exc:
            meta['status'] = type(exc).__name__
    meta['after'] = snapshot(cpus)
    topo_after = topology(cpus)
    meta['topology'] = topo_before
    meta['online_cpu_list'] = online_before
    if meta['boot_id'] != read(Path('/proc/sys/kernel/random/boot_id')) or cpus != sorted(os.sched_getaffinity(0)) or topo_before != topo_after or online_before != read(CPU / 'online'):
        meta['status'] = 'context-changed'
        meta['ratios'] = {}
    meta['valid_counter_records'] = len(meta.get('ratios', {}))
    meta['measured'] = sum('active_mhz' in row for row in meta.get('ratios', {}).values())
    result = public_snapshot(meta)
    print('  CPU clock capture: ' + str(result['status']))
    print('  CPU records: %d valid, %d measured%s; core ranking (ITMT): %s' % (
        meta['valid_counter_records'], meta['measured'],
        '' if meta['reference_qualified'] else ' (method unverified on this model)',
        meta['core_ranking_itmt'] if isinstance(meta['core_ranking_itmt'], str) else 'unavailable'))
    if result['cores']:
        print('  CPU busy clock per core (MHz @ C0%): ' + '  '.join(
            'c%s %.0f@%.0f%%' % (k, v['active_mhz'], v['c0_residency']*100)
            for k, v in sorted(result['cores'].items(), key=lambda kv: int(kv[0]) if kv[0].isdigit() else 99)))
    print('  CPU_CLOCK_JSON=' + json.dumps(result, separators=(',', ':'), allow_nan=False))
    return 0 if meta['status'] == 'complete' and meta['valid_counter_records'] else 1

if __name__ == '__main__':
    raise SystemExit(main())
PS5_CPU_PY
}
telemetry_inventory_collect() {
  local -a runner=(timeout -k 2s 40s python3 -I -)
  if [ "$1" = sudo ]; then runner=(sudo -n "${runner[@]}"); fi
  "${runner[@]}" <<'PS5_INV_PY'
#!/usr/bin/env python3
"""PLATFORM-01 schema 2: read existing, allowlisted Linux attributes only.
No raw PCI/SMN/MSR access, no firmware queries, no network interfaces or serials.
"""
import datetime, errno, json, pathlib, re, subprocess
P=pathlib.Path
SCHEMA='ps5-platform-inventory/5'
MODEL=re.compile(r'(?:unknown|original|revised-original|slim|pro|CFI-[0-9]{4}[A-Z]?)',re.I)
FW=re.compile(r'(?:unknown|[0-9]{1,2}(?:\.[0-9]{1,4}){1,4})')
def read(p, pattern=None):
    try: v=p.read_text().strip()
    except OSError as e: return {'status':{errno.ENOENT:'absent',errno.EACCES:'inaccessible',errno.EPERM:'inaccessible',errno.EOPNOTSUPP:'unsupported'}.get(e.errno,'error'),'errno':e.errno}
    except UnicodeError: return {'status':'invalid'}
    if pattern and not re.fullmatch(pattern,v): return {'status':'unrecognized'}
    return {'status':'observed','value':v}
def attrs(p, fields): return {name:read(p/name, pattern) for name,pattern in fields.items()}
def bound(p):
    try: return {'status':'observed','value':p.resolve(strict=True).name} if p.is_symlink() else {'status':'absent'}
    except OSError: return {'status':'inaccessible'}
def match_dir(p,pattern): return [d for d in sorted(p.glob('*')) if re.fullmatch(pattern,d.name)]
def names(p):
    try: return sorted(x.name for x in p.iterdir())
    except OSError: return []
# Strict message formats; never export arbitrary journal lines or trailing text.
ADMISSION_PATTERNS = (
    (r'reporting (start|restart) acknowledged', ('operation',), 'reporting-acknowledged'),
    (r'profile-candidate smu=(0x[0-9a-fA-F]{8})', ('smu_version',), 'candidate-observed'),
    (r'admission result=registered smu=(0x[0-9a-fA-F]{8}) interface=(\d{1,10})', ('smu_version','driver_interface'), 'registered'),
    (r'admission result=skipped stage=(platform|hwmon-config) ret=(-?\d{1,10})', ('stage','ret'), 'skipped'),
    (r'admission result=disabled stage=(pm-notifier|reboot-notifier|report-start|hwmon-register) ret=(-?\d{1,10}) uncertain=([01])', ('stage','ret','uncertain'), 'disabled'),
    (r'unsupported SMU firmware (0x[0-9a-fA-F]{8})', ('smu_version',), 'unsupported-firmware'),
    (r'unsupported platform cpuid=(0x[0-9a-fA-F]{6})', ('cpuid',), 'unsupported-platform'),
    (r'SMU firmware (0x[0-9a-fA-F]{8}) not seen before; admitted by CPUID', ('smu_version',), 'firmware-new'),
    (r'start stage=driver-if ret=(-?\d{1,10}) interface=(\d{1,10})', ('ret','driver_interface'), 'interface-refused'),
    (r'platform=viola profile=unqualified; rail reporting not enabled', (), 'viola-unqualified'),
    (r'start stage=(smu-version|start-command) ret=(-?\d{1,10})', ('stage','ret'), 'start-refused'),
    (r'start stage=buffer-read pass=([01]) rail=([01]) ret=(-?\d{1,10})', ('pass','rail','ret'), 'buffer-refused'),
    (r'start stage=buffer-nonzero pass=([01]) rail=([01]) mask=(0x[0-7])', ('pass','rail','mask'), 'buffer-nonzero'),
    (r'start stage=ownership owned=([01]) uncertain=([01])', ('owned','uncertain'), 'ownership-refused'),
    (r'resume start refused: (-?\d{1,10})', ('ret',), 'resume-refused'),
    (r'stop failed: (-?\d{1,10}); state unknown', ('ret',), 'stop-uncertain'),
)
def parse_admission(text):
    events=[]
    for line in text.splitlines():
        line=line.removeprefix('mp1: ')
        if not line.startswith('Oberon telemetry: '):continue
        msg=line.removeprefix('Oberon telemetry: ')
        for pattern,keys,outcome in ADMISSION_PATTERNS:
            m=re.fullmatch(pattern,msg)
            if m:
                events.append({'event':outcome,**dict(zip(keys,m.groups()))});break
    return events[-64:]
def boot_admission():
    try:
        p=subprocess.run(['journalctl','-k','-b','--no-pager','-q','-o','cat','--grep=^(mp1: )?Oberon telemetry:','-n','128'],capture_output=True,text=True,errors='replace',timeout=8)
    except (OSError,subprocess.TimeoutExpired):return {'status':'unavailable','events':[]}
    if p.returncode:return {'status':'unavailable','returncode':p.returncode,'events':[]}
    events=parse_admission(p.stdout)
    return {'status':'observed' if events else 'no-matching-events','events':events}
def collect(root=P('/'), model='unknown', gameos='unknown', provenance=None):
    if not MODEL.fullmatch(model) or not FW.fullmatch(gameos): raise ValueError('Use family or CFI model (no serial), and numeric GameOS version or unknown')
    sys=root/'sys'; cpu=root/'proc/cpuinfo'; result={'schema':SCHEMA,'utc':datetime.datetime.now(datetime.timezone.utc).isoformat(),'model':{'value':model,'status':'owner-reported' if model!='unknown' else 'unknown'},'gameos':{'value':gameos,'status':'owner-reported' if gameos!='unknown' else 'unknown'},'kernel':read(root/'proc/sys/kernel/osrelease',r'[A-Za-z0-9._+\-]+'),'method':'existing allowlisted sysfs/proc attributes; no hardware state changes','pci':[], 'usb':[], 'cpu':[], 'cpufreq':[], 'drm':[], 'hwmon':[], 'perf_named_events':{}}
    image=read(root/'usr/share/ps5-bazzite-bootc/VERSION')
    result['image']={k:v for line in image.get('value','').splitlines() if '=' in line for k,v in [line.split('=',1)] if k in {'version','kernel','deck'} and re.fullmatch(r'[A-Za-z0-9._+\-]+',v)}
    # Kernel source identity only if supplied from this local build's provenance.
    result['source']={}
    if provenance:
        for line in read(provenance).get('value','').splitlines():
            k,sep,v=line.partition('=')
            if sep and k in {'upstream','canonical_base','candidate_tree','rpm_sha256'} and re.fullmatch(r'[0-9a-f]{40}|[0-9a-f]{64}',v): result['source'][k]={'status':'local-build-provenance','value':v}
    result['cpu_identity']={k.strip():v.strip() for line in read(cpu).get('value','').split('\n\n')[0].splitlines() if ':' in line for k,v in [line.split(':',1)] if k.strip() in {'vendor_id','cpu family','model','stepping','model name','microcode'} and re.fullmatch(r'[A-Za-z0-9 ()_.\-]+',v.strip())}
    for p in match_dir(sys/'bus/pci/devices',r'[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]'):
        result['pci'].append({'bdf':p.name,**attrs(p,{k:r'0x[0-9a-fA-F]+' for k in ('vendor','device','revision','class','subsystem_vendor','subsystem_device')}),'driver':bound(p/'driver')})
    for p in match_dir(sys/'bus/usb/devices',r'(?:usb\d+|\d+-\d+(?:\.\d+)*(?::\d+\.\d+)?)'):
        result['usb'].append({'port':p.name,**attrs(p,{'idVendor':r'[0-9a-fA-F]{4}','idProduct':r'[0-9a-fA-F]{4}','bcdDevice':r'[0-9a-fA-F]{4}','speed':r'\d+(?:\.\d+)?','bDeviceClass':r'[0-9a-fA-F]{2}','bInterfaceClass':r'[0-9a-fA-F]{2}'}),'driver':bound(p/'driver')})
    for p in match_dir(sys/'devices/system/cpu',r'cpu\d+'):
        result['cpu'].append({'cpu':p.name,**attrs(p/'topology',{'core_id':r'\d+','physical_package_id':r'\d+','thread_siblings_list':r'[0-9,\-]+'})})
    for p in match_dir(sys/'devices/system/cpu/cpufreq',r'policy\d+'):
        result['cpufreq'].append({'policy':p.name,**attrs(p,{'scaling_driver':r'[A-Za-z0-9_\-]+','affected_cpus':r'[0-9 ,\-]+','related_cpus':r'[0-9 ,\-]+','scaling_min_freq':r'\d+','scaling_max_freq':r'\d+'}),'cpuinfo_avg_freq_present':(p/'cpuinfo_avg_freq').exists(),'scaling_cur_freq_present':(p/'scaling_cur_freq').exists(),'note':'presence only; actual rate semantics not qualified'})
    for p in match_dir(sys/'class/drm',r'card\d+-[A-Za-z0-9\-]+'):
        result['drm'].append({'connector':p.name,'status':read(p/'status',r'connected|disconnected|unknown')})
    for p in match_dir(sys/'class/hwmon',r'hwmon\d+'):
        name=read(p/'name',r'[A-Za-z0-9_\-]+')
        if name.get('status')!='observed': continue
        result['hwmon'].append({'name':name,'instance':p.name,'attributes':[x for x in names(p) if re.fullmatch(r'(?:power|in|curr|temp|fan|freq)\d+_(?:input|average|label)|pwm\d+(?:_enable)?',x)], 'pwm_units':'raw duty 0..255 (where standard ABI applies); not RPM','peak_raw_diagnostic_present':(p/'telemetry_peak_raw').exists() if name['value']=='oberon_rails' else False})
    for event in ('aperf','mperf','tsc'):
        result['perf_named_events'][event]=read(sys/'bus/event_source/devices/msr/events'/event,r'event=0x[0-9a-fA-F]+')
    policy=read(sys/'kernel/debug/ps5_mp1/clock_policy')
    result['mp1']={'status':policy['status'],'fields':{}}
    for line in policy.get('value','').splitlines():
        k,sep,v=line.partition(' ')
        if sep and k in {'telemetry_smu_version','telemetry_driver_if','telemetry_owned','telemetry_uncertain','telemetry_cached_gfx_clock_valid','telemetry_cached_gfx_clock_mhz','gpu_requested_mhz','gfx_clock_last_mhz','gfx_clock_last_age_ms','gfx_clock_samples','gfx_clock_busy_hits','gfx_clock_busy_misses','gfx_clock_rejected','gfx_clock_out_of_range','gfx_clock_last_out_of_range_mhz','gfx_clock_blocked'} and re.fullmatch(r'0x[0-9a-fA-F]+|\d+',v):result['mp1']['fields'][k]=v
    result['mp1']['note']='Only acknowledged existing reporting identity where exported; absent is not unsupported. Pro identity not inferred; no new firmware query.'
    # No marketing model inferred from PCI alone. Distinguish family candidates.
    families={'0x13fb':'oberon-13fb','0x13fc':'oberon-13fc','0x13db':'oberon-13db','0x13da':'viola-13da','0x13dc':'viola-13dc'}
    result['gpu_candidates']=[{'bdf':d['bdf'],'pci_family':families[d['device']['value']]} for d in result['pci'] if d['vendor'].get('value')=='0x1002' and d['device'].get('value') in families]
    # The kernel's own identity (/sys/firmware/ps5, kernel-foundation kernels); absent on older kernels.
    result['kernel_identity']={k:read(sys/'firmware/ps5'/k,r'[a-z]+|0x[0-9a-f]+|[01]') for k in ('model','gpu_device','gpu_revision','cpu_model','cpuid','cpu_matches','salina','smu_version')}
    status=read(sys/'kernel/debug/ps5_mp1/telemetry_status')
    result['telemetry_admission']={'status':status['status'],'fields':{},'note':'Boot admission result and last observed replies; observed is not admitted. No new firmware query.'}
    for line in status.get('value','').splitlines():
        k,sep,v=line.partition(' ')
        if sep and k in {'hwmon_reachable','init_attempted','init_result','provider_registered','owned','uncertain','observed_smu_valid','observed_if_valid','observed_smu_version','observed_driver_if','admitted_smu_version','admitted_driver_if','viola_firmware_active','viola_version_observed','viola_observed_version','df_query_attempted','df_query_blocked','df_context_valid','df_cache_recent'} and re.fullmatch(r'0x[0-9a-fA-F]+|-?\d+',v):
            result['telemetry_admission']['fields'][k]=v

    # Presence only: some of these attributes can issue firmware requests if read.
    # Do not read metrics tables, raw registers, clock files or throttling values here.
    result['telemetry_capabilities']={'gpu':[], 'pmu':[], 'fan':[], 'note':'Attribute presence is not a supported value, calibrated measurement or authorization to query.'}
    for g in result['gpu_candidates']:
        d=sys/'bus/pci/devices'/g['bdf']
        result['telemetry_capabilities']['gpu'].append({**g,'attributes':{a:('present' if (d/a).exists() else 'not-observed') for a in ('gpu_metrics','gpu_busy_percent','mem_busy_percent','pp_dpm_sclk','pp_dpm_mclk','pp_dpm_fclk','pp_dpm_socclk','throttle_status')}})
    for d in match_dir(sys/'bus/event_source/devices',r'(?:amd_df|amd_l3|amd_umc)(?:_\d+)?'):
        result['telemetry_capabilities']['pmu'].append({'name':d.name,'type':read(d/'type',r'\d+'),'named_events':[n for n in names(d/'events') if re.fullmatch(r'[A-Za-z0-9_\-]+',n)]})
    for h in result['hwmon']:
        if h['name']['value'] not in ('ps5_fan','amdgpu'):continue
        result['telemetry_capabilities']['fan'].append({'provider':h['name']['value'],'instance':h['instance'],'tachometer_attributes':[a for a in h['attributes'] if re.fullmatch(r'fan\d+_input',a)],'pwm_attributes':[a for a in h['attributes'] if re.fullmatch(r'pwm\d+',a)]})

    result['boot_telemetry_admission']=boot_admission() if root==P('/') else {'status':'not-collected','events':[]}
    # Installed package provenance only, not arbitrary command outputs.
    if root==P('/'):
        try:
            p=subprocess.run(['rpm','-q','--qf','%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}\\n','linux-ps5'],capture_output=True,text=True,timeout=5)
            if p.returncode==0 and re.fullmatch(r'linux-ps5-[A-Za-z0-9._+\-]+',p.stdout.strip()):result['kernel_rpm']={'status':'observed','value':p.stdout.strip()}
        except (OSError,subprocess.TimeoutExpired):pass
    return result

if __name__ == '__main__':
    result = collect()
    candidates = ', '.join(x['pci_family'] for x in result['gpu_candidates']) or 'not observed'
    print('  Platform GPU candidates: ' + candidates)
    print('  Platform admission evidence: ' + result['boot_telemetry_admission']['status'])
    print('  PLATFORM_INVENTORY_JSON=' + json.dumps(result, separators=(',', ':'), allow_nan=False))
PS5_INV_PY
}
telemetry_collect() {
  local privilege=unprivileged rc
  echo; echo "=== Telemetry collection (read-only)"
  if (( EUID == 0 )); then privilege=root
  elif sudo -n true >/dev/null 2>&1; then privilege=sudo; fi
  if [ "$privilege" = unprivileged ]; then
    echo "  CPU clock capture: unavailable (requires existing sudo authorization)"
  else
    # The CPU worker may emit a valid unavailable snapshot with a nonzero exit.
    rc=0; telemetry_cpu_collect "$privilege" 2>/dev/null || rc=$?
    printf '  CPU collector exit: %s\n' "$rc"
    [ "$rc" = 0 ] || echo "  CPU capture incomplete or unavailable; continuing report"
  fi
  rc=0; telemetry_inventory_collect "$privilege" 2>/dev/null || rc=$?
  printf '  Inventory collector exit: %s\n' "$rc"
  [ "$rc" = 0 ] || echo "  Inventory capture unavailable; continuing report"
  echo "  Capability presence is not a valid measurement. No automatic Pro query or peak read."
  return 0
}
case "${1:-}" in --mask) mask; exit ;; --edid) edid; exit ;; --kargs) shift; kargs "$@"; exit ;; esac
OUT=~/ps5-report-$(date +%Y%m%d-%H%M).txt
sudo -v < /dev/tty || true
# one source, or every line counts twice: dmesg while it still has the boot's start, else the journal
KLOG=$(sudo dmesg 2>/dev/null)
grep -q 'Linux version' <<< "$KLOG" || KLOG=$(sudo journalctl -k -b --no-pager -o cat 2>/dev/null | grep -v '^-- No entries --$')
k() { printf '%s\n' "$KLOG"; }
last() { sed 's/^\[ *[0-9.]*\] //' | uniq -c | sed 's/^ *1 /  /' | tail -"$1"; }
PCI=$(lspci -n 2>/dev/null); USB=$(lsusb 2>/dev/null)
has() { grep -qi "$2" <<< "$1"; }

# the kernel's answer first (/sys/firmware/ps5, kernels from v3.5.13 on), else a guess from the chips
read -r KMODEL 2>/dev/null < /sys/firmware/ps5/model || KMODEL=
case "$KMODEL" in
  original) MODEL="PS5 (original)" ;; revised) MODEL="PS5 (revised)" ;; pro) MODEL="PS5 Pro" ;;
  *) MODEL= ;;
esac
if [ -n "$MODEL" ]; then :
elif has "$PCI" '1002:13d[ac]'; then MODEL="PS5 Pro"
elif has "$PCI" '1002:13db' || has "$USB" '0e8d:3603' || has "$PCI" '14c3:'; then MODEL="PS5 Slim"
elif has "$USB" '1286:2059' || has "$PCI" '1b4b:2b56'; then MODEL="PS5 (original)"
else MODEL="PS5 (unknown model)"; fi
GPU=$(grep -o -i -m1 '1002:13d[a-c]\|1002:13f[9a-e]\|1002:143f' <<< "$PCI")
HDMI=$(k | grep -o -m1 'HDMI IC Type \[[A-Z0-9]*\]' | tr -d '[]' | awk '{print $4}')
if has "$USB" '1286:2059' || has "$PCI" '1b4b:2b56'; then
  WIRELESS="NXP IW620 (Wi-Fi 1b4b:2b56, Bluetooth 1286:2059)"
else
  WID=$(grep -o -i -m1 '14c3:[0-9a-f]*' <<< "$PCI"); BID=$(grep -o -i -m1 '0e8d:36[0-9a-f]*' <<< "$USB")
  WIRELESS="MediaTek (Wi-Fi ${WID:-?}, Bluetooth ${BID:-?})"
fi
if [ -e /run/ostree-booted ]; then
  # bootc waits for its lock while an update downloads: never longer than this
  IMGREF=$(sudo timeout 20 bootc status --format=json 2>/dev/null | python3 -c 'import json,sys; s=json.load(sys.stdin)["status"]["booted"]["image"]; print(s["image"]["image"])' 2>/dev/null)
  INSTALL="bootc ${IMGREF:-?} ($(grep -m1 '^version=' /usr/share/ps5-bazzite-bootc/VERSION 2>/dev/null | cut -d= -f2))"
else
  INSTALL="not a bootc install: not supported"
fi
CON=$(for c in /sys/class/drm/card*-*; do [ "$(cat "$c/status" 2>/dev/null)" = connected ] && echo "${c##*/}" && break; done)
DNAME=$([ -n "$CON" ] && python3 -c "
e=open('/sys/class/drm/$CON/edid','rb').read()
for i in range(54,126,18):
    if e[i:i+3]==b'\0\0\0' and e[i+3]==0xfc: print(e[i+5:i+18].decode('ascii','replace').strip()); break
" 2>/dev/null)
# the CRTC that shows a picture: the first one in the list can be switched off (its mode is "", which read as ": 0Hz")
CRTC=$(sudo cat /sys/kernel/debug/dri/0/state 2>/dev/null | awk '/^crtc\[/ { if (m != "") exit; v = "" }
    /mode: "[^"]/ { n = $2; gsub(/"/, "", n); m = n " " $3 "Hz" }
    /vrr_enabled=/ { split($0, a, "="); v = a[2] }
    END { print m "|" v }')
MODE=${CRTC%%|*}; VRR=${CRTC#*|}
ROOT=$(lsblk -no tran "/dev/$(lsblk -no pkname "$(findmnt -no SOURCE /sysroot 2>/dev/null || findmnt -no SOURCE /)" 2>/dev/null | head -1)" 2>/dev/null | head -1)
WARM=$(journalctl -b -u ps5-wifi-repair --no-pager -o cat 2>/dev/null | grep -c 'after the warm reboot')
BTA=$(cat /sys/class/bluetooth/hci0/address 2>/dev/null || btmgmt info 2>/dev/null < /dev/null | awk '/addr /{print $2; exit}')
if [ -z "$BTA" ]; then BT="no adapter"
elif [ -e /etc/ps5-bazzite-deck/bt-address-off ] || { [ ! -e /etc/ps5-bazzite-deck/bt-address-on ] && ! lsusb 2>/dev/null | grep -q 0e8d:3605; }; then BT="$BTA (Linux-only address off)"
elif [ $(( 0x${BTA%%:*} & 2 )) -ne 0 ]; then BT="$BTA (Linux-only address applied)"
else BT="$BTA (Linux-only address NOT applied)"; fi
WIFI=$(nmcli -t -f TYPE,STATE device 2>/dev/null | grep -m1 '^wifi' | cut -d: -f2)
VUSE=$(k | grep -o -m1 'VRAM: [0-9]*M' | grep -o '[0-9]*')
VTXT=$(for d in /efi /boot/efi; do [ -f "$d/vram.txt" ] && { tr -d '[:space:]' < "$d/vram.txt"; break; }; done)
VSET=; [[ ${VTXT#0x} =~ ^[0-9a-fA-F]{1,12}$ ]] && VSET=$(( 16#${VTXT#0x} / 1048576 ))

C=; [ -t 1 ] && C=1
{
REL=$(sed -n 's/^deck=//p' /usr/share/ps5-bazzite-bootc/VERSION 2>/dev/null)
FH=; for h in /sys/class/hwmon/hwmon*; do [ "$(cat "$h/name" 2>/dev/null)" = ps5_fan ] && FH=$h && break; done
case "$(cat "$FH/pwm1_enable" 2>/dev/null)" in
  3) T=$(cat /sys/module/ps5_fan/parameters/target 2>/dev/null); [ "$T" = 0 ] && T="Sony's"; FAN="firmware control${T:+, target $T °C}" ;;
  2) FAN="kernel curve" ;; 1) FAN="manual" ;; 0) FAN="full speed" ;; *) FAN="?" ;;
esac
ST=$(cat "$FH/temp1_input" 2>/dev/null); [ -n "$ST" ] && FAN="$FAN, SoC $((ST / 1000)) °C"
P=/sys/module/hdmi/parameters; SW=
# kernels before hdmi.hdcp had a VRR, FRL and HDCP setting for each chip
if [ -e $P/hdcp ]; then HDMI_SET="frl_4k120 vrr"; else HDMI_SET="verde_frl verde_vrr"; fi
for f in verde_infoframes verde_deep_colour $HDMI_SET; do case "$(cat $P/$f 2>/dev/null)" in Y|1) SW="$SW $f=on" ;; esac; done
FIELDS=(
  "󱋩|Install|$INSTALL"  "󰏗|Release|${REL:-?}"  "|Kernel|$(uname -r)"
  "󰅐|Boot|$( [ "$WARM" -gt 0 ] && echo "warm reboot" || echo "cold start"), up $(uptime -p | sed 's/^up //')"  "-"
  "󰐔|Console|$MODEL${GPU:+ (GPU $GPU)}"  "󰡁|HDMI chip|${HDMI:-unknown (not logged this boot)}"
  "󰍹|Display|${DNAME:-?} on ${CON:-nothing connected}${MODE:+, $MODE}${VRR:+, VRR $VRR}"
  "󰍛|VRAM|${VUSE:-?} MB in use${VSET:+, vram.txt ${VSET} MB}$( [ -n "$VSET" ] && [ -n "$VUSE" ] && [ "$VSET" != "$VUSE" ] && echo " (applies at the next start with the loader)")"
  "󰋊|System on|${ROOT:-?}"  "-"
  "󰘚|Wireless|$WIRELESS"  "󰖩|Wi-Fi|${WIFI:-no Wi-Fi device}"  "󰂯|Bluetooth|$BT"  "󰈐|Fan|$FAN"
)
[ -n "$SW" ] && FIELDS+=("󰒓|Switches|${SW# }")
TMPD=$(mktemp -d); trap 'rm -rf "$TMPD"' EXIT
LOGOF=$TMPD/logo.txt
cat > "$LOGOF" << 'LOGO'

     $1%%%%%%%%%%%%%%%%%%%%
   $1%%%%%%%%%%%%%$2██$1%%%%%%%%%%%
  $1%%%%%%%%%%%%%%$2███████$1%%%%%%%%
  $1%%%%%%%%%%%%%%$2█████$1%$2███$1%%%%%$3###
  $1%%%%%%%%%%%%%%$2█████$1%$2████$1%%$3######
  $1%%%%%%%%%%%%%%$2█████$1%$2█████$1%$3#######
  $1%%%%%%%%%%%%%%$2█████$1%$2██████$3########
  $1%%%%%%%%%%%%%%$2█████$1%$2██████$3#########
  $1%%%%%%%%%%%%%%$2█████$3#$2██████$3#########
  $1%%%%%%%%%%%$2██$1%$2█████$3#$2███$3############
  $1%%%%%%%%$2█████$1%$2█████$3####$2██████$3######
  $1%%%%%$2█████$1%$3###$2█████$3#$2████$3####$2████$3###
   $1%%$2█████$1%%%$2██$3#$2█████$3#$2██$3##$2████████$3##
    $1%%%%$2███████$3#$2█████$3####$2██████$3####
     $1%%%%$3#$2█████$3#$2█████$3#$2██████$3######
      $1%$3###########$2███$3#$2███$3########
        $3#######################
          $3###################
              $3###########
LOGO
truncate -s -1 "$LOGOF"
if command -v fastfetch > /dev/null; then
  # the first block as fastfetch draws it, with Bazzite's layout and colours, and PS5 lines instead of the hardware ones
  # each value in a file of its own: fastfetch only cats a fixed path, so nothing in a value is interpreted
  printf '%s\n' "${FIELDS[@]}" | python3 -c '
import json, os, sys
d, logo = sys.argv[1], sys.argv[2]
mods = [{"type": "title", "key": " ", "color": {"user": "light_blue", "at": "white", "host": "magenta"}}, "break"]
for n, line in enumerate(sys.stdin.read().splitlines()):
    if line == "-":
        mods.append("break"); continue
    icon, key, value = line.split("|", 2)
    open(os.path.join(d, f"v{n}"), "w", encoding="utf-8").write(value)
    mods.append({"type": "command", "key": f" {icon} {key:<10}", "text": "cat " + os.path.join(d, f"v{n}")})
mods += ["break", {"type": "colors", "paddingLeft": 2, "symbol": "circle"}]
print(json.dumps({"logo": {"type": "file", "source": logo,
    "color": {"1": "94", "2": "97", "3": "95", "4": "0", "5": "8", "6": "55"}},
    "display": {"separator": "  ", "color": {"keys": "light_blue"}}, "modules": mods}, ensure_ascii=False))
' "$TMPD" "$LOGOF" > "$TMPD/report.jsonc"
  ACC=$(/usr/libexec/bazzite-bling-fastfetch 2>/dev/null)
  fastfetch --pipe "$([ -n "$C" ] && echo false || echo true)" ${ACC:+--color "$ACC"} -c "$TMPD/report.jsonc"
else
  for f in "${FIELDS[@]}"; do [ "$f" = - ] && { echo; continue; }; IFS='|' read -r _ n v <<< "$f"; printf '  %-11s %s\n' "$n" "$v"; done
fi
echo
echo "SUMMARY: $INSTALL | $MODEL | HDMI ${HDMI:-?} | ${WIRELESS%% (*} | ${DNAME:-?} ${MODE:-} | VRAM ${VUSE:-?}M | $(uname -r) | ${ROOT:-?}"

echo; echo "=== Variant (which console: paste the VARIANT line in the variant list)"
V=/sys/firmware/ps5; vr() { cat "$V/$1" 2>/dev/null || echo '?'; }
if [ -d "$V" ]; then
  echo "VARIANT: model=$(vr model) gpu=$(vr gpu_device)/$(vr gpu_revision) cpuid=$(vr cpuid) cpu_model=$(vr cpu_model) cpu_matches=$(vr cpu_matches) salina=$(vr salina) smu=$(vr smu_version) | $(uname -r)"
else
  echo "VARIANT: kernel without /sys/firmware/ps5 | gpu=${GPU:-?} cpu_model=$(grep -m1 '^model[[:space:]]*:' /proc/cpuinfo | awk '{printf "0x%02x", $3}') | $(uname -r)"
fi
echo "  model targets: $(systemctl list-dependencies --plain --no-pager ps5-console.target 2>/dev/null | grep -o 'ps5-[a-z]*\.target' | grep -v console | tr '\n' ' ')"
echo "  SoC and Sony functions (bus 0x20 and 0x40):"
lspci -n 2>/dev/null | awk '$1 ~ /^(0000:)?(20|40):/ {printf "    %s %s\n", $1, $3}'
k | grep -E 'ps5_tmr|TMR' | grep -E 'table at|protected|reclaim:' | last 12
# Corrected memory-controller records print as "PS5: corrected memory error ..." (kernel ps5.ras), everything else as
# Linux's "Machine Check: ... Bank N: STATUS". A record with 0xd8... status stands for more than one error.
MCE=$(k | grep -o -E 'Machine Check: [0-9a-f]+ Bank [0-9]+: [0-9a-f]+|corrected memory error, CPU [0-9]+ bank [0-9]+ status 0x[0-9a-f]+' |
      sed -E 's/.*[Bb]ank ([0-9]+):? (status )?(0x)?([0-9a-f]+)$/bank \1 status \4/')
echo "  machine-check records this boot: $(printf '%s' "$MCE" | grep -c .)"
[ -n "$MCE" ] && printf '%s\n' "$MCE" | sort | uniq -c | sed 's/^/   /'
UMC=$(for f in /sys/devices/system/machinecheck/machinecheck0/umc_*/misc_umc/error_count; do
        [ -r "$f" ] && [ "$(cat "$f")" != 0 ] && echo "${f%/misc_umc/error_count}" | sed "s|.*/||; s|$|=$(cat "$f")|"
      done | tr '\n' ' ')
echo "  memory-controller errors counted by hardware: ${UMC:-none}"
AER=$(for d in /sys/bus/pci/devices/*; do
        t=$(for x in correctable nonfatal fatal; do awk '/TOTAL/{print $2}' "$d/aer_dev_$x" 2>/dev/null || echo -; done | tr '\n' /)
        case $t in 0/0/0/|-/-/-/|//) ;; *) echo "${d##*/0000:}=${t%/}" ;; esac
      done | tr '\n' ' ')
echo "  PCIe AER errors (correctable/nonfatal/fatal): ${AER:-none}"

echo; echo "=== Bluetooth"
btmgmt info 2>/dev/null | grep -m2 -e 'addr ' -e 'current settings' | sed 's/^\s*/  /'
echo "  listening for paired controllers: $(bt_listens) ($(bluetoothctl devices Paired 2>/dev/null | grep -c '^Device') paired, $(bluetoothctl devices Connected 2>/dev/null | grep -c '^Device') connected; no is right when none is away)"
for u in ps5-bt-pro-addr ps5-bt-import ps5-bt-revive; do
  s=$(systemctl is-active "$u" 2>/dev/null)
  if [ "$s" = inactive ]; then
    if [ "$(systemctl show -p ExecMainStartTimestampMonotonic --value "$u" 2>/dev/null)" = 0 ]; then s="not run this boot"
    else s=$(systemctl show -p Result --value "$u" 2>/dev/null); fi
  fi
  echo "  $u: $s"; journalctl -b -u "$u" --no-pager -o cat 2>/dev/null | tail -3 | sed 's/^/    /'
done
echo "  kernel: $(k | grep -c -i 'tx timeout') command timeouts"
k | grep -i -e 'bluetooth' -e 'btusb' -e 'hci0' | grep -i -e error -e fail -e timeout -e 'not found' | last 10

echo; echo "=== Wi-Fi"
nmcli -t -f DEVICE,TYPE,STATE device 2>/dev/null | grep -v -e '^lo' -e p2p | sed 's/^/  /'
W=; for n in /sys/class/net/wl* /sys/class/net/mlan*; do [ -e "$n" ] && W=${n##*/} && break; done
[ -n "$W" ] && echo "  $W: driver $(basename "$(readlink -f "/sys/class/net/$W/device/driver")" 2>/dev/null), $(iw dev "$W" get power_save 2>/dev/null)"
if [ -n "$W" ]; then
  echo "  link: $(iw dev "$W" link 2>/dev/null | awk -F': ' '/^\t(freq|signal|rx bitrate|tx bitrate)/ { sub(/^\t/, "", $1); printf "%s%s %s", s, $1, $2; s = ", " } END { if (!s) printf "not connected" }')"
  GW=$(ip -4 route show default dev "$W" 2>/dev/null | awk '{ print $3; exit }')
  echo "  internet: $(nmcli networking connectivity check 2>/dev/null || echo '?'), router: $(if [ -z "$GW" ]; then echo 'no route'; elif ping -c 2 -W 1 -q "$GW" > /dev/null 2>&1; then echo 'answers'; else echo 'no answer'; fi)"
fi
# "unavailable" is also what a switched-off Wi-Fi shows
echo "  radio: $(nmcli radio wifi 2>/dev/null || echo '?'), rfkill: $(rfkill -rn -o TYPE,SOFT,HARD 2>/dev/null | awk '$1 == "wlan" { printf "soft %s, hard %s", $2, $3; f = 1; exit } END { if (!f) printf "no wlan entry" }')"
echo "  firmware: $(ls /etc/firmware/nxp/ /lib/firmware/nxp/pcieuartiw620_combo_v1.bin 2>/dev/null | tr '\n' ' ')"
# only for a reset of the module; size and checksum, never the file: it belongs to the console
echo "  Bluetooth firmware, for a module reset: $(f=$(ls /etc/firmware/ps5/iw620_bt.bin /lib/firmware/ps5/iw620_bt.bin 2>/dev/null | head -1); if [ -n "$f" ]; then echo "$(stat -c %s "$f") bytes, sha256 $(sha256sum "$f" | cut -c1-16)"; else echo 'not dumped by the loader'; fi)"
echo "  from the loader via the initrd (/run/ps5): $(if [ -d /run/ps5 ]; then sudo find /run/ps5 -type f 2>/dev/null | sed 's#^/run/ps5/##' | tr '\n' ' '; echo; elif [ "$WARM" -gt 0 ]; then echo 'nothing: a warm reboot does not go through the loader'; else echo 'nothing: loader older than v2.13'; fi)"
journalctl -b -u ps5-stage-firmware -u ps5-wifi-repair --no-pager -o cat 2>/dev/null | tail -4 | sed 's/^/  /'
k | grep -i -e moal -e mlan -e wlan -e mt79 -e iw620 -e 'cmd id' -e adma -e 'firmware' | grep -i -e fail -e error -e timeout -e 'already running' -e hung -e hang | last 10
[ -n "$W" ] && journalctl -b --no-pager -o short _TRANSPORT=kernel + _SYSTEMD_UNIT=NetworkManager.service 2>/dev/null |
  grep -E "kernel: $W: (deauth|disassoc|disconnect|[Cc]onnection to AP|associated)|\($W\): state change|NetworkManager state is now" |
  sed -E 's/^[A-Z][a-z]{2} +[0-9]+ ([0-9:]+) [^ ]+ /  \1 /' | tail -12

echo; echo "=== Ethernet"
E=; for n in /sys/class/net/*; do [ "$(basename "$(readlink -f "$n/device/driver")" 2>/dev/null)" = mts ] && E=${n##*/} && break; done
if [ -n "$E" ]; then
  echo "  $E: $(ethtool "$E" 2>/dev/null | awk -F': ' '/Speed|Duplex|Link detected/ { printf "%s%s %s", s, $1, $2; s = ", " }' | tr -d '\t')"
  echo "  failures and recoveries: $(ethtool -S "$E" 2>/dev/null | awk -F': ' '/irq_err|bad_len|timeout|fail|stuck|recover/ && $2 > 0 { printf "%s%s %s", s, $1, $2; s = ", " } END { if (!s) printf "none" }' | tr -s ' ')"
else
  echo "  no PS5 Ethernet interface"
fi
k | grep -E ' mts |mts: ' | grep -i -e fail -e error -e 'timed out' -e busy -e recover -e restarted -e stopped | last 10

echo; echo "=== Disc drive and SATA"
k | grep -E 'ahci_salina|SATA link|ata[0-9]+(\.00)?: .*(ATAPI|SATA)' | last 8

echo; echo "=== USB"
grep -v 'root hub' <<< "$USB" | sed 's/^/  /'
k | grep -E 'usb [0-9]+-[0-9.]+:' | grep -i -E 'error|reset|disconnect|-71|descriptor read|over-current' | last 10

echo; echo "=== Display"
P=/sys/module/hdmi/parameters
[ -e $P/verde_infoframes ] && echo "  VERDE switches: verde_infoframes=$(cat $P/verde_infoframes) verde_deep_colour=$(cat $P/verde_deep_colour) $(for f in $HDMI_SET; do printf '%s=%s ' "$f" "$(cat $P/$f 2>/dev/null)"; done)rgb_range=$(cat $P/rgb_range)"
for c in /sys/class/drm/card*-*; do [ -f "$c/status" ] && echo "  ${c##*/}: $(cat "$c/status")$( [ "$(cat "$c/status")" = connected ] && echo ", modes: $(sort "$c/modes" | uniq -c | awk '{printf "%s(%s) ", $2, $1}')")"; done
k | grep -e 'hdmi' -e 'PS5 VRR' -e 'FRL' -e 'EDID' -e 'ALLM' | grep -v -e 'switched on' | last 25
echo "  counts: EDID announcements $(k | grep -ciE 'got real (hdmi )?edid'), re-arms $(k | grep -c 're-arm #'), ignored EDIDs $(k | grep -c 'EDID announcement')"
[ -n "$CON" ] && echo "  EDID: $(sudo cat "/sys/class/drm/$CON/edid" 2>/dev/null | edid 2>/dev/null)"

echo; echo "=== GPU"
if [ -x /usr/bin/ps5-clockgate-check ]; then
  echo "  GFX clock-gating diagnostics (recorded boot evidence):"
  sudo timeout 30 /usr/bin/ps5-clockgate-check --report | sed 's/^/    /'
  [ "${PIPESTATUS[0]}" = 0 ] || echo "    clock-gating diagnostics unavailable"
else
  echo "  GFX clock-gating diagnostics: not installed"
fi
k | grep -i -e 'ring .* timeout' -e 'page fault' -e 'gpu reset' -e 'wedged' -e 'amdgpu.*error' | last 8
if [ "$MODEL" = "PS5 Pro" ]; then
  echo "  compute units: $(k | grep -o -m1 'active_cu_number [0-9]*' | awk '{print $2}')"
  echo "  Viola firmware loaded: $(k | grep -qi 'using Viola firmware' && echo yes || echo no), SMU: $(k | grep -qi 'SMU is initialized successfully' && echo up || echo down)"
  k | grep -i -e 'ps5-gpufreq' -e 'mp1fw_sendmsg' | last 5
fi
k | grep -o -m2 -e 'VRAM: [0-9]*M.*' -e 'GTT: [0-9]*M.*' | sed 's/^/  /'
journalctl -b -u ps5-first-boot --no-pager -o cat 2>/dev/null | tail -3 | sed 's/^/  /'
if [ -x /usr/bin/ps5-perf ]; then
  sudo /usr/bin/ps5-perf status | sed 's/^/  /'
elif command -v ps5-perf >/dev/null; then
  ps5-perf status | sed 's/^/  /'
fi
echo "  Telemetry admission (boot log; absent does not mean unsupported):"
ADM=$(k | grep -E 'Oberon telemetry: (profile-candidate |reporting (start|restart) acknowledged|admission result=|unsupported SMU firmware |unsupported platform |SMU firmware 0x[0-9a-f]* not seen before|platform=viola |start stage=|resume start refused:|stop failed:)' | last 16)
if [ -n "$ADM" ]; then sed 's/^/    /' <<< "$ADM"; else echo "    no matching messages"; fi
RAILS=; RAIL_COUNT=0; for h in /sys/class/hwmon/hwmon*; do
  if [ "$(cat "$h/name" 2>/dev/null)" = oberon_rails ]; then RAILS=$h; RAIL_COUNT=$((RAIL_COUNT+1)); fi
done
if [ "$RAIL_COUNT" -gt 1 ]; then echo "  Electrical provider: ambiguous ($RAIL_COUNT instances)"; RAILS=; fi
if [ -n "$RAILS" ]; then
  echo "  Electrical provider: present (GPU and CPU rails; not total console power)"
  telemetry_numeric() {
    local path=$1 label=$2 unit=$3 value
    if [ ! -e "$path" ]; then printf '    %s: not exposed\n' "$label"
    elif value=$(timeout 2 cat "$path" 2>/dev/null) && [[ "$value" =~ ^[0-9]+$ ]]; then
      printf '    %s: %s %s\n' "$label" "$value" "$unit"
    else printf '    %s: unavailable\n' "$label"; fi
  }
  telemetry_numeric "$RAILS/power1_input" 'GPU rail live power' uW
  telemetry_numeric "$RAILS/in0_input" 'GPU rail live voltage' mV
  telemetry_numeric "$RAILS/curr1_input" 'GPU rail live current' mA
  telemetry_numeric "$RAILS/power2_input" 'CPU rail live power' uW
  telemetry_numeric "$RAILS/in1_input" 'CPU rail live voltage' mV
  telemetry_numeric "$RAILS/curr2_input" 'CPU rail live current' mA
  echo "    Sequential observations, not simultaneous power measurements."
  if [ -e "$RAILS/telemetry_peak_raw" ]; then
    echo "  Firmware maximum candidates: explicit root-only diagnostic available; not sampled by ps5-report"
  else echo "  Firmware maximum candidates: not exposed"; fi
else echo "  Electrical provider: unavailable (see admission above)"; fi
# The CPU rail's energy counter, where MangoHud and btop read CPU power: its average over one second.
ZONE=; for z in /sys/class/powercap/*; do [ "$(cat "$z/name" 2>/dev/null)" = package-0 ] && ZONE=$z && break; done
if [ -z "$ZONE" ]; then echo "  CPU energy counter: not exposed"
elif E0=$(cat "$ZONE/energy_uj" 2>/dev/null) && T0=$(date +%s%N) && sleep 1 && E1=$(cat "$ZONE/energy_uj" 2>/dev/null) && T1=$(date +%s%N); then
  echo "  CPU energy counter: $(((E1 - E0) * 1000000 / (T1 - T0))) mW over one second"
else echo "  CPU energy counter: no reading right now"; fi
# The measured GPU clock (freq1_input), beside what Linux asked the SMU for. In boost the SMU picks the clock itself.
GCLK=; for h in /sys/class/hwmon/hwmon*; do [ "$(cat "$h/name" 2>/dev/null)" = amdgpu ] && GCLK=$h/freq1_input && break; done
if [ ! -e "$GCLK" ]; then echo "  GPU clock: no measured value exposed"
elif HZ=$(timeout 2 cat "$GCLK" 2>/dev/null) && [[ "$HZ" =~ ^[0-9]+$ ]]; then echo "  GPU clock: $((HZ / 1000000)) MHz, as the SMU reports it"
else echo "  GPU clock: no reading right now"; fi
sudo -n cat /sys/kernel/debug/ps5_mp1/clock_policy 2>/dev/null | awk '
  {v[$1]=$2}
  END {
    if (!("gpu_requested_mhz" in v)) exit
    if (v["owner"] == "boost") print "    boost: the SMU sets the clock, Linux requests none"
    else print "    requested by Linux: " (v["gpu_requested_mhz"] ? v["gpu_requested_mhz"] " MHz" : "nothing accepted yet")
    if ("gfx_clock_last_mhz" in v) print "    last sample: " v["gfx_clock_last_mhz"] " MHz, " v["gfx_clock_last_age_ms"] " ms old"
    print "    samples " v["gfx_clock_samples"] ", refused " v["gfx_clock_rejected"] ", out of range " v["gfx_clock_out_of_range"] ", busy with no recent sample " v["gfx_clock_busy_misses"]
    if (v["gfx_clock_out_of_range"]) print "    last out-of-range value: " v["gfx_clock_last_out_of_range_mhz"] " MHz"
    if (v["gfx_clock_blocked"]) print "    readings stopped: the SMU mailbox failed"
  }'
MCLK=${GCLK%freq1_input}freq2_input
if [ ! -e "$MCLK" ]; then echo "  Memory clock: no measured value exposed"
elif HZ=$(timeout 2 cat "$MCLK" 2>/dev/null) && [[ "$HZ" =~ ^[0-9]+$ ]]; then echo "  Memory clock: $((HZ / 1000000)) MHz, measured ($([ "$(cat /sys/firmware/ps5/model 2>/dev/null)" = pro ] && echo 2250 || echo 1750) nominal)"
else echo "  Memory clock: no reading (counter not running)"; fi
# What the memory controllers moved in one second: two counters per channel, 32 bytes a count (PS5_UMC_PERFMON_EVENT_* in
# <linux/ps5/soc.h>). A channel can't reach 2^32 counts in that time, so the low words are enough.
umc_traffic() {
  local regs=/sys/kernel/debug/ps5_umc/registers a b i n=0 rd=0 wr=0 x y
  mapfile -t a < <(sudo -n cat $regs 2>/dev/null); sleep 1; mapfile -t b < <(sudo -n cat $regs 2>/dev/null)
  for i in "${!a[@]}"; do
    read -ra x <<< "${a[i]}"; read -ra y <<< "${b[i]}"
    [ "${x[*]:3:3}" = "82000000 80000126 80000226" ] && [ "${y[*]:0:2}" = "${x[*]:0:2}" ] || continue
    [[ "${x[13]}${x[15]}${y[13]}${y[15]}" =~ ^[0-9a-f]+$ ]] && (( y[2] > x[2] )) || continue
    # counts x 32 bytes / ns = GB/s; in MB/s to stay in whole numbers
    rd=$((rd + ((0x${y[13]} - 0x${x[13]}) & 0xffffffff) * 32000 / (y[2] - x[2])))
    wr=$((wr + ((0x${y[15]} - 0x${x[15]}) & 0xffffffff) * 32000 / (y[2] - x[2])))
    n=$((n + 1))
  done
  if [ $n = 0 ]; then echo "  Memory traffic: no reading"
  else printf '  Memory traffic: %d.%d GB/s read, %d.%d GB/s written, over 1 s on %d channels (about 446 GB/s at most in all)\n' \
    $((rd / 1000)) $((rd % 1000 / 100)) $((wr / 1000)) $((wr % 1000 / 100)) $n; fi
}
# the Pro's counters sit elsewhere and what one count stands for is not known there
[ -e "$MCLK" ] && [ "$(cat /sys/firmware/ps5/model 2>/dev/null)" != pro ] && umc_traffic
if [ -n "$FH" ]; then
  PWM=$(timeout 2 cat "$FH/pwm1" 2>/dev/null)
  if [[ "$PWM" =~ ^[0-9]{1,3}$ ]] && (( 10#$PWM <= 255 )); then
    printf '  Fan duty: %s/255 (%s%%), not RPM\n' "$PWM" "$(awk -v p="$PWM" 'BEGIN {printf "%.1f", p*100/255}')"
  else echo "  Fan duty: unavailable"; fi
  [ -e "$FH/fan1_input" ] && echo "  Tachometer attribute present (not sampled)" || echo "  Tachometer attribute not observed"
fi
IDLE=$(cat /sys/devices/system/cpu/cpuidle/current_driver 2>/dev/null)
STATES=$(for s in /sys/devices/system/cpu/cpu0/cpuidle/state*; do
  [ -r "$s/name" ] && printf '%s%s ' "$(cat "$s/name")" "$([ "$(cat "$s/disable" 2>/dev/null)" = 1 ] && echo '(off)')"; done)
echo "  CPU idle: driver ${IDLE:-unavailable}, states ${STATES:-none}"
command -v ps5-directmesh >/dev/null && echo "  $(ps5-directmesh status)"
S=$(cat /sys/module/amdgpu/parameters/ps5_scanout_segment 2>/dev/null)
echo "  Framebuffer segment (amdgpu.ps5_scanout_segment): ${S:-not in this kernel} MiB"
grep -h '^PS5_SCANOUT' /sys/kernel/debug/dri/*/amdgpu_vram_mm 2>/dev/null | sed 's/^/    /'
echo "  Memory: $(grep -o '\[[a-z]*\]' /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null) huge pages, GTT $(($(cat /sys/module/ttm/parameters/pages_limit 2>/dev/null || echo 0) / 262144)) GiB, swap $(swapon --show=NAME,SIZE --noheadings 2>/dev/null | tr -s ' ' | tr '\n' ',' | sed 's/,$//')"
thp_sizes() { for d in /sys/kernel/mm/transparent_hugepage/hugepages-*kB; do [ -r "$d/$1" ] || continue; s=$(grep -o '\[[a-z_]*\]' "$d/$1"); [ "$s" = "[never]" ] || echo "${d##*hugepages-}$s"; done | sort -n | tr '\n' ' '; }
echo "  Huge page sizes (mTHP): anon $(thp_sizes enabled)| shmem $(thp_sizes shmem_enabled)"
echo "  HDMI: $(cd /sys/module/hdmi/parameters 2>/dev/null && { [ -e hdcp ] && set -- hdcp vrr frl_4k120 || set -- verde_hdcp flava3_hdcp; for f; do printf '%s=%s ' "$f" "$(cat "$f" 2>/dev/null)"; done; })audio_channels=$(cat /sys/module/hdmi/parameters/audio_channels 2>/dev/null) frl_yuv420=$(cat /sys/module/hdmi/parameters/frl_yuv420 2>/dev/null) frl_yuv422=$(cat /sys/module/hdmi/parameters/frl_yuv422 2>/dev/null) short_setup=$(cat /sys/module/hdmi/parameters/short_setup 2>/dev/null) vrr_live=$(cat /sys/module/hdmi/parameters/vrr_live 2>/dev/null) ps5_live_hdr=$(cat /sys/module/amdgpu/parameters/ps5_live_hdr 2>/dev/null)"
k | grep -o -e 'HDCP mode [0-3] (SMU firmware.*' -e '4K120 as 4:2:0 refused.*' | sort -u | sed 's/^/  HDMI: /'
# tsc=nowatchdog and the black screen at boot it brought (kernel/patches/60-display/ps5-display.patch)
echo "  Timers: clocksource $(cat /sys/devices/system/clocksource/clocksource0/current_clocksource 2>/dev/null), high resolution $(sudo grep -m1 'hres_active' /proc/timer_list 2>/dev/null | grep -q ': *1' && echo on || echo off)"
echo "  Boot picture:"
k | grep -e 'display clock divider' -e 'underflowing' -e 'off/on failed' | last 6
k | grep -e 'RTC' -e 'ps5_rtc' | last 3
# a start that stayed black is reported from the next one
PREV=$(sudo journalctl -k -b -1 --no-pager -o cat 2>/dev/null | grep -e 'underflowing' -e 'off/on failed' | tail -4)
[ -n "$PREV" ] && { echo "  the start before this one:"; sed 's/^/    /' <<< "$PREV"; }

if [ -e /run/ostree-booted ]; then
  echo; echo "=== bootc"
  sudo timeout 20 bootc status 2>/dev/null | sed 's/^/  /' | head -20
  [ "$(systemctl is-enabled greenboot-set-rollback-trigger.service 2>/dev/null)" = masked ] &&
    echo "  greenboot-set-rollback-trigger is masked: updates fail to stage, run the fix in the v2.7 notes"
  sed 's/^/  /' /usr/share/ps5-bazzite-bootc/VERSION 2>/dev/null
  # Bazzite's own versions of what most reports touch, to tell its updates from ours
  echo "  base: $(rpm -q --qf '%{NAME} %{VERSION}\n' gamescope mesa-vulkan-drivers NetworkManager wpa_supplicant linux-firmware steamos-manager 2>/dev/null | grep -v 'not installed' | awk '!seen[$0]++' | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
  journalctl -b -u ps5-bootc-sync -u ps5-grow-root --no-pager -o cat 2>/dev/null | tail -4 | sed 's/^/  /'
fi

echo; echo "=== Changed on this console"
# what is not the image's own: it decides whether a problem is ours to find
kargs /usr/lib/bootc/kargs.d /proc/cmdline 2>/dev/null
FOREIGN=$(for m in $(cut -d' ' -f1 /proc/modules); do modinfo -n "$m" > /dev/null 2>&1 || printf '%s ' "$m"; done)
echo "  kernel modules from outside the image: ${FOREIGN:-none}  (taint $(cat /proc/sys/kernel/tainted 2>/dev/null))"
SVC=$(for u in ps5fan.service ps5boost.service; do [ "$(systemctl is-enabled "$u" 2>/dev/null)" = enabled ] && printf '%s ' "$u"; done)
echo "  ps5-linux-tools services (a second fan and CPU control): ${SVC:-none}"
LAYERED=$(timeout 20 rpm-ostree status -b 2>/dev/null | grep -iE 'LayeredPackages|LocalPackages' | sed 's/^ *//' | tr '\n' ' ')
echo "  packages added with rpm-ostree: ${LAYERED:-none}"
# tuned and Steam's Wi-Fi settings rewrite these two themselves
ETC=$(for f in /etc/modprobe.d/*.conf /etc/NetworkManager/conf.d/*.conf; do
    case "$f" in */tuned.conf|*/99-valve-wifi-backend.conf) continue ;; esac
    [ -f "$f" ] && ! cmp -s "$f" "/usr$f" && printf '%s ' "$f"
done)
echo "  driver and network settings changed in /etc: ${ETC:-none}"

echo; echo "=== System"
echo "  cmdline: $(cat /proc/cmdline)"
echo "  SELinux: $(getenforce 2>/dev/null || echo 'not in this kernel')$([ -e /var/lib/ps5-bazzite-deck/selinux-labeled-2 ] && echo ', labelled'), root: $(findmnt -no FSTYPE / 2>/dev/null)$(grep -qs composefs /proc/mounts && echo ' (composefs)')"
echo "  session: $(pgrep -a gamescope | head -1 | cut -c1-80)$(pgrep -a startplasma | head -1 | cut -c1-60)"
# Game Mode falling back to the desktop: what crashed since the start, and gamescope's last complaints
CRASHED=$(sudo coredumpctl -q --no-pager -S "$(uptime -s)" -F COREDUMP_EXE 2>/dev/null | sed 's#.*/##' | sort | uniq -c | sort -rn | head -5 | awk '{printf "%s%s (%d)", (NR > 1 ? ", " : ""), $2, $1}')
echo "  crashed since the start: ${CRASHED:-none}"
sudo journalctl -b "_UID=$(id -u)" --no-pager -o cat 2>/dev/null | grep -i gamescope | grep -iE 'error|fail|abort|crash|segfault' | tail -6 | sed 's/^/  gamescope: /'
echo "  boot: $(systemd-analyze 2>/dev/null | head -1)"
systemctl --failed --no-legend 2>/dev/null | head -8 | sed 's/^/  failed: /'
telemetry_collect
} < /dev/null 2>&1 | tee "$OUT.tmp"   # btmgmt and friends read stdin: they would eat pasted lines
# never the unfiltered copy: a failed filter saves nothing rather than the addresses
mask < "$OUT.tmp" > "$OUT" && [ -s "$OUT" ] || { rm -f "$OUT"; echo "could not hide the addresses: nothing saved, copy the text above instead"; }
rm -f "$OUT.tmp"
echo; echo "saved to $OUT (paste the SUMMARY line in the tester list, the whole file in bug reports; the file hides your display's serial number and the last half of each Bluetooth or network address)"
