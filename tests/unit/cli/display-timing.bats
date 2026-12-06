#!/usr/bin/env bats

# nova display-timing against a Hyprland log and a kernel journal made here:
# the seconds from each event to a picture, as the P1 logged them on
# 2026-12-06 (an unplug, a plug and a wake, each with nvidia-drm's 3 s flip
# timeout), and as they read without it.

load ../test_helper

setup() {
  setup_scratch
  export TZ=UTC NOVA_HYPRLAND_LOG=$SCRATCH/hyprland.log JOURNAL=$SCRATCH/kernel.tsv
  mkdir -p "$SCRATCH/bin"
  # journalctl: this boot's kernel lines, as JSON, from "<time>\t<kernel s>\t<message>",
  # the time of day on 2026-12-06, or a date and time.
  cat >"$SCRATCH/bin/journalctl" <<'EOF'
#!/bin/bash
while IFS=$'\t' read -r tod mono message; do
  [[ $tod == *' '* ]] || tod="2026-12-06 $tod"
  real=$(/usr/bin/date -u -d "$tod" +%s%6N)
  /usr/bin/jq -nc --arg r "$real" --arg m "${mono/./}" --arg msg "$message" \
    '{__REALTIME_TIMESTAMP: $r, _SOURCE_MONOTONIC_TIMESTAMP: $m, MESSAGE: $msg}'
done <"$JOURNAL"
EOF
  chmod +x "$SCRATCH/bin/journalctl"
  : >"$JOURNAL"
  : >"$NOVA_HYPRLAND_LOG"
}

teardown() { teardown_scratch; }

# Hyprland's log has the time of day alone; its last write (WRITTEN, by
# default late that same day) dates it.
timing() {
  [[ ! -e $NOVA_HYPRLAND_LOG ]] || touch -d "${WRITTEN:-2026-12-06 23:59:00}" "$NOVA_HYPRLAND_LOG"
  PATH="$SCRATCH/bin:$PATH" "$REPO_ROOT/src/cli/bin/nova-display-timing"
}

kernel() { printf '%s\t%s\t%s\n' "$@" >>"$JOURNAL"; }
hypr() { printf 'DEBUG @ %s from aquamarine ]: %s\n' "$1" "$2" >>"$NOVA_HYPRLAND_LOG"; }

# The unplug of 22:34: the cable out, Hyprland's disable of DP-5 held 3 s.
unplug() {
  kernel 22:34:26.486261 1281.000000 'usb 3-4: USB disconnect, device number 2'
  hypr 22:34:27.035406805 'drm: Connector DP-5 disconnected'
  kernel 22:34:30.163226 1284.677000 '[drm:nv_drm_atomic_commit [nvidia_drm]] *ERROR* [nvidia-drm] [GPU ID 0x00000100] Flip event timeout on head 0'
  hypr 22:34:30.162624539 'drm: Disabled KMS output DP-5 before disconnect'
  hypr 22:34:30.162747607 'drm: Cannot commit a disconnected output'
}

@test "an unplug: from the cable out to the panel drawn again, the flip timeout in it counted" {
  unplug
  run timing
  [ "$status" -eq 0 ]
  [[ ${lines[1]} == 'unplug  DP-5       3.68  cable out 22:34:26.486 → panel drawn again 22:34:30.163, 1 flip timeout(s) of 3 s' ]]
  [ "${lines[2]}" = 'plug    none this boot' ]
  [ "${lines[3]}" = 'wake    none this boot' ]
}

@test "an unplug the desktop is not held up by, and Hyprland's line where the kernel has none" {
  hypr 22:34:27.035406805 'drm: Connector DP-5 disconnected'
  hypr 22:34:27.071000000 'drm: Disabled KMS output DP-5 before disconnect'
  run timing
  [ "${lines[1]}" = 'unplug  DP-5       0.04  Hyprland saw it 22:34:27.035 → panel drawn again 22:34:27.071' ]
}

@test "a plug: two modesets, the second held 3 s, done when Hyprland is back" {
  kernel 22:34:31.900000 1286.400000 'usb 3-4: new SuperSpeed USB device number 11 using xhci_hcd'
  hypr 22:34:32.573863543 'drm: Connector DP-5 connected'
  hypr 22:34:32.739490670 'drm: Modesetting DP-5 with 2560x1440@99.95Hz'
  hypr 22:34:32.742512834 'EGL (blit): No attachment in to, creating a new image'
  hypr 22:34:33.900695468 'drm: Modesetting DP-5 with 2560x1440@99.95Hz'
  hypr 22:34:33.900863497 'EGL (blit): No attachment in to, creating a new image'
  kernel 22:34:37.139190 1291.639000 '[drm:nv_drm_atomic_commit [nvidia_drm]] *ERROR* [nvidia-drm] [GPU ID 0x00000100] Flip event timeout on head 0'
  hypr 22:34:37.165586729 'drm: Ignoring a stale pf event, flip 49933 on crtc 200'
  run timing
  [ "${lines[2]}" = 'plug    DP-5       5.27  cable in 22:34:31.900 → last modeset done 22:34:37.166, 2 modeset(s), 1 flip timeout(s) of 3 s' ]
}

# The kernel's lines from the sleep carry the time journald read them; the
# wake is worked out back from "PM: suspend exit" by the kernel's own clock.
@test "a wake: from the wake itself, the kernel's part apart, the end open when Hyprland says nothing after" {
  kernel 22:16:21.565976 1500.000000 'PM: resume from suspend-to-idle'
  kernel 22:16:23.009776 1503.010000 'PM: suspend exit'
  hypr 22:16:23.420982774 'drm: Modesetting DP-5 with 2560x1440@99.95Hz'
  hypr 22:16:23.893083975 'drm: Modesetting DP-5 with 2560x1440@99.95Hz'
  hypr 22:34:26.540486828 '[libinput] event9  - Logitech G603: device removed'
  run timing
  [ "${lines[3]}" = 'wake    DP-5     >=3.89  the wake 22:16:20.000 → last modeset started 22:16:23.893; the kernel 3.01 of it, 2 modeset(s)' ]
}

# A laptop asleep overnight keeps one boot for days: Tuesday morning's plug
# is the last, though Monday evening's is later in the day.
@test "a boot over midnight: the last plug is the latest one, whatever its time of day" {
  kernel '2026-12-07 20:59:59.000000' 1000.000000 'usb 3-4: new SuperSpeed USB device number 5 using xhci_hcd'
  hypr 21:00:00.000000000 'drm: Connector DP-5 connected'
  hypr 21:00:00.200000000 'drm: Modesetting DP-5 with 2560x1440@99.95Hz'
  hypr 21:00:00.400000000 'EGL (blit): No attachment in to, creating a new image'
  kernel '2026-12-08 08:34:59.000000' 9000.000000 'usb 3-4: new SuperSpeed USB device number 7 using xhci_hcd'
  hypr 08:35:00.000000000 'drm: Connector DP-5 connected'
  hypr 08:35:00.300000000 'drm: Modesetting DP-5 with 2560x1440@99.95Hz'
  hypr 08:35:00.600000000 'EGL (blit): No attachment in to, creating a new image'
  WRITTEN='2026-12-08 08:40:00' run timing
  [ "$status" -eq 0 ]
  [ "${lines[2]}" = 'plug    DP-5       1.60  cable in 08:34:59.000 → last modeset done 08:35:00.600, 1 modeset(s)' ]
}

# A wake with the laptop alone shows no monitor's picture; the monitor
# plugged in an hour later is a plug, not the wake's end.
@test "a wake with no monitor's modeset soon after: no picture seen, a later plug not charged to it" {
  kernel 08:00:00.500000 1500.000000 'PM: resume from suspend-to-idle'
  kernel 08:00:01.000000 1501.000000 'PM: suspend exit'
  hypr 09:00:00.000000000 'drm: Connector DP-5 connected'
  hypr 09:00:00.300000000 'drm: Modesetting DP-5 with 2560x1440@99.95Hz'
  hypr 09:00:00.600000000 'EGL (blit): No attachment in to, creating a new image'
  run timing
  [ "$status" -eq 0 ]
  [ "${lines[2]}" = 'plug    DP-5       0.60  Hyprland saw it 09:00:00.000 → last modeset done 09:00:00.600, 1 modeset(s)' ]
  [ "${lines[3]}" = 'wake               1.00  the wake 08:00:00.000 → kernel done (PM: suspend exit) 08:00:01.000, no picture seen on a monitor in the 30 s after' ]
}

@test "no Hyprland log: said, and a failure" {
  NOVA_HYPRLAND_LOG=$SCRATCH/none XDG_RUNTIME_DIR=$SCRATCH/xdg-runtime run timing
  [ "$status" -eq 1 ]
  [ "$output" = 'nova-display-timing: no Hyprland log to read' ]
}
