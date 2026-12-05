// ---------------------------------------------------------------- paths

pub(crate) const CONFIG: &str = "/etc/nova/power.conf";
// The hardware profile's drop-ins, read before CONFIG, which wins.
pub(crate) const CONFIG_D: &str = "/etc/nova/power.conf.d";
pub(crate) const RAPL: &str = "/sys/class/powercap/intel-rapl:0";
// The package's second copy of the same limits, mapped into memory; the lower
// of the two copies is the one in force.
pub(crate) const RAPL_MMIO: &str = "/sys/class/powercap/intel-rapl-mmio:0";
pub(crate) const PSTATE_MAX: &str = "/sys/devices/system/cpu/intel_pstate/max_perf_pct";
pub(crate) const PSTATE_MIN: &str = "/sys/devices/system/cpu/intel_pstate/min_perf_pct";
pub(crate) const PSTATE_NO_TURBO: &str = "/sys/devices/system/cpu/intel_pstate/no_turbo";
pub(crate) const FAN: &str = "/proc/acpi/ibm/fan";
// The bash half checks for this before touching PL1, PL2 or max_perf_pct. Two
// things writing the same register is how the power profiles were lost the
// first time round; this is the same hazard with a file in front of it.
pub(crate) const OWNS_CPU: &str = "/run/nova-powerd.owns-cpu";
// What the firmware had before anything here ran. Persisted because a daemon
// restart would otherwise record our own capped values as the originals and
// there would be no way back to the real ones without a reboot.
pub(crate) const FIRMWARE: &str = "/run/nova-powerd.firmware";
// One line, for `nova power status` and Settings' readout: mode, busy
// percent, package temperature, fans, package watts.
pub(crate) const STATE: &str = "/run/nova-powerd.state";
// Written by `nova power boost`. Shared with the bash half deliberately:
// one boost, one file, whichever half is asked.
pub(crate) const BOOST: &str = "/run/nova-power.boost";
// Touched by the udev rule at every plug and unplug (modes.rs).
pub(crate) const MAINS_MARKER: &str = "/run/nova-powerd.mains";
// The side nova-power last applied, "ac" or "battery", written by a rename
// at each of its runs: the governor's side (modes.rs).
pub(crate) const SOURCE: &str = "/run/nova-power.source";
// The power mode, as power-profiles-daemon sets it (modes.rs).
pub(crate) const PLATFORM_PROFILE: &str = "/sys/firmware/acpi/platform_profile";
// The bash half's own save files. If it capped the registers before this
// started, these hold what the firmware actually had — which is the only
// honest source for "restore everything" on AC.
pub(crate) const BASH_RAPL_STATE: &str = "/run/nova-power.rapl";
pub(crate) const BASH_PCT_STATE: &str = "/run/nova-power.cpupct";
// The discrete card's PCI address, as nova-power found it at boot, kept for
// the rest of the boot: on battery the card is off the bus.
pub(crate) const NVIDIA_PCI: &str = "/run/nova-power.nvidia-pci";
