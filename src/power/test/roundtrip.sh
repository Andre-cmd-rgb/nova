#!/bin/bash
# Every tunable saves the firmware's value on the way to battery and puts it
# back on AC. That is easy to get wrong in ways nothing notices until you
# unplug for a week — the runtime-PM state file was truncated on every battery
# run for a while, so AC had nothing to restore and nobody saw it.
#
# The functions read their paths from globals, so the test points them at
# temporary files and drives the round trips directly. No root, no sysfs.
# The globals set here are read by the library half it sources.
# shellcheck disable=SC2034
set -uo pipefail
HERE=$(cd -- "$(dirname -- "$0")" && pwd)
TOOL=$HERE/../bin/nova-power
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# systemctl itself is never run: one first on PATH notes each call that got
# past the stubs, and fails it, and the last check wants none. A stub that
# went missing for a while fails the run, as one never there does.
mkdir -p "$T/bin"
printf '#!/bin/sh\necho "$*" >>"%s/systemctl-calls"\nexit 1\n' "$T" >"$T/bin/systemctl"
chmod +x "$T/bin/systemctl"
PATH=$T/bin:$PATH

# Everything above the dispatch is the library half.
sed '/^cmd=\${1:-/,$d' "$TOOL" > "$T/lib.sh"
grep -q '^aspm()' "$T/lib.sh" || { echo "could not extract the library half of $TOOL"; exit 1; }
NOVA_POWER_CONFIG=/dev/null NOVA_POWER_CONFIG_D=$T/no-conf.d . "$T/lib.sh"

# Every /run path the library consults has to be redirected before the first
# tunable is exercised. This was learned the moment nova-powerd was
# actually installed: the real /run/nova-powerd.owns-cpu appeared, the
# library correctly stood down from the CPU registers, and eight checks that
# had passed all day started failing on a machine that was working perfectly.
# A test that reads host state is not a test.
BOOST_STATE=$T/boost
DAEMON_OWNS_CPU=$T/owns-cpu
DAEMON_STATE=$T/dstate
GPU_MANUAL=$T/gpu-manual GPU_MANUAL_OFF=$T/gpu-manual-off
GPU_MODE_FILE=$T/gpu-mode
RUNTIME_PM_STATE=$T/runtime-pm
USBHID_IGNORELED=$T/ignoreled
USBHID_STATE=$T/ignoreled-state
# And the /sys paths the charger's side reads beyond the supplies: a monitor
# charging this computer on USB-C would otherwise make the side ac, and a
# display on this one's own outputs would make a hub a desk.
TYPEC=$T/typec DRM=$T/drm USB_C_STATE=$T/usb-c
# The machine the policy is for, whatever this one is: the readout says the
# policy's side there (shown_side), and systemd's elsewhere.
DMI_ID=$T/dmi PORTABLE_MARKER=$T/portable
mkdir -p "$DMI_ID"
echo 'ThinkPad P1 Gen 4i' >"$DMI_ID/product_version"
# The retry timer is noted, never started.
gpu_retry_later() { echo retry >>"$T/retry"; }
# Nor is power-profiles-daemon asked, nor its saved state touched: the mode
# is noted, with the side the shell had been told when it was set, and
# "may start it" where the call could have started the daemon.
# A stub of systemctl further down hands back this one when it is done.
PPD_UP=1 PPD_STATE=$T/ppd-state.ini
ppd_systemctl() {
  systemctl() {
    if [[ $* == "is-active --quiet power-profiles-daemon.service" ]]; then ((PPD_UP)); else command systemctl "$@"; fi
  }
}
ppd_systemctl
busctl() {
  local start=' may start it'
  [[ " $* " != *" --auto-start=no "* ]] || start=''
  echo "${*: -1} after ${POWER_SOURCE_STATE:+$(cat "$POWER_SOURCE_STATE" 2>/dev/null)}$start" >>"$T/modes"
}

fail=0
chk() {
  if [[ $2 == "$3" ]]; then printf '  ok   %s\n' "$1"
  else printf '  FAIL %s: got %q want %q\n' "$1" "$2" "$3"; fail=1; fi
}

ASPM_ON_BAT=powersave ASPM_POLICY=$T/aspm ASPM_STATE=$T/aspm.state ASPM_PCI=$T/pci-aspm
mkdir -p "$ASPM_PCI/0000:00:1d.0/link"
: >"$ASPM_PCI/0000:00:1d.0/link/l1_aspm"
echo '[default] performance powersave powersupersave' >"$ASPM_POLICY"
aspm battery
chk "aspm battery writes policy"   "$(cat "$ASPM_POLICY")" "powersave"
chk "aspm battery saves original"  "$(cat "$ASPM_STATE")"  "default"
aspm battery
chk "aspm battery idempotent"      "$(cat "$ASPM_STATE")"  "default"
aspm ac
chk "aspm ac restores"             "$(cat "$ASPM_POLICY")" "default"
chk "aspm ac clears state"         "$([[ -e $ASPM_STATE ]] && echo yes || echo no)" "no"
# Links with no control of their own: the firmware keeps ASPM, and the
# policy is left alone and said to be its.
rm -f "$ASPM_PCI/0000:00:1d.0/link/l1_aspm"
aspm battery
chk "aspm held by firmware is left"  "$(cat "$ASPM_POLICY")" "default"
chk "  and said to be the firmware's" "$(aspm_policy)" "the firmware's"

NMI_WATCHDOG_ON_BAT=off NMI_WATCHDOG=$T/nmi NMI_STATE=$T/nmi.state
echo 1 >"$NMI_WATCHDOG"
nmi_watchdog battery
chk "nmi battery disables"         "$(cat "$NMI_WATCHDOG")" "0"
nmi_watchdog ac
chk "nmi ac restores"              "$(cat "$NMI_WATCHDOG")" "1"

PL1_ON_BAT=30 RAPL_PL1=$T/pl1 RAPL_WINDOW=$T/win RAPL_STATE=$T/rapl.state
echo 109000000 >"$RAPL_PL1"; echo 55967744 >"$RAPL_WINDOW"
power_limit battery
chk "pl1 battery sets limit"       "$(cat "$RAPL_PL1")"    "30000000"
chk "pl1 battery shortens window"  "$(cat "$RAPL_WINDOW")" "10000000"
power_limit ac
chk "pl1 ac restores limit"        "$(cat "$RAPL_PL1")"    "109000000"
chk "pl1 ac restores window"       "$(cat "$RAPL_WINDOW")" "55967744"

# A bad wattage must be refused, not applied: this runs as root against a
# register that decides how much power the package may draw.
for bad in 2 abc -5 ''; do
  PL1_ON_BAT=$bad; echo 109000000 >"$RAPL_PL1"
  power_limit battery >/dev/null 2>&1
  chk "pl1 refuses '$bad'"         "$(cat "$RAPL_PL1")"    "109000000"
done

# PL2 is the burst limit and rides in the same state file, which grew a third
# field when it was added. Both halves round trip together.
PL1_ON_BAT=30 PL2_ON_BAT=45 RAPL_PL2=$T/pl2
echo 109000000 >"$RAPL_PL1"; echo 55967744 >"$RAPL_WINDOW"; echo 135000000 >"$RAPL_PL2"
rm -f "$RAPL_STATE"
power_limit battery
chk "pl2 battery sets burst"       "$(cat "$RAPL_PL2")"    "45000000"
power_limit ac
chk "pl2 ac restores burst"        "$(cat "$RAPL_PL2")"    "135000000"
chk "pl2 ac restores sustained"    "$(cat "$RAPL_PL1")"    "109000000"

# A burst limit under the sustained limit is a contradiction. PL1 must still be
# applied — refusing the whole function over PL2 would silently drop the knob
# that actually matters under load.
PL1_ON_BAT=30 PL2_ON_BAT=20
echo 109000000 >"$RAPL_PL1"; echo 135000000 >"$RAPL_PL2"; rm -f "$RAPL_STATE"
power_limit battery >/dev/null 2>&1
chk "pl2 below pl1 ignored"        "$(cat "$RAPL_PL2")"    "135000000"
chk "pl1 still applied"            "$(cat "$RAPL_PL1")"    "30000000"
power_limit ac

# A state file written before PL2 existed has two fields. /run is a tmpfs so
# this only happens across an upgrade inside one boot, which is exactly when
# nobody is looking.
PL1_ON_BAT=30 PL2_ON_BAT=45
echo 109000000 >"$RAPL_PL1"; echo 135000000 >"$RAPL_PL2"
printf '99000000 55967744\n' >"$RAPL_STATE"
power_limit ac
chk "pl2 tolerates a short state"  "$(cat "$RAPL_PL1")"    "99000000"
chk "pl2 left alone when unrecorded" "$(cat "$RAPL_PL2")"  "135000000"

# The PL1 in force is the lower of the two copies, and status says which.
RAPL_MMIO_PL1=$T/mmio-pl1
echo 109000000 >"$RAPL_PL1"; echo 30000000 >"$RAPL_MMIO_PL1"
chk "pl1 in force: the lower copy"   "$(pl1_in_force)" "30000000"
chk "  and said to be the firmware's" "$(pl1_now)" "30 W over 56s, the firmware's copy"
echo 109000000 >"$RAPL_MMIO_PL1"
chk "pl1 in force: copies agree"      "$(pl1_now)" "109 W over 56s"
echo 120000000 >"$RAPL_MMIO_PL1"
chk "pl1 in force: the MSR when lower" "$(pl1_in_force)" "109000000"
rm -f "$RAPL_MMIO_PL1"
chk "pl1 in force: no second copy"    "$(pl1_in_force)" "109000000"

# The frequency ceiling. Percent of the P-state range, and the driver rejects a
# maximum below the minimum, so that has to be caught here rather than by a
# write that fails silently.
CPU_MAX_PCT_ON_BAT=60 PSTATE_MAX=$T/maxpct PSTATE_MIN=$T/minpct PSTATE_STATE=$T/pct.state
echo 100 >"$PSTATE_MAX"; echo 16 >"$PSTATE_MIN"
cpu_ceiling battery
chk "ceiling battery caps"         "$(cat "$PSTATE_MAX")"  "60"
chk "ceiling battery saves"        "$(cat "$PSTATE_STATE")" "100"
cpu_ceiling ac
chk "ceiling ac restores"          "$(cat "$PSTATE_MAX")"  "100"
chk "ceiling ac clears state"      "$([[ -e $PSTATE_STATE ]] && echo yes || echo no)" "no"

for bad in 0 101 abc ''; do
  CPU_MAX_PCT_ON_BAT=$bad; echo 100 >"$PSTATE_MAX"
  cpu_ceiling battery >/dev/null 2>&1
  chk "ceiling refuses '$bad'"     "$(cat "$PSTATE_MAX")"  "100"
done
CPU_MAX_PCT_ON_BAT=10; echo 100 >"$PSTATE_MAX"
cpu_ceiling battery >/dev/null 2>&1
chk "ceiling refuses below min"    "$(cat "$PSTATE_MAX")"  "100"

# A boost must survive a resume, and the resume hook re-runs the whole battery
# policy. If the guard is missing, a build loses its headroom halfway through
# and nothing says why.
CPU_MAX_PCT_ON_BAT=60 PL1_ON_BAT=30 PL2_ON_BAT=45
echo 100 >"$PSTATE_MAX"; echo 109000000 >"$RAPL_PL1"; echo 135000000 >"$RAPL_PL2"
rm -f "$RAPL_STATE" "$PSTATE_STATE"
: >"$BOOST_STATE"
cpu_ceiling battery
power_limit battery
chk "boost blocks the ceiling"     "$(cat "$PSTATE_MAX")"  "100"
chk "boost blocks the power limit" "$(cat "$RAPL_PL1")"    "109000000"
rm -f "$BOOST_STATE"
cpu_ceiling battery
power_limit battery
chk "caps return once boost ends"  "$(cat "$PSTATE_MAX")"  "60"
chk "limits return once boost ends" "$(cat "$RAPL_PL1")"   "30000000"

# The governor owns PL1, PL2 and the ceiling whenever it is running, and this
# file must stand down. Two writers on the same register is fact 4 again, and
# the symptom would be the tiers being overwritten once every plug event by
# limits nobody asked for.
CPU_MAX_PCT_ON_BAT=60 PL1_ON_BAT=30 PL2_ON_BAT=45
echo 100 >"$PSTATE_MAX"; echo 109000000 >"$RAPL_PL1"; echo 135000000 >"$RAPL_PL2"
rm -f "$RAPL_STATE" "$PSTATE_STATE" "$BOOST_STATE"
: >"$DAEMON_OWNS_CPU"
power_limit battery
cpu_ceiling battery
chk "daemon owns the power limit"  "$(cat "$RAPL_PL1")"    "109000000"
chk "daemon owns the ceiling"      "$(cat "$PSTATE_MAX")"  "100"
chk "governor row reads the state" "$(governor_now)"       "starting up"
echo 'battery/full 91 74 held 23.4' >"$DAEMON_STATE"
chk "governor row formats state"   "$(governor_now)" "battery/full, 91% busy, 74 C, fans held, 23.4 W"
echo 'ac 3 51 auto ?' >"$DAEMON_STATE"
chk "governor row before a reading" "$(governor_now)" "ac, 3% busy, 51 C, fans auto"
echo 'battery/full 91 74 held' >"$DAEMON_STATE"
chk "governor row, an older daemon" "$(governor_now)" "battery/full, 91% busy, 74 C, fans held"
rm -f "$DAEMON_OWNS_CPU"
chk "governor row when absent"     "$(governor_now)"       "not running"
power_limit battery
cpu_ceiling battery
chk "caps return without a daemon" "$(cat "$RAPL_PL1")"    "30000000"

# Wi-Fi power save. There is no file to inspect afterwards — the flag lives in
# the driver — so `iw` is replaced by a stub that records its arguments. That
# is the whole reason wifi_powersave calls "$IW" rather than iw: an untested
# on/off mapping that turns the radio's power save off on battery would look
# exactly like a working one.
mkdir -p "$T/bin"
cat >"$T/bin/iw" <<'STUB'
#!/bin/sh
echo "$*" >>"$IW_LOG"
[ "$2" = get ] || [ "$3" = get ] || exit 0
echo "	Power save: on"
STUB
chmod +x "$T/bin/iw"
export IW_LOG=$T/iw.log
IW=$T/bin/iw
WIFI_NET_DIR=$T/net
mkdir -p "$WIFI_NET_DIR/wlp9s0/wireless" "$WIFI_NET_DIR/lo"

chk "wifi finds only wireless devices" "$(wifi_devices | tr '\n' ' ')" "wlp9s0 "

WIFI_POWERSAVE_ON_BAT=on
: >"$IW_LOG"; wifi_powersave battery
chk "wifi battery enables"         "$(cat "$IW_LOG")" "dev wlp9s0 set power_save on"
: >"$IW_LOG"; wifi_powersave ac
chk "wifi ac disables"             "$(cat "$IW_LOG")" "dev wlp9s0 set power_save off"

# The knob is the user's way of disagreeing with the AX210 reasoning, so it has
# to stop the write, not just change what is written.
WIFI_POWERSAVE_ON_BAT=off
: >"$IW_LOG"; wifi_powersave battery
chk "wifi off knob writes nothing"  "$(cat "$IW_LOG")" ""

# status runs unprivileged and must never print a bare label with no value.
WIFI_POWERSAVE_ON_BAT=on
chk "wifi status reads the flag"    "$(wifi_powersave_now)" "wlp9s0 on"
WIFI_NET_DIR=$T/net-empty; mkdir -p "$WIFI_NET_DIR"
chk "wifi status with no radio"     "$(wifi_powersave_now)" "no wireless device"
WIFI_NET_DIR=$T/net

# doctor's boot figures. An awk program printed a label and no number for two
# commits because the only run during development hit the root guard, so
# anything with awk in it gets driven against real input here. efivarfs puts
# four attribute bytes in front of the value, which is the part that is easy
# to be off by one on.
EFIVARS=$T/efivars; mkdir -p "$EFIVARS"
efivar() { printf '\x07\x00\x00\x00%s' "$2" >"$EFIVARS/$1-8be4df61-93ca-11d2-aa0d-00e098032b8c"; }

efivar LoaderTimeInitUSec 11496098
efivar LoaderTimeExecUSec 20604018
chk "boot firmware figure"  "$(boot_timing | sed -n 1p)" "    firmware (POST)         11.50 s"
chk "boot loader figure"    "$(boot_timing | sed -n 2p)" "    boot loader              9.11 s"

# Nothing to print is a legitimate answer, and must not be a blank number.
rm -f "$EFIVARS"/LoaderTimeExecUSec-*
chk "boot half-recorded"    "$(boot_timing; echo "rc=$?")" "rc=1"
rm -f "$EFIVARS"/LoaderTime*
chk "boot unrecorded"       "$(boot_timing; echo "rc=$?")" "rc=1"

# Firmware can write anything into an efivar; a garbage value must not reach awk.
efivar LoaderTimeInitUSec 11496098
efivar LoaderTimeExecUSec 'not-a-number'
chk "boot rejects garbage"  "$(boot_timing; echo "rc=$?")" "rc=1"
efivar LoaderTimeExecUSec 900
chk "boot rejects backwards" "$(boot_timing; echo "rc=$?")" "rc=1"

# doctor's last sleep: nova-hw-last-sleep against a /sys of the test's, and on
# AMD what held the chip awake, from amd_pmc's smu_fw_info as the kernel
# prints it (its smu_fw_info_show: "%-8s : %lld" under "=== Active time (in us) ===").
LAST_SLEEP=$HERE/../../cli/bin/nova-hw-last-sleep LAST_SLEEP_SYS=$T/sys AMD_PMC=$T/amd_pmc
stats=$LAST_SLEEP_SYS/power/suspend_stats
mkdir -p "$stats" "$AMD_PMC" "$LAST_SLEEP_SYS/bus/platform/drivers/amd_pmc"
echo '[s2idle]' >"$LAST_SLEEP_SYS/power/mem_sleep"
echo 4 >"$stats/success"
# amd_pmc's largest figure, 2^64 - 1, which bash's arithmetic takes for -1.
echo 18446744073709551615 >"$stats/max_hw_sleep"
echo 8075300000 >"$stats/last_hw_sleep"
chk "last sleep in hours"   "$(last_sleep)" "    in deep sleep          2 h 14 min"
echo 754000000 >"$stats/last_hw_sleep"
chk "last sleep in minutes" "$(last_sleep)" "    in deep sleep          12 min 34 s"
echo 0 >"$stats/last_hw_sleep"
chk "last sleep not deep"   "$(last_sleep)" "    never in deep sleep: something kept the processor awake"
# Intel's pmc_core: deep, for a time it counts in 32 bits.
rmdir "$LAST_SLEEP_SYS/bus/platform/drivers/amd_pmc"
echo 523986009990 >"$stats/max_hw_sleep"
echo 754000000 >"$stats/last_hw_sleep"
chk "last sleep on Intel"   "$(last_sleep)" "    in deep sleep          yes"
mkdir -p "$LAST_SLEEP_SYS/bus/platform/drivers/amd_pmc"
echo 0 >"$stats/success"
chk "no sleep yet"          "$(last_sleep; echo "rc=$?")" "rc=1"
echo 4 >"$stats/success"
echo 's2idle [deep]' >"$LAST_SLEEP_SYS/power/mem_sleep"
chk "S3 says nothing"       "$(last_sleep; echo "rc=$?")" "rc=1"
echo '[s2idle]' >"$LAST_SLEEP_SYS/power/mem_sleep"
echo 0 >"$stats/max_hw_sleep"
chk "no driver says nothing" "$(last_sleep; echo "rc=$?")" "rc=1"
echo 18446744073709551615 >"$stats/max_hw_sleep"
printf '\n=== SMU Statistics ===\nTable Version: 3\nHint Count: 1\nLast S0i3 Status: Unknown/Fail\nTime (in us) to S0i3: 0\nTime (in us) in S0i3: 0\nTime (in us) to resume from S0i3: 0\n\n=== Active time (in us) ===\nDISPLAY  : 0\nCPU      : 120000\nGFX      : 0\nUSB3_0   : 601500000\nNBIO     : 2000000\nACP      : 0\n' >"$AMD_PMC/smu_fw_info"
chk "amd blockers, longest first" "$(amd_sleep_blockers | tr -s ' ' | paste -sd'|')" " USB3_0 601.5 s not ready| NBIO 2.0 s not ready| CPU 0.1 s not ready"
sed -i 's/Unknown\/Fail/Success/' "$AMD_PMC/smu_fw_info"
chk "amd blockers after a good sleep" "$(amd_sleep_blockers; echo "rc=$?")" "rc=1"

# What the power mode set the processor to, as each driver keeps it: AMD's
# boost per policy, acpi-cpufreq's for the whole CPU, Intel's as no_turbo.
CPUFREQ=$T/cpufreq PSTATE_NO_TURBO=$T/no_turbo
mkdir -p "$CPUFREQ/policy0"
printf '%s\n' amd-pstate-epp >"$CPUFREQ/policy0/scaling_driver"
printf '%s\n' powersave >"$CPUFREQ/policy0/scaling_governor"
printf '%s\n' power >"$CPUFREQ/policy0/energy_performance_preference"
echo 0 >"$CPUFREQ/policy0/boost"
chk "cpu on AMD, power saver"  "$(cpu_policy)" "amd-pstate-epp, powersave, EPP power, boost off"
printf '%s\n' performance >"$CPUFREQ/policy0/scaling_governor"
printf '%s\n' performance >"$CPUFREQ/policy0/energy_performance_preference"
echo 1 >"$CPUFREQ/policy0/boost"
chk "cpu on AMD, performance"  "$(cpu_policy)" "amd-pstate-epp, performance, EPP performance, boost on"
rm "$CPUFREQ/policy0/boost"
printf '%s\n' intel_pstate >"$CPUFREQ/policy0/scaling_driver"
printf '%s\n' powersave >"$CPUFREQ/policy0/scaling_governor"
printf '%s\n' balance_power >"$CPUFREQ/policy0/energy_performance_preference"
echo 0 >"$PSTATE_NO_TURBO"
chk "cpu on Intel"             "$(cpu_policy)" "intel_pstate, powersave, EPP balance_power, boost on"
echo 1 >"$PSTATE_NO_TURBO"
chk "cpu on Intel, no turbo"   "$(cpu_policy)" "intel_pstate, powersave, EPP balance_power, boost off"
rm "$PSTATE_NO_TURBO" "$CPUFREQ/policy0/energy_performance_preference"
printf '%s\n' acpi-cpufreq >"$CPUFREQ/policy0/scaling_driver"
printf '%s\n' schedutil >"$CPUFREQ/policy0/scaling_governor"
echo 1 >"$CPUFREQ/boost"
chk "cpu on acpi-cpufreq"      "$(cpu_policy)" "acpi-cpufreq, schedutil, boost on"
rm -r "$CPUFREQ"
chk "cpu with no driver"       "$(cpu_policy)" "no frequency driver"

# ---------------------------------------------------------------- the GPU half
#
# This is the part that used to decline 96 times a fortnight with a message
# that named nothing. All three functions read kernel surfaces, so they get a
# fixture built from what this machine actually prints — fact 18: an awk
# program that has never been run against real input is not known to work.

SYS_PCI=$T/pci
DEV_DRI=$T/dri
PROC_MODULES=$T/modules
NVIDIA_PCI=0000:01:00.0

# /proc/modules as it reads with the card bound. Field 3 is the reference
# count, field 4 the modules holding those references; "-" there means the
# references are open file descriptors, which is the case worth naming.
cat >"$PROC_MODULES" <<'MODS'
nvidia_drm 131072 4 - Live 0xffffffffc2a00000 (POE)
nvidia_modeset 1572864 6 nvidia_drm, Live 0xffffffffc2880000 (POE)
nvidia_uvm 3407872 0 - Live 0xffffffffc2500000 (POE)
nvidia 95420416 20 nvidia_uvm,nvidia_modeset, Live 0xffffffffc0a00000 (POE)
i915 4articulate 0 - Live 0xffffffffc0000000
MODS

chk "module_refs names the fd holder"  "$(module_refs nvidia_drm)"      "4, held by -"
chk "module_refs names module holders" "$(module_refs nvidia_modeset)"  "6, held by nvidia_drm,"
chk "module_refs on an absent module"  "$(module_refs nvidia_peermem)"  ""
chk "all four still loaded"            "$(modules_still_loaded)" \
                                       "nvidia_drm nvidia_modeset nvidia_uvm nvidia"

: >"$PROC_MODULES"
chk "none loaded reads empty"          "$(modules_still_loaded)" ""

# A partial unload is the state that matters: gpu_off must not conclude it is
# finished while one module is still resident holding the card.
echo 'nvidia 95420416 0 - Live 0xffffffffc0a00000 (POE)' >"$PROC_MODULES"
chk "a single survivor is reported"    "$(modules_still_loaded)" "nvidia"

# gpu_drm_nodes: `modeset=1` gives the card a DRM node, and an fd on that node
# pins nvidia_drm exactly as hard as an fd on /dev/nvidia0. Numbering is probe
# order, so the node is read off the device and never assumed to be card0.
mkdir -p "$SYS_PCI/$NVIDIA_PCI/drm/card0" "$SYS_PCI/$NVIDIA_PCI/drm/renderD128"
mkdir -p "$SYS_PCI/$NVIDIA_PCI/drm/card0-DP-1" "$DEV_DRI"
touch "$DEV_DRI/card0" "$DEV_DRI/renderD128"
chk "drm nodes found off the device"   "$(gpu_drm_nodes | tr '\n' ' ')" \
                                       "$DEV_DRI/card0 $DEV_DRI/renderD128 "

# The card/render split, which is the whole of fact 48. On any logind system
# the card node is open for the life of the session by systemd, logind and the
# compositor on a completely idle card, so it must never reach the veto. The
# render node means somebody is actually drawing on the card, so it must.
chk "render nodes alone"               "$(gpu_drm_nodes render | tr '\n' ' ')" \
                                       "$DEV_DRI/renderD128 "
chk "card nodes alone"                 "$(gpu_drm_nodes card | tr '\n' ' ')" \
                                       "$DEV_DRI/card0 "

# fuser is shadowed to put holders on the card node and nowhere else — the
# exact shape that declined every two minutes for five hours on 2026-09-04.
fuser() { case $1 in */card0) echo ' 814 1393' ;; *) return 1 ;; esac; }
chk "card-node holders do not veto"    "$(gpu_consumers)" ""
chk "  and are still named on failure" "$(gpu_users)" "814 1393 "

# A holder on the render node is a real user, and switching off underneath it
# is the thing this tool must not do.
fuser() { case $1 in */renderD128) echo ' 40094' ;; *) return 1 ;; esac; }
chk "render-node holder vetoes"        "$(gpu_consumers)" "40094 "
unset -f fuser

# A connector directory is not a node. Listing card0-DP-1 would hand fuser a
# path that does not exist and quietly return no holders for the real one.
rm -f "$DEV_DRI/renderD128"
chk "a node with no /dev entry is skipped" "$(gpu_drm_nodes | tr '\n' ' ')" \
                                           "$DEV_DRI/card0 "

# Off the bus there is no drm/ directory at all, and the glob must not leak
# its own unexpanded pattern into a path fuser would then be handed.
rm -rf "${SYS_PCI:?}/${NVIDIA_PCI:?}"
chk "no device means no nodes"         "$(gpu_drm_nodes)" ""
chk "gpu_present false once removed"   "$(gpu_present && echo yes || echo no)" "no"

# The PCI removal path, which is the one that has cost this machine a panic.
# Highest function first, so function 0 — and the card's power — goes last.
mkdir -p "$SYS_PCI/0000:01:00.0" "$SYS_PCI/0000:01:00.1"
: >"$SYS_PCI/0000:01:00.0/remove"; : >"$SYS_PCI/0000:01:00.1/remove"
chk "both functions enumerated"        "$(gpu_slot_functions | tr '\n' ' ')" \
                                       "0000:01:00.0 0000:01:00.1 "

# The retry is the new behaviour and the reason the boot case stopped costing
# two minutes, so it is driven directly. `modprobe` and `sleep` are shadowed:
# the point is the control flow, and a test that waits six real seconds to
# prove it waited is its own kind of bug.
attempts=0
sleep() { :; }
modprobe() {
  # -r <module>: drop it from the fixture, standing in for a real unload.
  local m=${3:-$2}
  ((attempts++))
  ((attempts > unload_frees_after)) || return 1
  # `|| true`, because grep exits 1 when it filters out every line — which is
  # exactly what removing the last module looks like, and without this the
  # shim silently kept it.
  grep -v "^$m " "$PROC_MODULES" >"$PROC_MODULES.tmp" || true
  mv "$PROC_MODULES.tmp" "$PROC_MODULES"
}
fixture() {
  cat >"$PROC_MODULES" <<'MODS'
nvidia_drm 131072 4 - Live 0x0 (POE)
nvidia_modeset 1572864 6 nvidia_drm, Live 0x0 (POE)
nvidia_uvm 3407872 0 - Live 0x0 (POE)
nvidia 95420416 20 nvidia_uvm,nvidia_modeset, Live 0x0 (POE)
MODS
}

# A holder that lets go straight away: one pass, no waiting.
fixture; attempts=0; unload_frees_after=0
out=$(unload_nvidia_modules 2>&1); rc=$?
chk "unload succeeds when nothing holds"  "$rc"  "0"
chk "  and says nothing while succeeding" "$out" ""
chk "  and leaves the fixture empty"      "$(modules_still_loaded)" ""

# A transient holder — the greeter on its way out, a udev worker still
# settling. This is the case that used to hand the whole question to a timer
# two minutes away, with the card powered for the whole gap.
fixture; attempts=0; unload_frees_after=4
out=$(unload_nvidia_modules 2>&1); rc=$?
chk "unload retries past a transient hold" "$rc" "0"
chk "  and clears every module"            "$(modules_still_loaded)" ""

# A real holder: decline, and name it. The old message named nothing at all.
fixture; attempts=0; unload_frees_after=9999
out=$(unload_nvidia_modules 2>&1); rc=$?
chk "unload gives up on a real holder"     "$rc" "1"
chk "  and names the module"     "$(grep -c 'nvidia_drm would not unload' <<<"$out")" "1"
chk "  and quotes the refcount"  "$(grep -c 'refs: 4, held by -'          <<<"$out")" "1"
unset -f modprobe sleep

# ---------------------------------------------------------------- the charger

# The slim-tip adapter shows on the mains supply alone, a USB-C charger on its
# port's as well (fact 59). A device's own supply is no charger of the
# computer's, whatever its type.
SUPPLIES=$T/chargers POWER_SOURCE_STATE=$T/source
port=$SUPPLIES/ucsi-source-psy-USBC000:001 port1=$SUPPLIES/ucsi-source-psy-USBC000:002
mkdir -p "$SUPPLIES/AC" "$port" "$port1" "$SUPPLIES/a-device"
echo Mains >"$SUPPLIES/AC/type"
echo USB >"$port/type"; echo System >"$port/scope"
echo USB >"$port1/type"; echo System >"$port1/scope"; echo 0 >"$port1/online"
echo USB >"$SUPPLIES/a-device/type"; echo Device >"$SUPPLIES/a-device/scope"; echo 1 >"$SUPPLIES/a-device/online"
plug() { echo "$1" >"$SUPPLIES/AC/online"; echo "$2" >"$port/online"; echo "${3:-0}" >"$port1/online"; }
# The side, and that on_ac agrees with it.
policy() {
  local side; side=$(power_side)
  if on_ac; then [[ $side == ac ]] || echo "on_ac, but $side"; fi
  echo "$side"
}
USB_C_CHARGER=battery
plug 1 0; chk "the slim-tip adapter: full power"       "$(policy)" ac
plug 1 1; chk "USB-C: the battery's policy, charging"  "$(policy)" usb-c
plug 0 1; chk "  its port showing first"               "$(policy)" usb-c
plug 0 0; chk "unplugged, a device's supply online"    "$(policy)" battery
USB_C_CHARGER=ac
plug 1 1; chk "USB-C without the profile: full power"  "$(policy)" ac
plug 0 1; chk "  the mains supply alone decides"       "$(policy)" battery

# Plugged in from the battery's policy with the mains supply alone showing,
# the port is given a moment; it is not waited for from AC, nor with USB-C
# full power.
USB_C_CHARGER=battery
sleep() { echo tick >>"$T/ticks"; (($(wc -l <"$T/ticks") == 3)) && echo 1 >"$port/online"; return 0; }
plug 1 0; echo battery >"$POWER_SOURCE_STATE"; : >"$T/ticks"
chk "a port that shows late is waited for"     "$(usb_c_settle)" "the charger is on USB-C: its port showed it after 0.3 s"
chk "  and is the battery's policy"            "$(policy)" usb-c
sleep() { echo tick >>"$T/ticks"; }
plug 1 0; : >"$T/ticks"
chk "the slim-tip adapter: a wait, said not"   "$(usb_c_settle)" ""
chk "  of two seconds"                         "$(wc -l <"$T/ticks")" 20
echo ac >"$POWER_SOURCE_STATE"; : >"$T/ticks"; usb_c_settle
chk "from AC, no wait"                         "$(wc -l <"$T/ticks")" 0
echo battery >"$POWER_SOURCE_STATE"; USB_C_CHARGER=ac; usb_c_settle
chk "USB-C full power, no wait"                "$(wc -l <"$T/ticks")" 0
sleep() { :; }

# A desk that charges it on USB-C, a monitor or a dock, is the plugged-in
# policy, whatever else is in (fact 59, 12-05): Andre's L27h-4A, beside the
# slim-tip adapter, had the battery's policy. Its port takes power in, by
# its own supply (port0's is UCSI's connector 1, :001), the partner has the
# monitor's hub linked under it, as the kernel links it, a hub with its own
# power, and a display is connected (the L27h-4A is DP-5, on the discrete
# card). A brick's partner has only its own links.
typec_port() { # n role [usb hub [bmAttributes]]
  local port=$TYPEC/port$1 partner=$TYPEC/port$1-partner
  rm -rf "$partner"; mkdir -p "$port" "$partner/pd1" "$T/ucsi/USBC000:00"
  echo "$2" >"$port/power_role"
  ln -sfn "$T/ucsi/USBC000:00" "$port/device"
  ln -s "$port" "$partner/device"; ln -s "$partner/pd1" "$partner/usb_power_delivery"
  [[ -z ${3:-} ]] && return 0
  mkdir -p "$T/usb-c-bus/$3"; echo 17ef >"$T/usb-c-bus/$3/idVendor"
  echo 09 >"$T/usb-c-bus/$3/bDeviceClass"; echo removable >"$T/usb-c-bus/$3/removable"
  echo "${4:-e0}" >"$T/usb-c-bus/$3/bmAttributes"
  ln -s "$T/usb-c-bus/$3" "$partner/$3"
}
mkdir -p "$DRM/card1-eDP-1" "$DRM/card0-DP-5"
echo connected >"$DRM/card1-eDP-1/status"
display() { echo "$1" >"$DRM/card0-DP-5/status"; }
display connected
USB_C_CHARGER=battery
rm -rf "$TYPEC"
typec_port 0 '[sink]'
plug 1 1; chk "a brick: the battery's policy"         "$(policy)" usb-c
typec_port 0 '[sink]' 3-4
plug 0 1; chk "a monitor with a hub: the desk"         "$(policy)" ac
plug 1 1; chk "  beside the slim-tip adapter too"      "$(policy)" ac
typec_port 0 '[sink]'
plug 1 0; chk "the slim-tip adapter alone: full power" "$(policy)" ac
plug 0 0; chk "nothing: battery"                       "$(policy)" battery
# A dock the computer powers is no charger of its: a brick on the other port
# (its own supply, :002) is the battery's policy all the same.
typec_port 0 '[source]' 3-4; typec_port 1 '[sink]'
plug 1 0 1; chk "a dock it powers, a brick beside: the battery's" "$(policy)" usb-c
# A port that says it takes power in counts by its own supply, the one the
# charger shows on: a hub on port1, whose supply is off, is no desk for the
# brick on port0 (recheck172's P3).
typec_port 0 '[sink]'; typec_port 1 '[sink]' 3-2
plug 1 1 0; chk "a brick, a hub on the other port: the battery's" "$(policy)" usb-c
# A travel hub that passes a brick's charge through says it has its own
# power too: with no display it is a bag, not a desk (recheck172's P2), and
# the computer's own panel is no display of a desk's.
typec_port 1 '[source]'; typec_port 0 '[sink]' 3-1
display disconnected
plug 1 1; chk "a travel hub with a brick in it: the battery's" "$(policy)" usb-c
display connected
chk "  with a display on it: the desk"         "$(policy)" ac
# A hub the port powers is no desk's.
typec_port 0 '[sink]' 3-1 80
chk "a hub the computer powers: the battery's" "$(policy)" usb-c
rm -rf "$TYPEC"

# A monitor's hub that shows behind its port after the supply: the policy
# run at the port's own plug-in waits for it, and it is the desk; a brick
# is waited on as long at its plug-in, and stays the battery's.
rm -f "$USB_C_STATE"
typec_port 0 '[sink]'
sleep() { echo tick >>"$T/ticks"; (($(wc -l <"$T/ticks") == 4)) && typec_port 0 '[sink]' 3-4; return 0; }
plug 1 1; echo battery >"$POWER_SOURCE_STATE"; : >"$T/ticks"
chk "a monitor's hub that shows late is waited for" "$(usb_c_settle)" "the charger on USB-C is a desk: its hub and a display showed after 0.4 s"
chk "  and is the desk"                        "$(policy)" ac
typec_port 0 '[sink]'
sleep() { echo tick >>"$T/ticks"; }
: >"$T/ticks"
chk "a brick: a wait, said not"                "$(usb_c_settle)" ""
chk "  of two seconds"                         "$(wc -l <"$T/ticks")" 20
typec_port 0 '[sink]' 3-4; : >"$T/ticks"
chk "a monitor there at once: no wait"         "$(usb_c_settle)" "the charger on USB-C is a desk: its hub and a display showed after 0.0 s"
chk "  none"                                   "$(wc -l <"$T/ticks")" 0
display disconnected
sleep() { echo tick >>"$T/ticks"; (($(wc -l <"$T/ticks") == 6)) && display connected; return 0; }
: >"$T/ticks"
chk "its display, after the hub, is waited for" "$(usb_c_settle)" "the charger on USB-C is a desk: its hub and a display showed after 0.6 s"
# A charger there at the last run is not waited for again: a brick's run at
# a resume, or at another charger's plug event, is the battery's at once
# (recheck172's P4). Each run puts down the ports that take power in.
typec_port 0 '[sink]'
sleep() { echo tick >>"$T/ticks"; }
usb_c_record
chk "a run puts down the ports taking power in" "$(cat "$USB_C_STATE")" port0
: >"$T/ticks"
chk "a brick there at the last run: no wait"   "$(usb_c_settle)" ""
chk "  none"                                   "$(wc -l <"$T/ticks")" 0
typec_port 1 '[sink]'; plug 1 1 1; : >"$T/ticks"; usb_c_settle
chk "  a brick on the other port is waited at" "$(wc -l <"$T/ticks")" 20
plug 1 1 0
# From the plugged-in policy too, a port's own plug-in waits for a desk: a
# monitor plugged in beside the slim-tip adapter would otherwise have the
# battery's policy until its hub's bind.
rm -f "$USB_C_STATE"; echo ac >"$POWER_SOURCE_STATE"
sleep() { echo tick >>"$T/ticks"; (($(wc -l <"$T/ticks") == 3)) && typec_port 0 '[sink]' 3-4; return 0; }
typec_port 0 '[sink]'; : >"$T/ticks"
chk "from AC, a monitor's hub at its plug-in is waited for" "$(usb_c_settle)" "the charger on USB-C is a desk: its hub and a display showed after 0.3 s"
USB_C_CHARGER=ac; usb_c_record
chk "with USB-C full power, no ports are put down" "$([[ -e $USB_C_STATE ]] && echo there)" ""
USB_C_CHARGER=battery; echo battery >"$POWER_SOURCE_STATE"

# At the desk, the monitor's hub away a moment while it still charges (its
# USB enumerated again after a resume, a KVM switch, its USB off in
# standby): the run waits for it as at a plug-in, and keeps the plugged-in
# policy, with no battery run between (recheck172's F1).
rm -f "$USB_C_STATE"; typec_port 1 '[source]'
typec_port 0 '[sink]' 3-4; plug 1 1; echo ac >"$POWER_SOURCE_STATE"
usb_c_record ac
chk "a desk is put down as one"                "$(cat "$USB_C_STATE")" "port0 desk"
typec_port 0 '[sink]'
sleep() { echo tick >>"$T/ticks"; (($(wc -l <"$T/ticks") == 5)) && typec_port 0 '[sink]' 3-4; return 0; }
: >"$T/ticks"
chk "at the desk, its hub away a moment is waited for" "$(usb_c_settle)" "the desk on port0 came back after 0.5 s"
chk "  and the run is the plugged-in one"      "$(if on_ac; then echo ac; else echo battery; fi)" ac
: >"$T/ticks"
chk "  there at once: no wait, said not"       "$(usb_c_settle)" ""
chk "  none"                                   "$(wc -l <"$T/ticks")" 0
typec_port 0 '[sink]'
sleep() { echo tick >>"$T/ticks"; }
: >"$T/ticks"
chk "  away longer: the battery's after 2 s"   "$(usb_c_settle)" "the desk on port0 did not come back in 2 s: its hub or its display is gone"
chk "  its run"                                "$(if on_ac; then echo ac; else echo battery; fi)" battery
echo battery >"$POWER_SOURCE_STATE"; usb_c_record battery
chk "  still a desk while its port charges"    "$(cat "$USB_C_STATE")" "port0 desk"
# Back, it is no plug-in: the hand's choice of the card made at the desk
# stands. A plug-in resets it.
typec_port 0 '[sink]' 3-4; : >"$GPU_MANUAL_OFF"
gpu_plug_in
chk "  back, the hand's choice of the card stands" "$([[ -e $GPU_MANUAL_OFF ]] && echo kept)" kept
plug 1 0; usb_c_record battery
chk "  unplugged, no port is put down"         "$(cat "$USB_C_STATE")" ""
plug 1 1; gpu_plug_in
chk "a plug-in resets the hand's choice"       "$([[ -e $GPU_MANUAL_OFF ]] && echo kept)" ""
display disconnected; usb_c_record ac
chk "  a brick on the plugged-in side is no desk" "$(cat "$USB_C_STATE")" port0
display connected; rm -f "$USB_C_STATE"
sleep() { :; }

# The hub's bind runs usb-added, which has the policy run again while the
# battery's policy holds, for a hub on the root port of a USB-C connector
# that takes power in alone (its port/connector, as the kernel links it):
# not a device behind it, a USB stick on either port (recheck172's P4), or
# a hub on a port that gives power out.
SYS_USB=$T/usb-c-bus
mkdir -p "$SYS_USB/3-4/port" "$SYS_USB/3-4.1/port" "$SYS_USB/3-9/port" "$SYS_USB/3-2/port" "$SYS_USB/3-5/port"
ln -sfn "$TYPEC/port0" "$SYS_USB/3-4/port/connector"
ln -sfn "$TYPEC/port0" "$SYS_USB/3-9/port/connector"
ln -sfn "$TYPEC/port1" "$SYS_USB/3-2/port/connector"
ln -sfn "$TYPEC/port1" "$SYS_USB/3-5/port/connector"
echo 09 >"$SYS_USB/3-4/bDeviceClass"; echo 09 >"$SYS_USB/3-5/bDeviceClass"
echo 00 >"$SYS_USB/3-9/bDeviceClass"; echo 00 >"$SYS_USB/3-2/bDeviceClass"
systemctl() { echo "$*" >>"$T/usb-c-runs"; }
on_bind() { # device -> the runs it started
  rm -f "$T/usb-c-runs"; usb_added "$1"
  paste -sd, "$T/usb-c-runs" 2>/dev/null
}
typec_port 0 '[sink]'; typec_port 1 '[source]'; plug 1 1; echo battery >"$POWER_SOURCE_STATE"
chk "a hub's bind on a USB-C port runs the policy again" "$(on_bind 3-4)" "--no-block start nova-power.service"
chk "  a device behind it does not"            "$(on_bind 3-4.1)" ""
chk "  nor a USB stick on that port"           "$(on_bind 3-9)" ""
chk "  nor one on the other port"              "$(on_bind 3-2)" ""
chk "  nor a hub on a port giving power out"   "$(on_bind 3-5)" ""
echo ac >"$POWER_SOURCE_STATE"
chk "  nor one on the plugged-in policy"       "$(on_bind 3-4)" ""
echo battery >"$POWER_SOURCE_STATE"; plug 0 0
chk "  nor one with no charger on USB-C"       "$(on_bind 3-4)" ""
plug 1 1; USB_C_CHARGER=ac
chk "  nor one with USB-C full power"          "$(on_bind 3-4)" ""
rm -rf "$TYPEC" "$T/usb-c-runs" "$DRM/card0-DP-5"
ppd_systemctl
plug 1 0; echo battery >"$POWER_SOURCE_STATE"

# The applied source is replaced whole and only when it changes: the shell
# follows the file.
rm -f "$POWER_SOURCE_STATE"
source_applied battery; chk "a first source is written"  "$?:$(cat "$POWER_SOURCE_STATE")" "0:battery"
touch -d @1000 "$POWER_SOURCE_STATE"
source_applied battery; chk "  the same one is left be"  "$?:$(stat -c %Y "$POWER_SOURCE_STATE")" "1:1000"
chk "  with nothing beside it"   "$(find "$T" -maxdepth 1 -name 'source*' -printf '%f\n')" "source"
# Each side starts in its mode, set before the shell hears of the change, so
# that its restore of a mode chosen comes after; with no shell, it stays.
: >"$T/modes"
source_applied ac; source_applied ac; source_applied battery
chk "a plug-in sets full power, an unplug Power Saver, before the file says so, starting no daemon" \
  "$(paste -sd, "$T/modes")" "performance after battery,power-saver after ac"
# At boot power-profiles-daemon is not up yet, and a call would start it
# behind this very run, holding the boot for the call's whole timeout: it is
# not asked, and the mode goes in the state it starts from.
printf '[State]\nCpuDriver=intel_pstate\nProfile=power-saver\n' >"$PPD_STATE"
rm -f "$POWER_SOURCE_STATE"; : >"$T/modes"; PPD_UP=0
source_applied ac >/dev/null
chk "at boot, the daemon not up yet, nothing waits on it"  "$(cat "$T/modes")" ""
chk "  and it starts in full power"   "$(grep '^Profile=' "$PPD_STATE")" "Profile=performance"
chk "  the rest of its state as it was" "$(head -2 "$PPD_STATE" | paste -sd,)" "[State],CpuDriver=intel_pstate"
# Its first start has no state yet, and one with no profile in it is not
# one this knows: neither is made or touched, and it starts as it would.
rm -f "$PPD_STATE" "$POWER_SOURCE_STATE"
source_applied ac >/dev/null
chk "  with no state, none is made"   "$([[ -e $PPD_STATE ]] && echo made)" ""
printf '[State]\nCpuDriver=intel_pstate\n[Actions]\nProfile=x\n' >"$PPD_STATE"
rm -f "$POWER_SOURCE_STATE"; source_applied battery >/dev/null
chk "  one with no profile is left be" "$(paste -sd, "$PPD_STATE")" "[State],CpuDriver=intel_pstate,[Actions],Profile=x"
PPD_UP=1; echo battery >"$POWER_SOURCE_STATE"

# The profile's drop-ins come first, the own file last, which wins.
mkdir -p "$T/conf.d"
echo 'USB_C_CHARGER=battery' >"$T/conf.d/50-nova-hw.conf"
echo 'USB_C_CHARGER=ac' >"$T/own.conf"
chk "the profile's drop-in"   "$(unset USB_C_CHARGER; NOVA_POWER_CONFIG=$T/none NOVA_POWER_CONFIG_D=$T/conf.d . "$T/lib.sh"; echo "$USB_C_CHARGER")" battery
chk "  the own file wins"     "$(unset USB_C_CHARGER; NOVA_POWER_CONFIG=$T/own.conf NOVA_POWER_CONFIG_D=$T/conf.d . "$T/lib.sh"; echo "$USB_C_CHARGER")" ac
chk "  neither: full power"   "$(unset USB_C_CHARGER; NOVA_POWER_CONFIG=$T/none NOVA_POWER_CONFIG_D=$T/none.d . "$T/lib.sh"; echo "$USB_C_CHARGER")" ac
USB_C_CHARGER=ac

# ---------------------------------------------------------------- the GPU mode
#
# Settings' choice: auto wants the card on with AC only, off never; anything
# else in the file is auto.
on_ac() { ((ac)); }
ac=1
chk "no mode file is auto"              "$(gpu_mode)" "auto"
echo banana >"$GPU_MODE_FILE"
chk "an unknown mode is auto"           "$(gpu_mode)" "auto"
chk "  which wants the card on AC"      "$(gpu_wanted && echo on || echo off)" "on"
ac=0
chk "  and off on battery"              "$(gpu_wanted && echo on || echo off)" "off"
echo off >"$GPU_MODE_FILE"; ac=1
chk "off wants it off on AC as well"    "$(gpu_wanted && echo on || echo off)" "off"
unset -f on_ac

# A card on the bus gets every module by name: an nvidia loaded alone, by
# udev during a rescan, had left it without nvidia_drm.
NVIDIA_PCI=0000:01:00.0 SYS_PCI=$T/pci/devices MODPROBE_BLOCK=$T/modprobe-block
mkdir -p "$SYS_PCI/$NVIDIA_PCI/power"
modprobe() { printf '%s\n' "$*" >>"$T/modprobe-calls"; }
systemctl() { :; }
gpu_on >/dev/null 2>&1
chk "the card on the bus loads every module" "$(cat "$T/modprobe-calls")" \
                                             "-a nvidia nvidia_modeset nvidia_drm nvidia_uvm"
unset -f modprobe; ppd_systemctl
rm -rf "${SYS_PCI:?}/$NVIDIA_PCI" "$T/modprobe-calls"

# A rescan that brings the card back keeps the block on until it is there,
# then lifts it and loads the driver.
NVIDIA_PCI=0000:01:00.0 SYS_PCI=$T/pci/devices MODPROBE_BLOCK=$T/modprobe-block
mkdir -p "$SYS_PCI"; block_nvidia_autoload
sleep() { [[ -s $MODPROBE_BLOCK ]] && echo blocked >"$T/at-rescan"; mkdir -p "$SYS_PCI/$NVIDIA_PCI/power"; }
modprobe() { printf '%s\n' "$*" >>"$T/modprobe-calls"; }
systemctl() { :; }
gpu_on >/dev/null 2>&1
chk "a rescan keeps the driver blocked"  "$(cat "$T/at-rescan" 2>/dev/null)" "blocked"
chk "  until the card is back"          "$([[ -e $MODPROBE_BLOCK ]] && echo yes || echo no)" "no"
chk "  and then loads it"               "$(cat "$T/modprobe-calls")" "-a nvidia nvidia_modeset nvidia_drm nvidia_uvm"
unset -f sleep modprobe; ppd_systemctl
rm -rf "${SYS_PCI:?}/$NVIDIA_PCI" "$T/modprobe-calls" "$T/at-rescan" "$T/pci/rescan"

# A rescan that does not bring the card back puts the modprobe block back:
# with the card absent, it is what keeps nvidia-modprobe off the bus.
NVIDIA_PCI=0000:01:00.0 SYS_PCI=$T/pci/devices MODPROBE_BLOCK=$T/modprobe-block
mkdir -p "$SYS_PCI"
sleep() { :; }
gpu_on >/dev/null 2>&1
chk "a failed rescan asks for one"      "$(cat "$T/pci/rescan" 2>/dev/null)" "1"
chk "  and keeps the driver blocked"    "$([[ -s $MODPROBE_BLOCK ]] && echo yes || echo no)" "yes"
chk "  and is tried again later"        "$(cat "$T/retry" 2>/dev/null)" "retry"
unset -f sleep
rm -f "$T/retry"

# udevd reads only the modprobe.d folders there at its start, and a reload
# does not add one: the block's folder is made before udevd starts, or the
# rescan at a plug-in loads the driver with the block in force (fact 55).
block_dir=$(sed -n 's|^MODPROBE_BLOCK=\(.*\)/[^/]*$|\1|p' "$TOOL")
chk "udevd starts with the block's folder there" \
  "$(sed -n 's|^ExecStartPre=-/usr/bin/mkdir -p ||p' "$HERE/../systemd/udevd-modprobe.conf")" "${block_dir:-none}"
chk "  for the udevd that runs"          "$(grep -c 'systemd/udevd-modprobe.conf .*/systemd-udevd.service.d/' "$HERE/../install.mk")" "1"

# Settings' readout, from the same files.
RAPL_PL1=$T/pl1 RAPL_PL2=$T/pl2 PSTATE_MAX=$T/max PSTATE_NO_TURBO=$T/no-turbo
FAN_PROC=$T/fan SUPPLIES=$T/supplies BOOST_STATE=$T/boost
echo 18000000 >"$RAPL_PL1"; echo 28000000 >"$RAPL_PL2"; echo 70 >"$PSTATE_MAX"; echo 0 >"$PSTATE_NO_TURBO"
printf 'status:\t\tenabled\nspeed:\t\t2581\nlevel:\t\t2\n' >"$FAN_PROC"
mkdir -p "$SUPPLIES/AC" "$SUPPLIES/hidpp_battery_0" "$SUPPLIES/BAT1"
echo Mains >"$SUPPLIES/AC/type"
echo Battery >"$SUPPLIES/hidpp_battery_0/type"; echo Device >"$SUPPLIES/hidpp_battery_0/scope"
echo 1000000 >"$SUPPLIES/hidpp_battery_0/power_now"
echo Battery >"$SUPPLIES/BAT1/type"; echo 9870000 >"$SUPPLIES/BAT1/power_now"
: >"$DAEMON_OWNS_CPU"; echo 'battery/mid 71 64 held 11.3' >"$DAEMON_STATE"; : >"$BOOST_STATE"
power_side() { echo battery; }
chk "readout on battery"           "$(status_json)" \
  '{"source":"battery","governed":true,"governor":{"tier":"mid","busy":71,"temp":64,"fans":"held","watts":11.3},"pl1":18,"pl2":28,"ceiling":70,"turbo":true,"boost":true,"fanRpm":2581,"batteryWatts":9.87}'
echo 'ac 3 ? ec ?' >"$DAEMON_STATE"; echo 1 >"$PSTATE_NO_TURBO"; rm -f "$BOOST_STATE" "$FAN_PROC"
power_side() { echo ac; }
chk "readout, a figure missing"    "$(status_json)" \
  '{"source":"ac","governed":true,"governor":{"tier":null,"busy":3,"temp":null,"fans":"ec","watts":null},"pl1":18,"pl2":28,"ceiling":70,"turbo":false,"boost":false,"fanRpm":null,"batteryWatts":null}'
# Plugged in in Power Saver or Balanced, the ladder holds there too.
echo 'ac/light 3 48 0 6.1' >"$DAEMON_STATE"
chk "readout, a tier plugged in"   "$(status_json | jq -c '[.source, .governor.tier]')" '["ac","light"]'
rm -f "$DAEMON_OWNS_CPU"
chk "readout without the governor" "$(status_json | jq -c .governor)" "null"
chk "readout on a USB-C charger"   "$(power_side() { echo usb-c; }; status_json | jq -c '[.source, .batteryWatts]')" '["usb-c",null]'
# The side shown is the one the policy applied, which the shell and the
# governor follow, not the one it would apply now (12-05: a USB_C_CHARGER=ac
# added after the last run); before the policy's first run, that one.
echo battery >"$POWER_SOURCE_STATE"
chk "the side shown is the one applied" "$(power_side() { echo ac; }; shown_side)" battery
chk "  usb-c where the battery's is a charger on USB-C" "$(power_side() { echo usb-c; }; shown_side)" usb-c
echo ac >"$POWER_SOURCE_STATE"
chk "  plugged in, whatever the supplies say now" "$(power_side() { echo usb-c; }; shown_side)" ac
rm -f "$POWER_SOURCE_STATE"
chk "  before the first run, the side to apply" "$(power_side() { echo usb-c; }; shown_side)" usb-c
# And Settings' side is the governor's own while it runs, so its words and
# the limits beside them are for one side: never "Plugged in" with the
# battery's (12-05: "Plugged in: 30 W sustained, 60 W in bursts").
echo ac >"$POWER_SOURCE_STATE"
: >"$DAEMON_OWNS_CPU"; echo 'battery/turbo 80 70 5 40.2' >"$DAEMON_STATE"
chk "readout: the governor on the battery's side" "$(power_side() { echo ac; }; status_json | jq -c '[.source, .governor.tier]')" '["battery","turbo"]'
echo battery >"$POWER_SOURCE_STATE"
chk "  on a charger on USB-C, said so" "$(power_side() { echo usb-c; }; status_json | jq -r .source)" usb-c
echo 'ac 80 70 5 40.2' >"$DAEMON_STATE"
chk "  and plugged in when it is" "$(power_side() { echo usb-c; }; status_json | jq -r .source)" ac
rm -f "$DAEMON_OWNS_CPU" "$DAEMON_STATE"
echo battery >"$POWER_SOURCE_STATE"
unset -f power_side

# A battery that gives its current and voltage, not its power, and counts a
# discharge as negative.
rm "$SUPPLIES/BAT1/power_now"
echo -820000 >"$SUPPLIES/BAT1/current_now"; echo 12000000 >"$SUPPLIES/BAT1/voltage_now"
chk "draw from current and voltage" "$(battery_uw)" "9840000"
# A ThinkPad's two: the firmware empties one, and the other reads 0.
mkdir -p "$SUPPLIES/BAT0"
echo Battery >"$SUPPLIES/BAT0/type"; echo 0 >"$SUPPLIES/BAT0/power_now"
chk "two batteries: both added up"  "$(battery_uw)" "9840000"
echo 1500000 >"$SUPPLIES/BAT0/power_now"
chk "  each one's draw"             "$(battery_uw)" "11340000"
rm -r "$SUPPLIES/BAT0" "$SUPPLIES/BAT1"
chk "no battery of the computer's"  "$(battery_uw || echo none)" "none"

# A killed governor's cleanup puts back everything it saved, the integrated
# GPU's figures too, and says when it could not.
DAEMON_FIRMWARE=$T/firmware DRM=$T/drm RAPL_WINDOW=$T/win FAN_PROC=$T/fan
mkdir -p "$DRM/card1/device" "$DRM/card1-eDP-1" "$T/drivers/i915"
ln -s "$T/drivers/i915" "$DRM/card1/device/driver"
echo 800 >"$DRM/card1/gt_max_freq_mhz"; echo 800 >"$DRM/card1/gt_boost_freq_mhz"
echo 'level 0' >"$FAN_PROC"; echo 1 >"$PSTATE_NO_TURBO"; : >"$DAEMON_OWNS_CPU"
echo '109000000 55967744 135000000 100 0 1300 1250' >"$DAEMON_FIRMWARE"
on_ac() { return 0; }
out=$(governor_stopped)
chk "a killed governor: fans back"    "$(cat "$FAN_PROC")" "level auto"
chk "  the CPU limits"                "$(cat "$RAPL_PL1" "$RAPL_WINDOW" "$RAPL_PL2" "$PSTATE_MAX" | paste -sd' ')" \
  "109000000 55967744 135000000 100"
chk "  turbo"                         "$(cat "$PSTATE_NO_TURBO")" "0"
chk "  the GPU's ceiling and boost"   "$(cat "$DRM/card1/gt_max_freq_mhz" "$DRM/card1/gt_boost_freq_mhz" | paste -sd' ')" "1300 1250"
chk "  and says so"                   "$out" "governor stopped; firmware limits and fans restored"
chk "  and lets the CPU go"           "$([[ -e $DAEMON_OWNS_CPU ]] && echo kept || echo gone)" "gone"
echo '109000000 55967744 0 100 0 0 0' >"$DAEMON_FIRMWARE"; echo 1 >"$PSTATE_NO_TURBO"
out=$(PSTATE_NO_TURBO=$T/gone/no_turbo governor_stopped)
chk "a figure it never read stays"    "$(cat "$RAPL_PL2" "$DRM/card1/gt_max_freq_mhz" | paste -sd' ')" "135000000 1300"
chk "a write that fails is said"      "$out" "governor stopped; fans restored, but some firmware limits could not be written back"
unset -f on_ac

# USB autosuspend (fact 54): what is pinned awake may sleep on battery, input
# with the longer delay and audio not at all; AC puts back only what this
# changed, and only on the device it changed.
SYS_USB=$T/usb USB_PM_STATE=$T/usb-pm USB_INPUT_DELAY_MS=10000 USB_AUTOSUSPEND_ON_BAT=yes
echo 0 >"$USBHID_IGNORELED"
usbdev() { # name vendor product control delay interface-class...
  local d=$SYS_USB/$1 c i=0
  mkdir -p "$d/power"
  echo "$2" >"$d/idVendor"; echo "$3" >"$d/idProduct"
  echo "$4" >"$d/power/control"; echo "$5" >"$d/power/autosuspend_delay_ms"
  shift 5
  for c in "$@"; do
    mkdir -p "$d/${d##*/}:1.$i"; echo "$c" >"$d/${d##*/}:1.$i/bInterfaceClass"; i=$((i + 1))
  done
}
usbdev 3-1 046d c539 on 2000 03 03 03   # the G603's receiver
usbdev 3-14 8087 0032 on 2000 e0 e0     # the Bluetooth controller
usbdev 3-8 13d3 5271 auto 2000 0e 0e    # the camera, the hwdb's already
usbdev 3-2 0d8c 0014 on 2000 01 01 03   # a USB DAC with volume buttons
usbdev 3-3 0781 5583 on 2000 08         # a USB stick
usb_pm_battery
chk "usb battery: the receiver sleeps"     "$(cat "$SYS_USB/3-1/power/control")" "auto"
chk "  after the input delay"              "$(cat "$SYS_USB/3-1/power/autosuspend_delay_ms")" "10000"
chk "usb battery: Bluetooth counts as input" "$(cat "$SYS_USB/3-14/power/control" "$SYS_USB/3-14/power/autosuspend_delay_ms" | paste -sd' ')" "auto 10000"
chk "usb battery: storage, the kernel delay" "$(cat "$SYS_USB/3-3/power/control" "$SYS_USB/3-3/power/autosuspend_delay_ms" | paste -sd' ')" "auto 2000"
chk "usb battery: audio is left awake"     "$(cat "$SYS_USB/3-2/power/control")" "on"
chk "usb battery: the hwdb's not recorded" "$(grep -c '^3-8 ' "$USB_PM_STATE")" "0"
chk "usb battery: a keyboard with a light on may sleep" "$(cat "$USBHID_IGNORELED")" "1"
usb_pm_battery
chk "usb battery idempotent"               "$(grep -c . "$USB_PM_STATE")" "3"
chk "  the kernel's LED rule kept, not the battery's" "$(cat "$USBHID_STATE")" "0"
chk "  and said so"                        "$(usb_pm_summary)" "3 devices set to auto"
# Unplugged on battery and something else plugged into the same port.
echo 0bda >"$SYS_USB/3-3/idVendor"
usb_pm_ac
chk "usb ac: the receiver is awake again"  "$(cat "$SYS_USB/3-1/power/control" "$SYS_USB/3-1/power/autosuspend_delay_ms" | paste -sd' ')" "on 2000"
chk "usb ac: Bluetooth too"                "$(cat "$SYS_USB/3-14/power/control")" "on"
chk "usb ac: another device on the port is left" "$(cat "$SYS_USB/3-3/power/control")" "auto"
chk "usb ac: the camera keeps the hwdb's"  "$(cat "$SYS_USB/3-8/power/control")" "auto"
chk "usb ac clears state"                  "$([[ -e $USB_PM_STATE ]] && echo yes || echo no)" "no"
chk "usb ac: a lit keyboard stays awake again" "$(cat "$USBHID_IGNORELED")" "0"
chk "  and that state is cleared"          "$([[ -e $USBHID_STATE ]] && echo yes || echo no)" "no"
# Turned off, as the P1's profile has it since 12-05: on battery nothing USB
# is changed at all, by the unplug or by a device plugged in after it: no
# device's control or delay, no state kept, the kernel's LED rule as it was.
usb_now() { local d; for d in "$SYS_USB"/*/; do printf '%s %s %s\n' "${d%/}" "$(<"$d/power/control")" "$(<"$d/power/autosuspend_delay_ms")"; done; }
before=$(usb_now)
on_ac() { echo on_ac >>"$T/on-ac-calls"; return 1; }
USB_AUTOSUSPEND_ON_BAT=no
rm -f "$T/on-ac-calls"
usb_pm_battery; usb_added 3-1; usb_added 3-14
chk "usb off: no device is touched on battery" "$(usb_now)" "$before"
chk "  the receiver and Bluetooth stay awake" "$(cat "$SYS_USB/3-1/power/control" "$SYS_USB/3-14/power/control" | paste -sd' ')" "on on"
chk "  nothing is recorded"                "$(find "$T" -maxdepth 1 \( -name 'usb-pm*' -o -name 'ignoreled-state' \) -printf '%f\n')" ""
chk "  and keyboards' lights keep the kernel's rule" "$(cat "$USBHID_IGNORELED")" "0"
chk "  a bind asks the EC nothing"         "$(cat "$T/on-ac-calls" 2>/dev/null)" ""
# What an older policy let sleep before it was turned off (the state file of
# a boot that began with it on, an update later) is put back at the next
# run, once, as on AC.
USB_AUTOSUSPEND_ON_BAT=yes; usb_pm_battery; USB_AUTOSUSPEND_ON_BAT=no
chk "  turned off later: what the older policy let sleep" "$(cat "$SYS_USB/3-1/power/control")" "auto"
usb_pm_battery
chk "  is awake again at the next run"     "$(cat "$SYS_USB/3-1/power/control" "$SYS_USB/3-1/power/autosuspend_delay_ms" "$SYS_USB/3-14/power/control" | paste -sd' ')" "on 2000 on"
chk "  and its record is gone"             "$(find "$T" -maxdepth 1 \( -name 'usb-pm*' -o -name 'ignoreled-state' \) -printf '%f\n')" ""
chk "  as the kernel's LED rule is back"   "$(cat "$USBHID_IGNORELED")" "0"
chk "  so nothing is left to the next"     "$(usb_now)" "$before"
USB_AUTOSUSPEND_ON_BAT=yes
unset -f on_ac
# Set by hand before the unplug (usbhid.ignoreled=1 on the command line): AC
# leaves it as it found it.
echo 1 >"$USBHID_IGNORELED"; usb_pm_battery; usb_pm_ac
chk "usb ac: an ignoreled set by hand stays" "$(cat "$USBHID_IGNORELED")" "1"
echo 0 >"$USBHID_IGNORELED"
USB_AUTOSUSPEND_ON_BAT=no usb_pm_battery
chk "usb autosuspend can be turned off"    "$(cat "$SYS_USB/3-1/power/control")" "on"
chk "  and keyboards' lights are left alone" "$(cat "$USBHID_IGNORELED")" "0"

# Only a card that would not go off has the retry timer started; one that
# went, or was gone, leaves it be, and nothing wakes for it after.
gpu_take_off() { return 1; }
gpu_off
chk "a card that would not go off is tried again later" "$(cat "$T/retry" 2>/dev/null)" "retry"
rm -f "$T/retry"
gpu_take_off() { return 0; }
gpu_off
chk "  and one that went is not"           "$(cat "$T/retry" 2>/dev/null)" ""

# Fact 55: what a hand chose lasts until a plug-in, not until the next run on
# AC (a resume, the retry timer). The card itself is stubbed: only the
# decisions are under test.
POWER_SOURCE_STATE=$T/source GPU_MANUAL_OFF=$T/gpu-manual-off
rm -f "$GPU_MANUAL" "$GPU_MANUAL_OFF"
AC=1 MODE=auto
on_ac() { ((AC)); }
gpu_mode() { echo "$MODE"; }
gpu_on() { rm -f "$GPU_MANUAL_OFF"; gpu_wanted || : >"$GPU_MANUAL"; echo on; }
gpu_off() { echo off; }
source_applied ac
chk "a first run is a change"              "$?" "0"
source_applied ac
chk "  the same source again is none"      "$?" "1"
chk "off by hand on AC"                    "$(gpu_hand_off)" "off"
chk "  is kept"                            "$([[ -e $GPU_MANUAL_OFF ]] && echo yes)" "yes"
chk "  through a run on AC"                "$(QUIET=1 gpu_apply)" "off"
source_applied battery; source_applied ac
rm -f "$GPU_MANUAL" "$GPU_MANUAL_OFF"   # what `ac` does at a plug-in
chk "  and gone at the next plug-in"       "$(gpu_apply)" "on"
MODE=off
gpu_on >/dev/null
chk "on by hand in Always Off is kept"     "$([[ -e $GPU_MANUAL ]] && echo yes)" "yes"
chk "  through a run on AC"                "$(QUIET=1 gpu_apply)" ""
gpu_hand_off >/dev/null
chk "  and an off by hand ends it"         "$([[ -e $GPU_MANUAL || -e $GPU_MANUAL_OFF ]] && echo left)" ""

# The card's address is kept for nova-powerd in every case, the config's as
# well as one found, written only when it changes; with the card off the bus
# it is read back.
as_root() { return 0; }
NVIDIA_PCI_CACHE=$T/nvidia-pci
NVIDIA_PCI=0000:01:00.0; nvidia_address
chk "the config's card address is kept for the daemon" "$(cat "$NVIDIA_PCI_CACHE")" "0000:01:00.0"
touch -d @1000 "$NVIDIA_PCI_CACHE"; nvidia_address
chk "  and not written again unchanged"   "$(stat -c %Y "$NVIDIA_PCI_CACHE")" "1000"
detect_nvidia() { echo 0000:02:00.0; }
NVIDIA_PCI=''; nvidia_address
chk "  and one found"                     "$NVIDIA_PCI $(cat "$NVIDIA_PCI_CACHE")" "0000:02:00.0 0000:02:00.0"
detect_nvidia() { return 1; }
NVIDIA_PCI=''; nvidia_address
chk "  off the bus, the one kept"         "$NVIDIA_PCI" "0000:02:00.0"
chk "  with nothing beside it"            "$(find "$T" -maxdepth 1 -name 'nvidia-pci*' -printf '%f\n')" "nvidia-pci"
as_root() { return 1; }
NVIDIA_PCI=0000:03:00.0; nvidia_address
chk "  and never written but by root"     "$(cat "$NVIDIA_PCI_CACHE")" "0000:02:00.0"

# Nothing above reached systemctl itself, nor through it the computer's own
# power-profiles-daemon or units: every call met a stub.
chk "systemctl itself was never run" "$(paste -sd, "$T/systemctl-calls" 2>/dev/null)" ""

echo
if ((fail)); then echo "FAILURES"; exit 1; else echo "all pass"; fi
