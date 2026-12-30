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
| `ps5-perf fan` | Fan PWM duty, not RPM; `ps5-fan` sets it |
| `sudo ps5-perf raw` | Detailed kernel policy state |
| `sudo ps5-perf off` / `sudo ps5-perf on` | Disable or enable automatic boot configuration |

Saved power settings are validated independently before restoration. Unknown,
obsolete or unsupported fields are ignored; valid fields are still applied.
Malformed profiles and temporary firmware/readiness faults do not delete the
file. Only an explicit `ps5-perf forget` removes the saved profile.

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

Linux retains its HOST thermal frequency limit. A fresh BOOST admission needs a
temperature reading and waits while that limit holds the GPU clock down; a warm
console alone does not prevent it. Firmware handles clocks and thermal
management while in BOOST; fan control is independent. The retired allowance
temperature target has no effect. Electrical telemetry remains available for
monitoring.

## GPU clock admission

On the checked Oberon clock policy, an acknowledged initial HOST clock request
is required before independent GFX clock control is considered ready. A
completed generic firmware failure during initial admission is not evidence
that an individual operating point (OPP) is unsupported. The normal thermal
worker may make up to three total startup attempts; an exhausted budget or
other admission failure stops scaling conservatively rather than dropping an
OPP. Existing thermal and ownership guards remain in place. This protection
covers initial admission, not every subsequent ownership transition.

The root-only `clock_policy` file under `/sys/kernel/debug/ps5_mp1/` exposes
`gpu_boot_acked`, `gpu_boot_rejects`, `gpu_boot_ack_mhz` and the initially
rejected frequency/recovery status. An acknowledged request does not itself
constitute an independent hardware clock measurement.

## CPU power in overlays

MangoHud, btop and other tools read a processor's power from a RAPL energy
counter. The PS5 has none, so the kernel adds up the CPU rail power from
`oberon_rails` ten times a second and shows the sum in microjoules as
`/sys/class/powercap/intel-rapl:0/energy_uj` (zone `package-0`). The name is
where those tools look, on AMD processors too. A sample reads a few registers
and sends no mailbox request.

The counter covers the CPU rail only, not the whole chip, and has no power
limits to set. It starts at zero at each boot, does not count time asleep, and
gives an error while the console reports no CPU power. MangoHud rounds down to
whole watts, so an idle CPU (0.1 to 0.3 W) shows as 0 W.
`mp1.cpu_energy=0` turns the counter off.

## Fabric clock profiles

The `oberon_rails` hwmon device on supported firmware exposes the existing
root-only `df_clock_profile` query and the following read-only cache views:

| Attribute | Meaning |
| --- | --- |
| `df_clock_profile_cached` | Last qualified state, FCLK/UCLK profile and age |
| `df_fclk_profile_cached_mhz` | Cached FCLK profile in MHz |
| `df_uclk_profile_cached_mhz` | Cached UCLK profile in MHz |
| `df_clock_profile_context_cached` | Combined cached profile, age, owner and context epoch |

Locate the device by its `name` attribute under `/sys/class/hwmon/`, rather
than assuming a fixed hwmon number. Cache views never issue mailbox requests.
The cache is valid for up to 30 seconds and is invalidated by managed ownership
and lifecycle transitions. A fresh explicit query is required to repopulate it;
no periodic sampling is introduced. Unavailable data returns `ENODATA` and
contention or an explicit query inside the one-second throttle returns `EAGAIN`.
An unqualified profile is not published as a valid cached frequency. The
returned values describe firmware DF state profiles, not instantaneous FCLK,
UCLK, MCLK or GDDR data rate. There is no new fabric frequency control.

AMD DF/L3 uncore performance monitoring is built into the kernel; the available
PMU events are exposed through the usual Linux perf interfaces. No assumption
about physical DRAM traffic or clock frequency follows from their raw counts.

## Clock gating

GFX and SDMA clock gating are enabled automatically on compatible PS5 hardware,
subject to the driver capability mask and checked hardware initialization. The
original/Slim and Pro profiles use distinct cache-target layouts. Existing
explicit gating opt-outs remain supported. Qualification failures disable GFX
gating for the boot and continue ordinary GPU initialization when rollback and
RLC state are safe; uncertain hardware state remains an error.

- `amdgpu.ps5_gfx_clock_gating=0`: disable PS5-specific GFX clock gating.
  It is the one switch; set it on the console it should be off on.
- The retired `ps5_gfx_clock_gating_extra_revisions=0`, `ps5_gfx_family_trial=0`
  (off on every revision but the reference original) and
  `ps5_gfx_coarse_trial=0` are still honoured for one release, with a warning,
  and show up as `ps5_gfx_clock_gating` N.
- SDMA MGCG is independent of both switches.

No enabling arguments are required. Pro Universal Mode is not provided by the
Oberon governor.

The existing HDP host-cache bypass remains independently gated by the Cyan
Skillfish backend, identity IOMMU domain, VRAM-backed GART and normal hardware
access. ACPI C1 still requires matching platform tables. These mechanisms are
not changed by the power policy.

The existing target-deployment retirement policy removes obsolete power
arguments and the redundant full-profile enable argument. Explicit gating
disable options, CU settings and unrelated loader arguments are preserved.
Older rollback deployments keep their existing boot options.

Run `ps5-report` for the current boot's clock-gating diagnostics, or
`ps5-clockgate-check` for a focused configuration result.
Use `sudo ps5-clockgate-check --collect` to save a local diagnostic archive;
review it before sharing. The utility verifies recorded register readbacks,
not live clock residency or gameplay stability.

Original PS5 hardware has been functionally exercised with 36 and 40 active CUs
at the stock allowance. Slim, Pro, other revisions, above-stock operation and
physical reset/resume require broader qualification. Keep a known-good boot
deployment available when trying a new release.
