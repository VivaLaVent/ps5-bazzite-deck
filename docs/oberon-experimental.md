# Oberon experimental integration

## Scope

Experimental PS5 platform and power-management integration for Linux 7.3.8. The four subsystem patches follow the existing kernel patch series. Build and release through the normal repository workflows. The implementation is not stable hardware qualification.

## Default policy and user choice

On boot, the existing `ps5-perf` service selects `oberon` / `simple_ondemand` with CPU boost permitted, if checked `oberon_supported=Y`, the policy is ready, no explicit preference exists, and the CPU governor is still the compiled default `schedutil`. A saved mode is restored first. An explicit conventional `cpufreq.default_governor` or an already selected non-default governor is respected. `ENABLED=0` or `CPU_BOOST=0` in the existing perf.conf suppresses the automatic selection. A successful boot selection is recorded once per boot; a failed initialization can be retried. `apply` does not enforce a governor. On supported hardware, use `ps5-perf mode` to change policy now, `save` to retain the preference, and `forget` to return to the distribution default at the next boot. Existing legacy `on`, `off`, `apply`, and Pro boost commands remain available. `on` enables boot opt-in and immediately restores boost permission if a healthy Oberon governor is already selected. It does not force a conventional governor into Universal Mode; use `mode universal` explicitly. `off` opts out at the next boot. Pro and older kernels retain the old implementation. A candidate with an unavailable/faulted capability is routed to read-only diagnostics, not legacy boost writes; actual mode changes remain blocked. The boot service orders itself after the standard debugfs mount, with bounded readiness checks and clear failure messages. SELinux remains enforcing. No new user-facing command, daemon, or timer. The existing `ps5-report` collects `ps5-perf status` with sudo where the image utility exists, so the report includes clock ownership, capability, fault status and power settings; it also reports the CPU idle driver and available states.

Original 13fb revision 0 is the previously tested hardware. All known non-Pro PS5 IDs (13fb, 13fc, 13db), regardless of PCI revision, are candidates for the default Oberon governor, checked automatic BOOST, actual GPU clock and fan aliases, checked RLC transactions, SDMA MGCG and ACPI C1. Individual IP checks, platform identity, ACPI table validation and existing initialization/error checks still apply. The new governor and BOOST policy exclude both Pro IDs (13da, 13dc). The HDP v5.0 host-cache bypass is independently eligible on all five PS5 IDs, including Viola; it requires the Cyan Skillfish HDP backend, identity IOMMU domain, VRAM-backed GART and normal hardware access. Flush/invalidate and readback remain in place. No generic AMD GPU policy change.

Rail monitoring and adaptive power become available on non-Pro hardware only after the existing exact SMU/interface profile, idle-report and acknowledged-start checks and successful hwmon registration; feedback checks still govern adjustments. An unqualified firmware profile retains stock-only BOOST; adaptive allowance control requires the qualified rail feedback profile. Every rail-qualified Fat/Slim board, regardless of PCI revision, has the same optional 60-225 W experimental operator range. The default is 173 W. Explicitly saved allowances within the hardware-qualified range, including above-stock values, are restored at boot. The existing board-specific temperature margins for new BOOST admission and adaptive targets are retained; they are not retention thresholds for an active BOOST session. No above-stock setting is enabled by default. `mp1.oberon_graphics_limit_mw` reports the read-only ceiling; `ps5-perf gpu-watts` respects it. No new required arguments or firmware operations. These are compatibility changes, not cross-variant runtime qualification.

## Firmware ownership and legacy clock regulation

During acknowledged BOOST ownership, ordinary HOST integral GPU clock regulation is not run, even if adaptive power regulation is unavailable or deferred. The legacy regulator remains active under HOST ownership, including conventional modes and automatic idle operation. The existing checked ownership transition, explicit GPU constraints and firmware fault handling remain. The experimental Linux temperature-triggered BOOST exit is removed. The conventional HOST thermal limiter and existing temperature margin for new BOOST entry remain. The worker samples ownership before deciding; final GPU clock requests are still serialized and checked by MP1. This policy requires hardware qualification.

## Kernel arguments: review of live defaults

| Argument | Disposition |
| --- | --- |
| `rootwait`, `console=ttyTitania0`, `console=tty0` | Retain boot and console defaults |
| `quiet`, `plymouth.ignore-serial-consoles` | Retain boot presentation |
| `mitigations=off` | Existing upstream policy, unchanged; not a new Oberon requirement |
| `idle=halt` | Retire on new image; prevents ACPI per-CPU idle registration |
| `preempt=full`, `tsc=nowatchdog` | Retain upstream scheduler/timekeeping defaults |
| `firmware_class.path=/etc/firmware` | Retain firmware loading |
| `ttm.pages_limit=2621440` | Retain existing memory policy |
| `transparent_hugepage=always`, `transparent_hugepage_shmem=within_size` | Retain existing THP policy |
| `thp_anon=16K-2M:inherit`, `thp_shmem=8K-2M:inherit` | Retain existing size policy |
| `init_on_alloc=0` | Existing upstream policy, unchanged |
| `rhgb`, `console=ttyS0` | Inherited or loader-provided; preserve |
| `root=`, `boot=`, `ostree=` | Deployment-specific; never rewrite with historical values |
| `amdgpu.ps5_cu_unlock`, `amdgpu.ps5_scanout_segment`, `init_on_free`, `mem_sleep_default` | Do not introduce or remove existing user choices as part of this release |
| `cpufreq.default_governor=oberon` | Retire historical test override; select through checked boot policy instead |
| Other `cpufreq.default_governor=` values | Preserve explicit preference |
| `mp1.oberon_mbox_stats` | Supported optional diagnostics, default off |
| `mp1.oberon_adaptive_power`, `mp1.oberon_boost_target_c`, `mp1.oberon_graphics_max_mw` | Existing qualified-hardware runtime interface; no required new boot arguments |

Retire the obsolete activation keys listed in the installed `retired-kargs.json`. The old mailbox-statistics spelling is removed, not silently converted into enabled statistics. No wildcard deletion of unrelated settings, and no global deduplication of unrelated parameters (some are intentionally repeatable). The existing synchronization helper filters the current loader command line and deployment defaults when the **target deployment** carries the retirement policy. Older rollback deployments and their manual recovery files are left intact. The existing restoration service deletes all retired occurrences from the current default deployment and checks readback; it defers if a different deployment is staged. The first upgrade from an older image may require an additional reboot if the older synchronization utility carried a stale argument forward. The kernel builder also strips `idle=halt` from its boot command line. Fresh image defaults no longer supply it. M.2 installation retains its existing root-rewrite and synchronization path; no unrelated installer change.

## Qualification and known limitations

- Earlier kernel testing on original PS5 demonstrated ordinary gameplay, GPU/CPU rail telemetry, fan telemetry, automatic ownership transitions and ACPI POLL/C1 registration after removing `idle=halt`. The final integration must be qualified separately. User-observed settled idle: roughly 1 W CPU rail, 6 W GPU rail in Oberon mode; not a matched total-console benchmark.
- Independent qualification of native thermal behaviour during BOOST, intermittent rail samples, Wi-Fi latency QoS, recurring MCE bank 15/17/23 events, long-duration above-stock testing and Slim/Pro shared driver regression testing remain outstanding. No RAM reclamation, loader changes, physical suspend changes or new performance research are in this integration.
- Boot default selection, migration and real image persistence are new image-side changes; offline mock tests are not hardware qualification. Removing `idle=halt` globally from new image defaults changes boot configuration on Pro too; its idle behaviour must be checked separately. The hardware-gated ACPI patch still requires the full FADT/MADT match. Keep the old deployment available. Image/kernel pinning and release scheduling are managed by the maintainer; this patch assumes the matching kernel and image are shipped together. No pin or workflow changes.
- Final release build must use normal project CI; check fresh install, upgrade with duplicate retired arguments, rollback, supported and unsupported governor selection, saved conventional mode, and real image boot.

## BOOST thermal policy and service integration

During acknowledged BOOST, valid temperature samples feed adaptive allowance regulation when enabled and supported. A failed read skips allowance adjustment and withholds fresh HOST admission. Existing temperature margins for new BOOST admission, conventional HOST thermal regulation, firmware settings, fan control and checked ownership/fault handling are unchanged. Active BOOST retention is governed by the GPU policy lease. Fixed allowance operation depends on native cooling and firmware protection, which have not been independently qualified on every board. Above-stock entry is staged from stock; above-stock operation remains experimental.

When selecting Oberon through `ps5-perf`, the utility runtime-masks and stops TuneD and tuned-ppd, checks the resulting service state, and records its own masks and previous running state. Conventional mode selection restores the owned runtime masks and previously running services. Existing administrator masks and persistent enablement are preserved. Failed restoration is reported and can be retried by selecting a conventional mode again. TuneD can apply its normal profile after restoration. External sysfs governor writes do not invoke these service transitions; use `ps5-perf mode` for integrated mode selection. Live image service interactions require testing.

## Command-line usage

| Command | Purpose |
| --- | --- |
| `sudo ps5-perf status` | Current policy, clock ownership, allowance and fan duty |
| `sudo ps5-perf raw` | Kernel policy diagnostics |
| `ps5-perf fan` | PWM duty, not measured RPM |
| `sudo ps5-perf mode universal` | Automatic Oberon governor |
| `sudo ps5-perf mode host-balanced` | Conventional schedutil and simple_ondemand |
| `sudo ps5-perf mode host-performance` | Conventional performance governors |
| `sudo ps5-perf gpu-watts 173` | Stock requested graphics allowance on qualified hardware |
| `sudo ps5-perf adaptive on` | Enable adaptive allowance regulation |
| `sudo ps5-perf adaptive off` | Fixed allowance mode |
| `sudo ps5-perf target 85` | Adaptive target, adjustable 70-85 C |
| `sudo ps5-perf save` | Persist settings within the hardware-qualified range |
| `sudo ps5-perf restore` | Restore saved settings |
| `sudo ps5-perf forget` | Clear saved preferences without changing runtime settings |
| `ps5-perf off` / `ps5-perf on` | Disable or enable automatic configuration at subsequent boots |

The requested graphics allowance is not measured rail power. Actual BOOST admission depends on workload and readiness. Changes are applied through the checked kernel policy, not necessarily at the instant the command returns. Above-stock allowances remain experimental and can be explicitly persisted with `save`. Both save and restore validate the requested allowance against the current kernel ceiling; an incompatible saved configuration is rejected before settings are applied. Use `forget` to remove the preference and return to the distribution default at the next boot. Use the matching image and kernel; diagnostics from older kernels may report a protective state that prevents a mode change.
