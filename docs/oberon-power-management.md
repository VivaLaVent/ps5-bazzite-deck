# PS5 power management

The original PS5 and Slim can use the Oberon CPU governor with the GPU's
`simple_ondemand` governor. Universal Mode switches between Linux-owned
HOST clocks and firmware-owned BOOST clocks according to CPU/GPU demand.
Firmware acknowledgement, GPU readiness, thermal admission and explicit
frequency constraints are checked before ownership changes.

## Configuration

The `ps5-perf` boot service selects Universal Mode when the checked policy is
available, the initial governor is `schedutil`, and no saved or explicit
governor preference takes precedence. Conventional HOST modes remain
available. `ENABLED=0` or `CPU_BOOST=0` in
`/etc/ps5-bazzite-deck/perf.conf` disables automatic selection. Pro boost and
older-kernel dispatch remain unchanged.

| Command | Purpose |
| --- | --- |
| `ps5-perf status` | Current policy, ownership, governors, requested allowance and fan duty |
| `sudo ps5-perf mode universal` | Automatic HOST/BOOST switching |
| `sudo ps5-perf mode host-balanced` | Conventional balanced mode |
| `sudo ps5-perf mode host-performance` | Conventional performance mode |
| `sudo ps5-perf gpu-watts 173` | Set the requested graphics allowance on supported hardware |
| `sudo ps5-perf save` | Save the selected policy and allowance |
| `sudo ps5-perf restore` | Restore the saved profile |
| `sudo ps5-perf forget` | Delete the saved profile without changing runtime settings |
| `ps5-perf fan` | Fan PWM duty, not RPM |
| `sudo ps5-perf raw` | Detailed kernel policy state |
| `sudo ps5-perf off` / `sudo ps5-perf on` | Disable or enable automatic boot configuration |

A saved profile is restored after validating all settings. Invalid or obsolete
profiles are removed and defaults applied. Temporary readiness or firmware
faults do not invalidate saved settings. An invalid profile removed from
`/etc` is not restored by rolling back the system deployment.

Universal Mode isolates competing TuneD services while selected. Returning to a
conventional mode restores services and runtime masks owned by `ps5-perf`.
Administrator-owned masks are preserved.

## Power and thermal policy

The default requested graphics allowance is 173 W. Adjustable allowances and
rail monitoring require the checked firmware/interface profile and successful
reporting initialization. The kernel reports the permitted range. Supported
rail/firmware profiles allow requests
from 60 W up to a maximum of 225 W. Values above stock are experimental and
have not been physically qualified across hardware. No above-stock value is
selected by default.

The requested allowance is sent directly on successful BOOST admission.
Changing it during BOOST uses a checked firmware transaction. There is no
adaptive wattage control or staged increase. The allowance is a firmware budget,
not measured GPU rail or whole-console power. Unqualified power profiles keep
the stock allowance.

Linux retains its HOST thermal frequency limit and the temperature margin for
fresh BOOST admission. Firmware handles clocks and thermal management while
in BOOST; fan control is independent. The retired allowance temperature target
has no effect. Electrical telemetry remains available for monitoring.

## Clock gating

GFX and SDMA clock gating are enabled automatically on compatible PS5 hardware,
subject to the driver capability mask and checked hardware initialization. The
original/Slim and Pro profiles use distinct cache-target layouts. Existing
explicit gating opt-outs remain supported. No development enabling arguments
are required. Pro Universal Mode is not provided by the Oberon governor.

The existing HDP host-cache bypass remains independently gated by the Cyan
Skillfish backend, identity IOMMU domain, VRAM-backed GART and normal hardware
access. ACPI C1 still requires matching platform tables. These mechanisms are
not changed by the power policy.

The existing target-deployment retirement policy removes obsolete power
arguments and the redundant full-profile enable argument. Explicit gating
disable options, CU settings and unrelated loader arguments are preserved.
Older rollback deployments keep their existing boot options.

Run `ps5-clockgate-check` for the current boot's recorded configuration result.
Use `sudo ps5-clockgate-check --collect` to save a local diagnostic archive;
review it before sharing. The utility verifies recorded register readbacks,
not live clock residency or gameplay stability.

Original PS5 hardware has been functionally exercised with 36 and 40 active CUs
at the stock allowance. Slim, Pro, other revisions, above-stock operation and
physical reset/resume require broader qualification. Keep a known-good boot
deployment available when trying a new release.
