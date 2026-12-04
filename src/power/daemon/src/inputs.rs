// ---------------------------------------------------------------- inputs

use std::fs;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use crate::paths::{NVIDIA_PCI, RAPL};
use crate::sysfs::{read_trim, read_u64, say};

// Busy percent across every CPU, from the aggregate line of /proc/stat. iowait
// is not busy: a build waiting on the NVMe is not asking for frequency, and
// counting it would unlock the caps for something the CPU is not doing.
pub(crate) struct CpuSampler {
    last_busy: u64,
    last_total: u64,
}

impl CpuSampler {
    pub(crate) fn new() -> Self {
        let (b, t) = Self::read().unwrap_or((0, 0));
        CpuSampler {
            last_busy: b,
            last_total: t,
        }
    }

    // One read of the file's first 4 KB: the aggregate line is the first, and
    // the whole file, a line for every CPU and every interrupt, took eleven.
    fn read() -> Option<(u64, u64)> {
        let mut buf = [0u8; 4096];
        let n = fs::File::open("/proc/stat").ok()?.read(&mut buf).ok()?;
        Self::parse(std::str::from_utf8(&buf[..n]).ok()?)
    }

    fn parse(stat: &str) -> Option<(u64, u64)> {
        let line = stat.lines().next()?;
        let mut it = line.split_whitespace();
        if it.next()? != "cpu" {
            return None;
        }
        let v: Vec<u64> = it.filter_map(|f| f.parse().ok()).collect();
        if v.len() < 5 {
            return None;
        }
        let total: u64 = v.iter().sum();
        let idle = v[3] + v[4]; // idle + iowait
        Some((total.saturating_sub(idle), total))
    }

    pub(crate) fn busy_pct(&mut self) -> f64 {
        let Some((busy, total)) = Self::read() else {
            return 0.0;
        };
        let db = busy.saturating_sub(self.last_busy) as f64;
        let dt = total.saturating_sub(self.last_total) as f64;
        self.last_busy = busy;
        self.last_total = total;
        // A resume hands back a jump in both counters; the ratio survives it,
        // and a zero window (two reads inside one tick) is not a division.
        if dt <= 0.0 {
            0.0
        } else {
            (db / dt * 100.0).clamp(0.0, 100.0)
        }
    }
}

// What the package draws, from RAPL's energy counter. Plugged in, nothing else
// says: the battery reports only its own flow. The counter is root's to read
// (it leaks what the CPU is doing), so this is the one place that can.
pub(crate) struct PackageMeter {
    range_uj: u64,
    last: Option<(u64, Instant)>,
}

impl PackageMeter {
    pub(crate) fn new() -> Self {
        PackageMeter {
            range_uj: read_u64(format!("{RAPL}/max_energy_range_uj")).unwrap_or(0),
            last: None,
        }
    }

    // None for the first reading, and after forget(): one reading is no rate.
    pub(crate) fn watts(&mut self, now: Instant) -> Option<f64> {
        let Some(uj) = read_u64(format!("{RAPL}/energy_uj")) else {
            self.last = None;
            return None;
        };
        let (was, then) = self.last.replace((uj, now))?;
        watts_between(was, uj, self.range_uj, now.duration_since(then))
    }

    // A resume: firmware resets the counter across one.
    pub(crate) fn forget(&mut self) {
        self.last = None;
    }
}

// The counter wraps at range_uj, every hour or so at full load.
fn watts_between(was: u64, now: u64, range_uj: u64, dt: Duration) -> Option<f64> {
    let used = if now >= was {
        now - was
    } else if range_uj > was {
        range_uj - was + now
    } else {
        return None;
    };
    let secs = dt.as_secs_f64();
    (secs > 0.0).then(|| used as f64 / secs / 1e6)
}

// The package's temperature. x86_pkg_temp is the one that matters and it is a
// thermal zone rather than an hwmon here, so it is found by type rather than by
// a path that renumbers, once, and again only when the read fails. It is the
// CPU's own sensor and free to read; the firmware's TCPU is asked of the EC
// through ACPI, some six interrupts a read, so it stands in only where there
// is no x86_pkg_temp.
pub(crate) struct PackageTemp {
    zone: Option<PathBuf>,
}

impl PackageTemp {
    pub(crate) fn new() -> Self {
        PackageTemp { zone: Self::find() }
    }

    fn find() -> Option<PathBuf> {
        let mut fallback = None;
        for e in fs::read_dir("/sys/class/thermal").ok()?.flatten() {
            let p = e.path();
            match read_trim(p.join("type")).as_deref() {
                Some("x86_pkg_temp") => return Some(p.join("temp")),
                Some("TCPU") => fallback = Some(p.join("temp")),
                _ => {}
            }
        }
        fallback
    }

    pub(crate) fn read(&mut self) -> Option<f64> {
        let mc = match self.zone.as_ref().and_then(read_u64) {
            Some(mc) => mc,
            None => {
                self.zone = Self::find();
                self.zone.as_ref().and_then(read_u64)?
            }
        };
        Some(mc as f64 / 1000.0)
    }
}

// The discrete GPU's runtime power state, from sysfs, which wakes nothing and
// asks the EC nothing: awake unless the kernel has it suspended. The card is
// the one nova-power recorded (NVIDIA_PCI, kept for the boot, the config's
// address too), and only where there is no record the display controller the
// firmware did not start the screen on (boot_vga), whatever its maker: on
// battery the NVIDIA card is off the bus, and an eGPU or a dock's would be
// found in its place. Off the bus its folder is gone, and it is asleep; it
// comes back at the same address. A card gone, or none found, is looked for
// again every half a minute, the record read anew.
pub(crate) struct Card {
    // /sys/bus/pci/devices, and NVIDIA_PCI; scratch files in the tests.
    devices: PathBuf,
    recorded: PathBuf,
    status: Option<PathBuf>,
    looked_at: Option<Instant>,
}

const CARD_LOOK_AGAIN: Duration = Duration::from_secs(30);

impl Card {
    pub(crate) fn new() -> Card {
        Card::under(
            PathBuf::from("/sys/bus/pci/devices"),
            PathBuf::from(NVIDIA_PCI),
        )
    }

    fn under(devices: PathBuf, recorded: PathBuf) -> Card {
        Card {
            devices,
            recorded,
            status: None,
            looked_at: None,
        }
    }

    fn find(&self) -> Option<PathBuf> {
        let recorded = read_trim(&self.recorded)
            .filter(|a| !a.is_empty() && !a.contains('/') && a != "." && a != "..")
            .map(|a| self.devices.join(a));
        let card = recorded.or_else(|| {
            fs::read_dir(&self.devices)
                .ok()?
                .flatten()
                .map(|e| e.path())
                .find(|p| {
                    read_trim(p.join("class")).is_some_and(|c| c.starts_with("0x03"))
                        && read_trim(p.join("boot_vga")).as_deref() != Some("1")
                })
        })?;
        Some(card.join("power/runtime_status"))
    }

    // Awake or asleep; None while no card is known.
    pub(crate) fn awake(&mut self, now: Instant) -> Option<bool> {
        let gone = self.status.as_ref().is_none_or(|p| !p.exists());
        if gone
            && self
                .looked_at
                .is_none_or(|t| now.saturating_duration_since(t) >= CARD_LOOK_AGAIN)
        {
            self.looked_at = Some(now);
            self.status = self.find();
        }
        let status = self.status.as_ref()?;
        Some(read_trim(status).is_some_and(|s| s != "suspended" && s != "suspending"))
    }
}

// The EC's own sensors, as thinkpad_acpi lists them: the CPU as the EC sees
// it, the discrete GPU, and the board. Each read is two of the EC's
// interrupts (fact 56), so only those that can tell the fans something are
// read, and only as often as their answer can change what the fans do
// (ec_interval); the hottest is kept between.
//
// - **The CPU's** (temp1) is not read: it follows the package, a few seconds
//   behind, and the package's own sensor, read at every look, costs the EC
//   nothing.
//   Kept, it was the hottest of them through any build, and every read was
//   one for the fans.
// - **The GPU's** (temp2) is read while the card is awake. Asleep, or off the
//   bus, the EC has nothing for it (ENXIO), at the same two interrupts, and
//   the card makes no heat. With no card known it is read with the board's,
//   at their pace, as it was before the card was looked at.
// - **The board's** are the rest, slow to move.
pub(crate) struct EcSensors {
    inputs: Vec<PathBuf>,
    gpu: Option<PathBuf>,
    card: Card,
    pub(crate) reading: Option<f64>,
    // Whether the card was awake when last looked at, for the wait after a
    // look (pace.rs).
    pub(crate) card_awake: bool,
    // The reading before, to tell a steady one from one on the move.
    previous: Option<f64>,
    read_at: Option<Instant>,
    // How many times the sensors were read, and how many sensor reads that
    // was, for the tests.
    #[cfg_attr(not(test), allow(dead_code))]
    pub(crate) reads: u32,
    #[cfg_attr(not(test), allow(dead_code))]
    pub(crate) sensor_reads: u32,
}

// The driver answers ENXIO for a sensor that reads "not available". A named
// one is kept whatever it answers at the start, as the GPU's is ENXIO for as
// long as the card sleeps. An unnamed one that has nothing at the start is a
// slot with no sensor behind it, and asking for it costs as much as asking
// for a real one.
const ENXIO: i32 = 6;

fn worth_reading(first: &std::io::Result<String>, named: bool) -> bool {
    named || !matches!(first, Err(e) if e.raw_os_error() == Some(ENXIO))
}

// How long the EC's reading may stand. The package's own sensor is read every
// poll for nothing; the EC's are there for the heat the package does not see.
//
// - **The discrete GPU is awake**: every three seconds. A job on it can take
//   its sensor up faster than the board's ever move, and the fans may be
//   still (the EC's own curve off) when it starts.
// - **The board's lead**, in the curve's range and not far under the package
//   or over it, as after a load, when the board holds the heat the package
//   has shed: every ten seconds, as the fans go by it.
// - **They are on the move**, two degrees or more since the read before:
//   every ten.
// - **They are steady and well under what sets the fans**: every thirty.
//
// Until 2026-12-03 any warmth asked every three seconds, and plugged in the
// package is warm most of the day: seven sensors, 4.7 interrupts a second of
// the 19 the EC raised. What it is now, measured, is in fact 56.
const EC_FAST: Duration = Duration::from_secs(3);
const EC_MOVING: Duration = Duration::from_secs(10);
const EC_STEADY: Duration = Duration::from_secs(30);
// Within this of where the curve starts, a reading is in its range.
const EC_WARM_MARGIN: f64 = 5.0;
// This far under the package, the package is what sets the fans.
const EC_LEAD_MARGIN: f64 = 8.0;
// Less than this since the read before: steady.
const EC_STEADY_BY: f64 = 2.0;

pub(crate) fn ec_interval(
    curve: &[(f64, u8)],
    package: f64,
    ec: Option<f64>,
    previous: Option<f64>,
    card_awake: bool,
) -> Duration {
    let warm_at = curve.first().map_or(0.0, |(at, _)| at - EC_WARM_MARGIN);
    // No reading at all (every sensor failing) is not one to go slow on.
    let Some(e) = ec else { return EC_FAST };
    if card_awake {
        EC_FAST
    } else if (e >= warm_at && e + EC_LEAD_MARGIN > package)
        || previous.is_none_or(|p| (e - p).abs() >= EC_STEADY_BY)
    {
        EC_MOVING
    } else {
        EC_STEADY
    }
}

impl EcSensors {
    pub(crate) fn find() -> EcSensors {
        let (sensors, not_read) = EcSensors::find_in(Path::new("/sys/class/hwmon"), Card::new());
        if !not_read.is_empty() {
            say!("EC sensors not read: {}", not_read.join(", "));
        }
        sensors
    }

    // The sensors under <hwmon> (/sys/class/hwmon), and the ones not read.
    fn find_in(hwmon: &Path, card: Card) -> (EcSensors, Vec<String>) {
        let mut sensors = EcSensors::of(Vec::new(), None, card);
        let mut not_read = Vec::new();
        for e in fs::read_dir(hwmon).into_iter().flatten().flatten() {
            let p = e.path();
            if read_trim(p.join("name")).as_deref() != Some("thinkpad") {
                continue;
            }
            for i in 1..=16 {
                let input = p.join(format!("temp{i}_input"));
                if !input.exists() {
                    continue;
                }
                let label = read_trim(p.join(format!("temp{i}_label")));
                match label.as_deref() {
                    Some("CPU") => not_read.push(format!("temp{i} (the CPU's)")),
                    Some("GPU") => sensors.gpu = Some(input),
                    _ if worth_reading(&fs::read_to_string(&input), label.is_some()) => {
                        sensors.inputs.push(input)
                    }
                    _ => not_read.push(format!("temp{i} (nothing behind it)")),
                }
            }
        }
        (sensors, not_read)
    }

    fn of(inputs: Vec<PathBuf>, gpu: Option<PathBuf>, card: Card) -> EcSensors {
        EcSensors {
            inputs,
            gpu,
            card,
            reading: None,
            card_awake: false,
            previous: None,
            read_at: None,
            reads: 0,
            sensor_reads: 0,
        }
    }

    // A resume: what the board was before it is no reading of now.
    pub(crate) fn forget(&mut self) {
        self.read_at = None;
        self.previous = None;
    }

    // The hottest of the EC's sensors, read again once the last reading has
    // stood as long as ec_interval lets it beside the package at <package>.
    pub(crate) fn hottest(
        &mut self,
        now: Instant,
        curve: &[(f64, u8)],
        package: f64,
    ) -> Option<f64> {
        let age = self.read_at.map(|t| now.saturating_duration_since(t));
        // Under three seconds nothing is read again, and the card is not
        // looked at.
        if age.is_some_and(|a| a < EC_FAST) {
            return self.reading;
        }
        let card = self.card.awake(now);
        self.card_awake = card == Some(true);
        let every = ec_interval(
            curve,
            package,
            self.reading,
            self.previous,
            card == Some(true),
        );
        if age.is_none_or(|a| a >= every) {
            self.read_at = Some(now);
            self.reads += 1;
            self.previous = self.reading;
            let gpu = self.gpu.as_ref().filter(|_| card != Some(false));
            let inputs: Vec<&PathBuf> = self.inputs.iter().chain(gpu).collect();
            self.sensor_reads += inputs.len() as u32;
            self.reading = inputs
                .into_iter()
                .filter_map(|p| read_trim(p)?.parse::<i64>().ok())
                .filter_map(ec_celsius)
                .reduce(f64::max);
        }
        self.reading
    }
}

// A sensor the EC has nothing for reads 0, or -128 °C.
fn ec_celsius(mc: i64) -> Option<f64> {
    (mc > 0 && mc < 128_000).then(|| mc as f64 / 1000.0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fans::{AC_CURVE, BATTERY_CURVE};
    use crate::tests::scratch;

    // The aggregate line, the first: busy is all but idle and iowait.
    #[test]
    fn the_cpu_s_busy_time_is_all_but_idle_and_iowait() {
        let stat = "cpu  100 5 50 800 40 3 2 0 0 0\ncpu0 1 2 3 4 5 6 7 0 0 0\n";
        assert_eq!(CpuSampler::parse(stat), Some((160, 1000)));
        assert_eq!(CpuSampler::parse("intr 1 2 3\n"), None);
        assert_eq!(CpuSampler::parse("cpu  1 2 3\n"), None);
    }

    #[test]
    fn watts_are_energy_over_time() {
        let w = watts_between(1_000_000, 13_000_000, 0, Duration::from_secs(2));
        assert_eq!(w, Some(6.0));
    }

    #[test]
    fn a_wrapped_counter_counts_across_the_wrap() {
        let w = watts_between(
            990_000_000,
            4_000_000,
            1_000_000_000,
            Duration::from_secs(1),
        );
        assert_eq!(w, Some(14.0));
    }

    #[test]
    fn a_counter_that_went_back_without_a_range_is_no_reading() {
        assert_eq!(watts_between(5, 4, 0, Duration::from_secs(1)), None);
        assert_eq!(watts_between(1, 2, 0, Duration::ZERO), None);
    }

    #[test]
    fn the_ec_s_empty_sensors_are_no_reading() {
        assert_eq!(ec_celsius(0), None);
        assert_eq!(ec_celsius(-128_000), None);
        assert_eq!(ec_celsius(41_000), Some(41.0));
    }

    #[test]
    fn an_unnamed_sensor_with_nothing_at_the_start_is_not_read_again() {
        let enxio = || Err(std::io::Error::from_raw_os_error(ENXIO));
        assert!(!worth_reading(&enxio(), false));
        // The GPU's, named, answers ENXIO while the card sleeps.
        assert!(worth_reading(&enxio(), true));
        assert!(worth_reading(&Ok("38000\n".into()), false));
        assert!(worth_reading(&Ok("0\n".into()), false));
        // Any other failure is not the driver saying there is nothing there.
        assert!(worth_reading(
            &Err(std::io::Error::from_raw_os_error(5)),
            false
        ));
    }

    // A display controller on a scratch PCI bus, the screen started on it
    // or not (boot_vga, which a 3D controller has none of), its runtime state
    // <status>.
    fn dev(dir: &Path, slot: &str, boot: Option<&str>, status: &str) {
        let d = dir.join("devices").join(slot);
        fs::create_dir_all(d.join("power")).unwrap();
        fs::write(d.join("class"), "0x030000\n").unwrap();
        if let Some(b) = boot {
            fs::write(d.join("boot_vga"), format!("{b}\n")).unwrap();
        }
        fs::write(d.join("power/runtime_status"), format!("{status}\n")).unwrap();
    }

    // The processor's GPU, which the firmware starts the screen on, and a
    // discrete one, <status>; nothing recorded.
    fn bus(dir: &Path, status: &str) -> Card {
        dev(dir, "0000:00:02.0", Some("1"), "active");
        dev(dir, "0000:01:00.0", Some("0"), status);
        Card::under(dir.join("devices"), dir.join("nvidia-pci"))
    }

    fn card_is(dir: &Path, status: &str) {
        let file = dir.join("devices/0000:01:00.0/power/runtime_status");
        fs::write(file, format!("{status}\n")).unwrap();
    }

    #[test]
    fn the_card_is_awake_unless_the_kernel_has_it_suspended() {
        let dir = scratch("card");
        let mut card = bus(&dir, "suspended");
        let now = Instant::now();
        assert_eq!(card.awake(now), Some(false));
        card_is(&dir, "active");
        assert_eq!(card.awake(now), Some(true));
        // Off the bus, and back at the same address.
        fs::remove_dir_all(dir.join("devices/0000:01:00.0")).unwrap();
        assert_eq!(card.awake(now), Some(false));
        bus(&dir, "active");
        assert_eq!(card.awake(now), Some(true));
        // No card to find: none known, looked for again half a minute later.
        let mut none = Card::under(dir.join("none"), dir.join("nvidia-pci"));
        assert_eq!(none.awake(now), None);
        fs::rename(dir.join("devices"), dir.join("none")).unwrap();
        assert_eq!(none.awake(now + Duration::from_secs(29)), None);
        assert_eq!(none.awake(now + Duration::from_secs(30)), Some(true));
        let _ = fs::remove_dir_all(dir);
    }

    // The NVIDIA card off the bus, as on battery, and another display
    // controller on it, an eGPU or a dock's: the card nova-power recorded is
    // the one, its waking seen at once, whatever else comes and goes. Taken
    // by boot_vga first, the other one was kept for good, and the NVIDIA
    // card's waking never seen.
    #[test]
    fn the_recorded_card_is_the_one_whatever_else_is_on_the_bus() {
        let dir = scratch("card-egpu");
        dev(&dir, "0000:00:02.0", Some("1"), "active");
        dev(&dir, "0000:05:00.0", Some("0"), "active");
        fs::write(dir.join("nvidia-pci"), "0000:01:00.0\n").unwrap();
        let mut card = Card::under(dir.join("devices"), dir.join("nvidia-pci"));
        let now = Instant::now();
        assert_eq!(card.awake(now), Some(false));
        dev(&dir, "0000:01:00.0", Some("0"), "active");
        assert_eq!(card.awake(now + Duration::from_secs(1)), Some(true));
        fs::remove_dir_all(dir.join("devices/0000:05:00.0")).unwrap();
        card_is(&dir, "suspended");
        assert_eq!(card.awake(now + Duration::from_secs(2)), Some(false));
        // A record that is no address is none.
        fs::write(dir.join("nvidia-pci"), "../../etc\n").unwrap();
        let mut odd = Card::under(dir.join("devices"), dir.join("nvidia-pci"));
        odd.awake(now);
        assert_eq!(
            odd.status,
            Some(dir.join("devices/0000:01:00.0/power/runtime_status"))
        );
        let _ = fs::remove_dir_all(dir);
    }

    // Nothing recorded yet: the display controller the screen did not start
    // on, kept while it is there, and looked for again once it is gone, so
    // that an eGPU unplugged leaves the NVIDIA card to be found.
    #[test]
    fn a_card_kept_without_a_record_is_looked_for_again_once_gone() {
        let dir = scratch("card-again");
        dev(&dir, "0000:00:02.0", Some("1"), "active");
        dev(&dir, "0000:05:00.0", Some("0"), "suspended");
        let mut card = Card::under(dir.join("devices"), dir.join("nvidia-pci"));
        let now = Instant::now();
        assert_eq!(card.awake(now), Some(false));
        fs::remove_dir_all(dir.join("devices/0000:05:00.0")).unwrap();
        dev(&dir, "0000:01:00.0", Some("0"), "active");
        assert_eq!(card.awake(now + Duration::from_secs(10)), Some(false));
        assert_eq!(card.awake(now + Duration::from_secs(30)), Some(true));
        let _ = fs::remove_dir_all(dir);
    }

    // Where the firmware runs the discrete card alone, the screen starts on
    // it, and only nova-power's record finds it, read anew when it comes;
    // off the bus at the start, as on battery, it is found all the same.
    #[test]
    fn the_card_nova_power_found_at_boot_is_the_one() {
        let dir = scratch("card-boot");
        dev(&dir, "0000:01:00.0", Some("1"), "active");
        let now = Instant::now();
        let mut card = Card::under(dir.join("devices"), dir.join("nvidia-pci"));
        assert_eq!(card.awake(now), None);
        fs::write(dir.join("nvidia-pci"), "0000:01:00.0\n").unwrap();
        assert_eq!(card.awake(now + Duration::from_secs(30)), Some(true));
        let mut gone = Card::under(dir.join("none"), dir.join("nvidia-pci"));
        assert_eq!(gone.awake(now), Some(false));
        fs::rename(dir.join("devices"), dir.join("none")).unwrap();
        assert_eq!(gone.awake(now), Some(true));
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn the_cpu_s_sensor_is_left_to_the_package_and_the_gpu_s_to_the_card() {
        let dir = scratch("ec-find");
        let hw = dir.join("hwmon/hwmon4");
        fs::create_dir_all(&hw).unwrap();
        fs::write(hw.join("name"), "thinkpad\n").unwrap();
        for (i, label) in [(1, "CPU"), (2, "GPU"), (3, ""), (5, "")] {
            fs::write(hw.join(format!("temp{i}_input")), "45000\n").unwrap();
            if !label.is_empty() {
                fs::write(hw.join(format!("temp{i}_label")), format!("{label}\n")).unwrap();
            }
        }
        let (ec, not_read) = EcSensors::find_in(&dir.join("hwmon"), bus(&dir, "suspended"));
        assert_eq!(ec.inputs, [hw.join("temp3_input"), hw.join("temp5_input")]);
        assert_eq!(ec.gpu, Some(hw.join("temp2_input")));
        assert_eq!(not_read, ["temp1 (the CPU's)"]);
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn the_ec_is_asked_every_three_seconds_while_the_card_is_awake() {
        // The board cool and steady, and the package: the card is what counts.
        assert_eq!(
            ec_interval(AC_CURVE, 45.0, Some(40.0), Some(40.0), true),
            EC_FAST
        );
        assert_eq!(
            ec_interval(BATTERY_CURVE, 45.0, Some(40.0), Some(40.0), true),
            EC_FAST
        );
        // No reading at all.
        assert_eq!(ec_interval(BATTERY_CURVE, 45.0, None, None, false), EC_FAST);
    }

    #[test]
    fn the_board_is_asked_every_ten_seconds_while_it_leads_or_moves() {
        // After a load: the board holds 68 °C, the package has shed to 62.
        assert_eq!(
            ec_interval(AC_CURVE, 62.0, Some(68.0), Some(68.0), false),
            EC_MOVING
        );
        // Within a few degrees of a warm package.
        assert_eq!(
            ec_interval(AC_CURVE, 70.0, Some(65.0), Some(65.0), false),
            EC_MOVING
        );
        // On the move, or with one reading only.
        assert_eq!(
            ec_interval(AC_CURVE, 94.0, Some(80.0), Some(77.0), false),
            EC_MOVING
        );
        assert_eq!(
            ec_interval(AC_CURVE, 52.0, Some(44.0), None, false),
            EC_MOVING
        );
    }

    #[test]
    fn the_board_is_asked_every_thirty_seconds_while_steady_under_what_sets_the_fans() {
        // At rest plugged in: the package at 52 °C, the board at 44.
        assert_eq!(
            ec_interval(AC_CURVE, 52.0, Some(44.0), Some(44.5), false),
            EC_STEADY
        );
        // A build: the package at 94, the board at 82.
        assert_eq!(
            ec_interval(AC_CURVE, 94.0, Some(82.0), Some(81.0), false),
            EC_STEADY
        );
        // On battery the curve starts at 70: the board at 62 is under it.
        assert_eq!(
            ec_interval(BATTERY_CURVE, 60.0, Some(62.0), Some(62.0), false),
            EC_STEADY
        );
    }

    // The fans still, the card asleep and the board cool and steady: the EC
    // is asked every half a minute, and the GPU's sensor not at all. A job
    // wakes the card: its heat is read within three seconds of the last
    // reading, not up to thirty.
    #[test]
    fn a_gpu_job_is_read_within_seconds_of_the_card_waking() {
        let dir = scratch("ec-card");
        let board = dir.join("temp3_input");
        let gpu = dir.join("temp2_input");
        fs::write(&board, "40000\n").unwrap();
        // What the GPU's would read, were it asked while the card sleeps.
        fs::write(&gpu, "99000\n").unwrap();
        let mut ec = EcSensors::of(vec![board], Some(gpu.clone()), bus(&dir, "suspended"));
        let now = Instant::now();
        let at = |s: u64| now + Duration::from_secs(s);
        for s in 0..41 {
            assert_eq!(ec.hottest(at(s), AC_CURVE, 45.0), Some(40.0), "at {s} s");
        }
        // At 0, at 10 (moving: one reading only), at 40.
        assert_eq!((ec.reads, ec.sensor_reads), (3, 3));
        card_is(&dir, "active");
        fs::write(&gpu, "70000\n").unwrap();
        assert_eq!(ec.hottest(at(42), AC_CURVE, 45.0), Some(40.0));
        assert_eq!(ec.hottest(at(43), AC_CURVE, 45.0), Some(70.0));
        assert_eq!(ec.sensor_reads, 5);
        // Asleep again: the board's alone.
        card_is(&dir, "suspended");
        assert_eq!(ec.hottest(at(53), AC_CURVE, 45.0), Some(40.0));
        assert_eq!(ec.sensor_reads, 6);
        let _ = fs::remove_dir_all(dir);
    }

    // No card known (the firmware runs the discrete card alone, and
    // nova-power has recorded nothing yet): the GPU's sensor is read with the
    // board's, at their pace, as before the card was looked at.
    #[test]
    fn with_no_card_known_the_gpu_s_sensor_is_read_at_the_board_s_pace() {
        let dir = scratch("ec-no-card");
        dev(&dir, "0000:01:00.0", Some("1"), "active");
        let board = dir.join("temp3_input");
        let gpu = dir.join("temp2_input");
        fs::write(&board, "40000\n").unwrap();
        fs::write(&gpu, "70000\n").unwrap();
        let card = Card::under(dir.join("devices"), dir.join("nvidia-pci"));
        let mut ec = EcSensors::of(vec![board], Some(gpu), card);
        let now = Instant::now();
        for s in 0..60 {
            let at = now + Duration::from_secs(s);
            assert_eq!(ec.hottest(at, AC_CURVE, 45.0), Some(70.0));
        }
        // At 0, then every ten seconds, as 70 °C leads a package at 45.
        assert_eq!((ec.reads, ec.sensor_reads), (6, 12));
        let _ = fs::remove_dir_all(dir);
    }

    // The fans still, with the package at 45 °C and the board steady at 40,
    // the card asleep: a GPU job wakes it at <wake>, its sensor at 85. How
    // long until that heat is the fans' input, and until they come on.
    fn wake_to_fans(shape: &[(f64, u8)], wake: u64) -> (u64, Option<u64>) {
        let dir = scratch(&format!("ec-wake-{wake}"));
        let card = bus(&dir, "suspended");
        let board = dir.join("temp3_input");
        let gpu = dir.join("temp2_input");
        fs::write(&board, "40000\n").unwrap();
        fs::write(&gpu, "85000\n").unwrap();
        let mut ec = EcSensors::of(vec![board], Some(gpu), card);
        let mut curve = crate::fans::FanCurve::new();
        let now = Instant::now();
        let (mut seen, mut fans) = (None, None);
        for s in 0..400u64 {
            if s == wake {
                card_is(&dir, "active");
            }
            let at = now + Duration::from_secs(s);
            let hottest = ec.hottest(at, shape, 45.0).map_or(45.0, |e| e.max(45.0));
            let level = curve.step(shape, hottest, 92.0, at);
            if s < wake {
                assert_eq!(level, 0, "the fans before the wake");
            } else {
                seen = seen.or((hottest >= 85.0).then_some(s - wake));
                fans = fans.or((level > 0).then_some(s - wake));
            }
        }
        let _ = fs::remove_dir_all(dir);
        (seen.expect("the GPU's heat never seen"), fans)
    }

    // At any second of the half minute a steady board's reading stands, the
    // card waking is seen within three seconds, plugged in and on battery,
    // and the fans come on.
    #[test]
    fn a_gpu_job_s_heat_reaches_the_fans_within_seconds_of_any_wake() {
        for shape in [AC_CURVE, BATTERY_CURVE] {
            for wake in 100..160 {
                let (seen, fans) = wake_to_fans(shape, wake);
                assert!(seen <= 3, "woken at {wake} s, seen {seen} s after");
                assert!(fans.is_some(), "woken at {wake} s, the fans never came on");
            }
        }
    }

    #[test]
    fn an_ec_reading_stands_for_as_long_as_it_is_let() {
        let dir = scratch("ec");
        let input = dir.join("temp3_input");
        fs::write(&input, "40000\n").unwrap();
        let mut ec = EcSensors::of(
            vec![input.clone()],
            None,
            Card::under(dir.join("none"), dir.join("nvidia-pci")),
        );
        let now = Instant::now();
        let at = |s: u64| now + Duration::from_secs(s);
        // Under a package at 60, steady once read twice.
        assert_eq!(ec.hottest(at(0), AC_CURVE, 60.0), Some(40.0));
        assert_eq!(ec.hottest(at(10), AC_CURVE, 60.0), Some(40.0));
        fs::write(&input, "80000\n").unwrap();
        assert_eq!(ec.hottest(at(25), AC_CURVE, 60.0), Some(40.0));
        assert_eq!(ec.hottest(at(40), AC_CURVE, 60.0), Some(80.0));
        // Leading now: ten seconds is all a reading stands.
        fs::write(&input, "82000\n").unwrap();
        assert_eq!(ec.hottest(at(43), AC_CURVE, 60.0), Some(80.0));
        assert_eq!(ec.hottest(at(50), AC_CURVE, 60.0), Some(82.0));
        fs::write(&input, "50000\n").unwrap();
        ec.forget();
        assert_eq!(ec.hottest(at(51), AC_CURVE, 60.0), Some(50.0));
        let _ = fs::remove_dir_all(dir);
    }

    // A second's wobble of the package's heat, -4 to 4 °C, the same each run.
    fn wobble(s: u64) -> f64 {
        ((s.wrapping_mul(2_654_435_761) >> 7) % 9) as f64 - 4.0
    }

    // An hour plugged in, stepped once a second, the package at
    // <package>(second), the card awake or asleep: how many times the EC
    // was asked, and how many sensor reads that was. The board's sensor
    // follows the package as the P1's did on 2026-12-04: its heat averaged
    // over some 40 s, 5 °C under (to within about 3 °C), in whole degrees. Run
    // after a build it is over the package, and in the curve's range.
    fn an_hour(name: &str, package: impl Fn(u64) -> f64, awake: bool) -> (u32, u32) {
        let dir = scratch(name);
        let board = dir.join("temp3_input");
        let gpu = dir.join("temp2_input");
        fs::write(&gpu, "50000\n").unwrap();
        let card = bus(&dir, if awake { "active" } else { "suspended" });
        let mut ec = EcSensors::of(vec![board.clone()], Some(gpu), card);
        let mut heat = package(0) + 10.0;
        let now = Instant::now();
        for s in 0..3600 {
            let p = package(s);
            heat += (p - heat) / 40.0;
            fs::write(&board, format!("{}\n", (heat - 5.0).round() as i64 * 1000)).unwrap();
            ec.hottest(now + Duration::from_secs(s), AC_CURVE, p);
        }
        let _ = fs::remove_dir_all(dir);
        (ec.reads, ec.sensor_reads)
    }

    // Every three seconds whenever anything was warm, as before 2026-12-03,
    // was 1,200 reads an hour plugged in, of seven sensors, the CPU's and
    // the sleeping GPU's among them. The board's sensor leading after a
    // build, or moving through one, is read every ten seconds, and the GPU's
    // only while the card is awake. Fact 56 has what the P1 measured.
    #[test]
    fn an_hour_at_rest_or_in_a_build_asks_the_ec_a_third_as_often() {
        // At rest after a build: the package at 56 °C, the board warmer.
        let (reads, sensors) = an_hour("ec-rest", |s| 56.0 + wobble(s), false);
        assert!(reads <= 400, "{reads}");
        assert_eq!(sensors, reads);
        // A build: forty seconds of compiling at 92 °C, twenty-five of
        // linking at 76.
        let build = |s: u64| if s % 65 < 40 { 92.0 } else { 76.0 } + wobble(s);
        let (reads, sensors) = an_hour("ec-build", build, false);
        assert!(reads <= 400, "{reads}");
        assert_eq!(sensors, reads);
        // The card awake: as often as before, and its sensor too.
        assert_eq!(an_hour("ec-card-hour", build, true), (1200, 2400));
    }
}
