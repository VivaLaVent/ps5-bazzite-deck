# Oberon experimental integration

## Scope and provenance

This is an experimental Linux 7.3.8 integration, not a stable hardware qualification. The four kernel patches are derived from those compiled in Build Fix 2 (kernel source commit `a38a30563b2666ccd27734a66492483bde7981f3`, tree `7b8e706ef611e254746a06200f0f5cc27367f052`). The tested project baseline is `a61ca6c1c8b956968df466c3cd8702b72a00b2ea`. Upstream `7b7e62476b1f5c0b0c20a5cbad6978ea7f983fbc` differs only in loader work and its documentation, outside these patches. Existing kernel patch ordering is retained; the four Oberon subsystem patches follow it. The normal repository build and release workflows remain authoritative.

The old 29-patch stack, research GART allocator, private build scripts, source snapshots, RPMs, collectors and old C-series naming are not included in the active codebase. The original four patches contained 4,647 physical diff lines including context. The compatibility follow-up broadens feature eligibility without removing error handling. The Fix 2 HDP dependency correction is included; the follow-up itself has not yet been compiled or hardware-tested.

## Default policy and user choice

On boot, the existing `ps5-perf` service selects `oberon` / `simple_ondemand` with CPU boost permitted, if checked `oberon_supported=Y`, the policy is ready, no explicit preference exists, and the CPU governor is still the compiled default `schedutil`. A saved mode is restored first. An explicit conventional `cpufreq.default_governor` or an already selected non-default governor is respected. `ENABLED=0` or `CPU_BOOST=0` in the existing perf.conf suppresses the automatic selection. The boot attempt is once per boot; `apply` is not a governor enforcement mechanism. On supported hardware, use `ps5-perf mode` to change policy now, `save` to retain the preference, and `forget` to return to the distribution default at the next boot. Existing legacy `on`, `off`, `apply`, and Pro boost commands remain available. `on` enables boot opt-in and immediately restores boost permission if a healthy Oberon governor is already selected. It does not force a conventional governor into Universal Mode; use `mode universal` explicitly. `off` opts out at the next boot. Pro and older kernels retain the old implementation. A candidate with an unavailable/faulted capability is routed to read-only diagnostics, not legacy boost writes; actual mode changes remain blocked. The boot service orders itself after the standard debugfs mount, with bounded readiness checks and clear failure messages. SELinux remains enforcing. No new user-facing command, daemon, or timer. The existing `ps5-report` collects `ps5-perf status` with sudo where the image utility exists, so the report includes clock ownership, capability, fault status and power settings; it also reports the CPU idle driver and available states.

Original 13fb revision 0 is the previously tested hardware. All known non-Pro PS5 IDs (13fb, 13fc, 13db), regardless of PCI revision, are candidates for the default Oberon governor, checked automatic BOOST, actual GPU clock and fan aliases, checked RLC transactions, SDMA MGCG and ACPI C1. Individual IP checks, platform identity, ACPI table validation and existing initialization/error checks still apply. The new governor and BOOST policy exclude both Pro IDs (13da, 13dc). The HDP v5.0 host-cache bypass is independently eligible on all five PS5 IDs, including Viola; it requires the Cyan Skillfish HDP backend, identity IOMMU domain, VRAM-backed GART and normal hardware access. Flush/invalidate and readback remain in place. No generic AMD GPU policy change.

Rail monitoring and adaptive power become available on non-Pro hardware only after the existing exact SMU/interface profile, idle-report and acknowledged-start checks and successful hwmon registration; feedback checks still govern adjustments. An unqualified firmware profile retains stock-only BOOST and the existing thermal limiter. Every rail-qualified Fat/Slim board, regardless of PCI revision, has the same optional 60-225 W experimental operator range. The default is 173 W, and above-stock settings are not saved by ps5-perf. The higher adaptive thermal retention boundary is independently qualified: the previously tested original board retains its existing adaptive thermal policy, while other boards retain at most the legacy 85 C boundary. No above-stock setting is enabled by default. `mp1.oberon_graphics_limit_mw` reports the read-only ceiling; `ps5-perf gpu-watts` respects it. No new required arguments or firmware operations. These are compatibility changes, not cross-variant runtime qualification.

The test installer's `/usr/local/bin/ps5-perf` shadows the image's `/usr/bin/ps5-perf`; when testing the final image, explicitly invoke `/usr/bin/ps5-perf` and remove or archive the temporary test override only after checking its identity. The boot service calls `/usr/bin/ps5-perf` directly. Unmask `ps5-kargs-restore.service` on private test installations if it was masked during diagnosis; the release does not mask it.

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

Retire the obsolete C-series activation keys listed in the installed `retired-kargs.json`. The old mailbox-statistics spelling is removed, not silently converted into enabled statistics. No wildcard deletion of unknown R-series or upstream settings, and no global deduplication of unrelated parameters (some are intentionally repeatable). The existing synchronization helper filters the current loader command line and deployment defaults when the **target deployment** carries the retirement policy. Older rollback deployments and their manual recovery files are left intact. The existing restoration service deletes all retired occurrences from the current default deployment and checks readback; it defers if a different deployment is staged. The first upgrade from an older image may require an additional reboot if the older synchronization utility carried a stale argument forward. The kernel builder also strips `idle=halt` from its boot command line. Fresh image defaults no longer supply it. M.2 installation retains its existing root-rewrite and synchronization path; no unrelated installer change.

## Qualification and known limitations

- Kernel compilation and ordinary gameplay on original PS5, GPU/CPU rail telemetry, fan telemetry, automatic ownership transitions, and ACPI POLL/C1 registration after removing `idle=halt` have been demonstrated on the integration kernel. User-observed settled idle: roughly 1 W CPU rail, 6 W GPU rail in Oberon mode; not a matched total-console benchmark.
- Direct recovery into constrained BOOST during gameplay, intermittent rail samples, Wi-Fi latency QoS, recurring MCE bank 15/17 events, long-duration above-stock testing and Slim/Pro shared driver regression testing remain outstanding. No RAM reclamation, loader changes, physical suspend changes or new performance research are in this integration.
- Boot default selection, migration and real image persistence are new image-side changes; offline mock tests are not hardware qualification. Removing `idle=halt` globally from new image defaults changes boot configuration on Pro too; its idle behaviour must be checked separately. The hardware-gated ACPI patch still requires the full FADT/MADT match. Keep the old deployment available. Image/kernel pinning and release scheduling are managed by the maintainer; this patch assumes the matching kernel and image are shipped together. No pin or workflow changes.
- Final release build must use normal project CI; check fresh install, upgrade with duplicate retired arguments, rollback, supported and unsupported governor selection, saved conventional mode, and real image boot. No PR or release is implied by this review patch.
