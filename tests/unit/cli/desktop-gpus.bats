#!/usr/bin/env bats

# nova-hw-desktop-gpus: the graphics cards Hyprland, and only Hyprland, starts
# with. The cards, their connectors and their drivers are a scratch copy of
# sysfs, /dev/dri and glvnd's vendor files; nova-power's records are files as
# it writes them in /run, and the processes a copy of /proc; udev's seat tags,
# systemd's word on nova-power's policy and the notification are stubs. The
# machine is laid out as the ThinkPad P1 Gen 4i is, the one Nova pins today;
# nothing in the helper knows it.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_DRM_PATH=$SCRATCH/drm NOVA_DEV_DRI=$SCRATCH/dri NOVA_EGL_VENDOR_DIRS=$SCRATCH/egl
  export NOVA_DGPU_DISPLAY=$SCRATCH/dgpu-display NOVA_DGPU_HELD=$SCRATCH/dgpu-held
  export NOVA_DGPU_PCI=$SCRATCH/nvidia-pci NOVA_PROC=$SCRATCH/proc
  mkdir -p "$NOVA_DEV_DRI" "$NOVA_EGL_VENDOR_DIRS" "$SCRATCH/drivers/nvidia" "$SCRATCH/drivers/i915" "$SCRATCH/bin"
  NVIDIA=$NOVA_EGL_VENDOR_DIRS/10_nvidia.json MESA=$NOVA_EGL_VENDOR_DIRS/50_mesa.json
  printf '{\n    "ICD" : {\n        "library_path" : "libEGL_nvidia.so.0"\n    }\n}\n' >"$NVIDIA"
  printf '{\n    "ICD" : {\n        "library_path" : "libEGL_mesa.so.0"\n    }\n}\n' >"$MESA"
  # The P1 Gen 4i: the Intel card with the panel, the NVIDIA card with the
  # laptop's external ports, nothing plugged in.
  card card1 0000:00:02.0 i915 eDP-1:connected HDMI-A-1:disconnected
  card card0 0000:01:00.0 nvidia DP-5:disconnected DP-6:disconnected HDMI-A-2:disconnected Writeback-1:disconnected
  ln -s card1 "$NOVA_DEV_DRI/igpu"
  # nova-power's card, as it keeps its address for the boot.
  echo 0000:01:00.0 >"$NOVA_DGPU_PCI"
  # udev's word on a card: the seat's when $SCRATCH/seat-<card> is there. Its
  # TAGS keep every tag ever given, the seat's that 72-nova-dgpu-no-seat.rules
  # takes away again among them, as udev's do.
  cat >"$SCRATCH/bin/udevadm" <<'EOF'
#!/bin/bash
echo "udevadm $*" >>"$SCRATCH/calls"
card=${!#}
card=${card##*/}
tags=:uaccess:
[[ -e $SCRATCH/seat-$card ]] && tags=:seat:uaccess:master-of-seat:
printf 'DEVNAME=/dev/dri/%s\nTAGS=:seat:uaccess:master-of-seat:\nCURRENT_TAGS=%s\n' "$card" "$tags"
EOF
  # systemd's word on the P1's power policy: a line of $SCRATCH/power each
  # call, then inactive.
  cat >"$SCRATCH/bin/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >>"$SCRATCH/calls"
state=inactive
if [[ -s $SCRATCH/power ]]; then
  state=$(head -1 "$SCRATCH/power")
  sed -i 1d "$SCRATCH/power"
fi
echo "$state"
EOF
  printf '#!/bin/bash\necho "sleep $*" >>"$SCRATCH/calls"\n' >"$SCRATCH/bin/sleep"
  printf '#!/bin/bash\nprintf "%%s\\n" "$*" >>"$SCRATCH/notified"\n' >"$SCRATCH/bin/nova-notification-send"
  chmod +x "$SCRATCH/bin/"*
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:/usr/bin"
  # The session's environment as the P1's profile makes it (uwsm-env).
  export AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu __EGL_VENDOR_LIBRARY_FILENAMES=$MESA
  unset NOVA_APPS_AQ_DRM_DEVICES NOVA_APPS_EGL_VENDOR_LIBRARY_FILENAMES
  ENV_FILE=$XDG_RUNTIME_DIR/nova/desktop-gpus.env
}

teardown() { teardown_scratch; }

card() { # name pci-address driver connector:state...
  local name=$1 address=$2 driver=$3 connector
  mkdir -p "$SCRATCH/pci/$address" "$NOVA_DRM_PATH/$name"
  ln -sfn "$SCRATCH/pci/$address" "$NOVA_DRM_PATH/$name/device"
  ln -sfn "$SCRATCH/drivers/$driver" "$SCRATCH/pci/$address/driver"
  : >"$NOVA_DEV_DRI/$name"
  shift 3
  for connector in "$@"; do
    mkdir -p "$NOVA_DRM_PATH/$name/$name-${connector%%:*}"
    echo "${connector#*:}" >"$NOVA_DRM_PATH/$name/$name-${connector%%:*}/status"
  done
}

# A connector's state, as the kernel has it and as nova-power puts down what
# it finds on its card: the connected ones, writeback aside.
plug() { # connector state
  local connector found=''
  echo "$2" >"$NOVA_DRM_PATH/${1%%-*}/$1/status"
  for connector in "$NOVA_DRM_PATH"/card0/card0-*; do
    [[ $connector != *-Writeback-* && $(cat "$connector/status") == connected ]] || continue
    found+=" ${connector##*/card0-}"
  done
  echo "${found# }" >"$NOVA_DGPU_DISPLAY"
}

@test "a monitor on the NVIDIA card: Hyprland alone gets the card and NVIDIA's EGL, with the session's values beside them" {
  plug card0-DP-5 connected
  : >"$SCRATCH/seat-card0"
  run nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$status" -eq 0 ]
  [ "$(cat "$ENV_FILE")" = "AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu:$NOVA_DEV_DRI/card0
NOVA_APPS_AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu
__EGL_VENDOR_LIBRARY_FILENAMES=$NVIDIA:$MESA
NOVA_APPS_EGL_VENDOR_LIBRARY_FILENAMES=$MESA" ]
  [[ $output == *"the desktop starts on card0 as well"* ]]
}

@test "nothing added for a card with no display, or one the seat does not give the desktop" {
  : >"$SCRATCH/seat-card0"
  plug card0-Writeback-1 connected
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ -f "$ENV_FILE" ]
  [ ! -s "$ENV_FILE" ]
  # The display there, but logind would refuse the node: a card nova-power
  # takes off the bus, before it has found the display there
  # (72-nova-dgpu-no-seat.rules), the seat's tag taken away but still in TAGS.
  rm "$SCRATCH/seat-card0"
  plug card0-HDMI-A-2 connected
  echo stale >"$ENV_FILE"
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ -f "$ENV_FILE" ]
  [ ! -s "$ENV_FILE" ]
}

# Only nova-power's card, with a display on its record as well as in sysfs.
# A computer where nova-power does not run, or another card, keeps the
# session's list as its owner pinned it; and a connector's status the kernel
# kept from before (nova-power asks the connectors as root, the desktop's
# start does not) takes no card with nothing on it.
@test "only the card nova-power manages, with a display on its record" {
  plug card0-DP-5 connected
  : >"$SCRATCH/seat-card0"
  rm "$NOVA_DGPU_PCI"
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ ! -s "$ENV_FILE" ]
  echo 0000:02:00.0 >"$NOVA_DGPU_PCI"
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ ! -s "$ENV_FILE" ]
  echo 0000:01:00.0 >"$NOVA_DGPU_PCI"
  : >"$NOVA_DGPU_DISPLAY"
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ ! -s "$ENV_FILE" ]
  rm "$NOVA_DGPU_DISPLAY"
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ ! -s "$ENV_FILE" ]
  plug card0-DP-5 connected
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$(sed -n 1p "$ENV_FILE")" = "AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu:$NOVA_DEV_DRI/card0" ]
}

# NVIDIA's driver bound but no vendor file of its EGL: Hyprland could not draw
# on the card, and would only hold it awake.
@test "a card whose EGL driver is not there is left out, where the session names its EGL drivers" {
  plug card0-DP-5 connected
  : >"$SCRATCH/seat-card0"
  rm "$NVIDIA"
  run nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$status" -eq 0 ]
  [ -f "$ENV_FILE" ]
  [ ! -s "$ENV_FILE" ]
  [[ $output == *"no EGL driver found for card0"* ]]
}

# The X13 Gen 4 AMD, any single-card computer, and a hybrid one without a
# profile: Hyprland takes every card itself, and is left alone.
@test "a session that pins no card: nothing written, and nothing asked of udev or systemd" {
  unset AQ_DRM_DEVICES __EGL_VENDOR_LIBRARY_FILENAMES
  plug card0-DP-5 connected
  : >"$SCRATCH/seat-card0"
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ -f "$ENV_FILE" ]
  [ ! -s "$ENV_FILE" ]
  [ ! -e "$SCRATCH/calls" ]
}

@test "a session that names no EGL drivers gets the card alone, every driver being there already" {
  unset __EGL_VENDOR_LIBRARY_FILENAMES
  plug card0-DP-6 connected
  : >"$SCRATCH/seat-card0"
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$(cat "$ENV_FILE")" = "AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu:$NOVA_DEV_DRI/card0
NOVA_APPS_AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu" ]
}

# A compositor's file of an earlier login read back in, or the session's
# values imported after a restore: the session's own are what count.
@test "the session's own values, never what an earlier desktop was given" {
  plug card0-DP-5 connected
  : >"$SCRATCH/seat-card0"
  AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu:$NOVA_DEV_DRI/card0 __EGL_VENDOR_LIBRARY_FILENAMES=$NVIDIA:$MESA \
    NOVA_APPS_AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu NOVA_APPS_EGL_VENDOR_LIBRARY_FILENAMES=$MESA \
    nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$(sed -n 1p "$ENV_FILE")" = "AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu:$NOVA_DEV_DRI/card0" ]
  [ "$(sed -n 3p "$ENV_FILE")" = "__EGL_VENDOR_LIBRARY_FILENAMES=$NVIDIA:$MESA" ]
}

# A hand-made ~/.config/uwsm/env-hyprland that names the NVIDIA card for a
# monitor on its ports at every login: uwsm hands it to the whole session, so
# without this every app the session starts loaded NVIDIA's EGL.
@test "a session that names nova-power's card itself: Hyprland keeps it, the apps get the list without it and its EGL driver" {
  export AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu:$NOVA_DEV_DRI/card0 __EGL_VENDOR_LIBRARY_FILENAMES=$NVIDIA:$MESA
  run nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$status" -eq 0 ]
  [ "$(cat "$ENV_FILE")" = "AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu:$NOVA_DEV_DRI/card0
NOVA_APPS_AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu
__EGL_VENDOR_LIBRARY_FILENAMES=$NVIDIA:$MESA
NOVA_APPS_EGL_VENDOR_LIBRARY_FILENAMES=$MESA" ]
  [[ $output == *"the apps are given $NOVA_DEV_DRI/igpu"* ]]
  # With a display on it too: the same, nothing added twice.
  plug card0-DP-5 connected
  : >"$SCRATCH/seat-card0"
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$(sed -n 1p "$ENV_FILE")" = "AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu:$NOVA_DEV_DRI/card0" ]
  [ "$(sed -n 2p "$ENV_FILE")" = "NOVA_APPS_AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu" ]
  # A session that names no EGL drivers: the card alone is the desktop's.
  unset __EGL_VENDOR_LIBRARY_FILENAMES
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$(cat "$ENV_FILE")" = "AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu:$NOVA_DEV_DRI/card0
NOVA_APPS_AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu" ]
  # The desktop that started so lights the display itself: no notice.
  nova-hw-desktop-gpus notice
  [ ! -e "$SCRATCH/notified" ]
}

# The NVIDIA card first, as the Hyprland wiki has it for a docked laptop:
# aquamarine draws on its first card and tells apps to draw there too. With
# Mesa's EGL alone they could not, and the shell, Chrome and Xwayland would
# draw in software, so the apps keep the session's values whole.
@test "a session that names nova-power's card first: Hyprland draws on it, and the apps keep both lists whole" {
  export AQ_DRM_DEVICES=$NOVA_DEV_DRI/card0:$NOVA_DEV_DRI/igpu __EGL_VENDOR_LIBRARY_FILENAMES=$NVIDIA:$MESA
  run nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$status" -eq 0 ]
  [ -f "$ENV_FILE" ]
  [ ! -s "$ENV_FILE" ]
  [[ $output != *"the apps are given"* ]]
  # With a display on it too: nothing added, nothing taken away.
  plug card0-DP-5 connected
  : >"$SCRATCH/seat-card0"
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ ! -s "$ENV_FILE" ]
  # An entry that is not there is skipped by aquamarine as well: the first
  # card that is there is the one it draws on.
  AQ_DRM_DEVICES=$NOVA_DEV_DRI/card9:$NOVA_DEV_DRI/card0:$NOVA_DEV_DRI/igpu nova-hw-desktop-gpus env "$ENV_FILE"
  [ ! -s "$ENV_FILE" ]
}

@test "a pinned card that is not nova-power's, or the only one, and a driver that is the only one, stay the apps' too" {
  export AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu:$NOVA_DEV_DRI/card0 __EGL_VENDOR_LIBRARY_FILENAMES=$NVIDIA:$MESA
  # Where nova-power does not run, the list is its owner's.
  rm "$NOVA_DGPU_PCI"
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ -f "$ENV_FILE" ]
  [ ! -s "$ENV_FILE" ]
  echo 0000:01:00.0 >"$NOVA_DGPU_PCI"
  # The NVIDIA card alone: the whole desktop is on it, and so are the apps.
  AQ_DRM_DEVICES=$NOVA_DEV_DRI/card0 nova-hw-desktop-gpus env "$ENV_FILE"
  [ ! -s "$ENV_FILE" ]
  # NVIDIA's EGL alone named: an empty list would break EGL for every app.
  __EGL_VENDOR_LIBRARY_FILENAMES=$NVIDIA nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$(cat "$ENV_FILE")" = "AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu:$NOVA_DEV_DRI/card0
NOVA_APPS_AQ_DRM_DEVICES=$NOVA_DEV_DRI/igpu" ]
  # Another card left in the list on NVIDIA's driver keeps its EGL.
  card card2 0000:02:00.0 nvidia DP-1:disconnected
  AQ_DRM_DEVICES=$NOVA_DEV_DRI/card2:$NOVA_DEV_DRI/card0 nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$(cat "$ENV_FILE")" = "AQ_DRM_DEVICES=$NOVA_DEV_DRI/card2:$NOVA_DEV_DRI/card0
NOVA_APPS_AQ_DRM_DEVICES=$NOVA_DEV_DRI/card2" ]
}

@test "at boot it waits while nova-power's policy still runs, ten seconds at most" {
  plug card0-DP-5 connected
  : >"$SCRATCH/seat-card0"
  printf '%s\n' activating inactive activating inactive inactive inactive >"$SCRATCH/power"
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$(grep -c '^sleep' "$SCRATCH/calls")" -eq 2 ]
  grep -qx 'systemctl show --property=ActiveState --value nova-power.service' "$SCRATCH/calls"
  grep -qx 'systemctl show --property=ActiveState --value nova-power-gpu.service' "$SCRATCH/calls"
  rm "$SCRATCH/calls"
  yes activating | head -100 >"$SCRATCH/power"
  nova-hw-desktop-gpus env "$ENV_FILE"
  [ "$(grep -c '^sleep 0.5$' "$SCRATCH/calls")" -eq 20 ]
  [ -s "$ENV_FILE" ]
}

@test "Hyprland's unit runs it just before Hyprland, reads the file it writes, never fails the desktop for it, and drops it after" {
  local dropin=$REPO_ROOT/data/systemd/user/wayland-wm@hyprland.desktop.service.d/10-nova-desktop-gpus.conf
  grep -qx 'ExecStartPre=-/usr/lib/nova/bin/nova-hw-desktop-gpus env %t/nova/desktop-gpus.env' "$dropin"
  grep -qx 'EnvironmentFile=-%t/nova/desktop-gpus.env' "$dropin"
  grep -qx 'ExecStopPost=-/usr/bin/rm -f %t/nova/desktop-gpus.env' "$dropin"
  # The unit uwsm makes for the session Nova starts.
  grep -q 'uwsm start .* hyprland.desktop' "$REPO_ROOT/data/session/bin/nova-session-start"
  # The file the notice reads is the one Hyprland's unit reads.
  grep -q '/nova/desktop-gpus.env$' "$REPO_ROOT/src/cli/bin/nova-hw-desktop-gpus"
  local root=$BATS_TEST_TMPDIR/root
  make -s -C "$REPO_ROOT" DESTDIR="$root" install-systemd >/dev/null
  [ -f "$root/usr/lib/systemd/user/wayland-wm@hyprland.desktop.service.d/10-nova-desktop-gpus.conf" ]
  [ -f "$root/usr/lib/systemd/user/nova-desktop-gpus.service" ]
  [ "$(readlink "$root/usr/lib/systemd/user/graphical-session.target.wants/nova-desktop-gpus.path")" = ../nova-desktop-gpus.path ]
}

# Apps get the session's environment from systemd: what uwsm's env.d gives it,
# and what Hyprland's start hands on. Only Hyprland's unit reads the file.
@test "nothing but Hyprland's unit reads the file: no app is given the card or NVIDIA's EGL by it" {
  run grep -rlF 'desktop-gpus.env' "$REPO_ROOT/data" "$REPO_ROOT/src" "$REPO_ROOT/packaging"
  [ "$output" = "$REPO_ROOT/data/systemd/user/wayland-wm@hyprland.desktop.service.d/10-nova-desktop-gpus.conf
$REPO_ROOT/src/cli/bin/nova-hw-desktop-gpus" ]
}

@test "notice: a display on a card this desktop did not start with asks for a new login, with Log Out" {
  local power=$REPO_ROOT/src/power/bin/nova-power
  # It runs when nova-power's record changes, the file nova-power writes.
  grep -qx "PathChanged=$(sed -nE 's|^DGPU_DISPLAY=(/run/.*)$|\1|p' "$power")" \
    "$REPO_ROOT/data/systemd/user/nova-desktop-gpus.path"
  grep -q 'NOVA_DGPU_DISPLAY:-/run/nova-power.dgpu-display}' "$REPO_ROOT/src/cli/bin/nova-hw-desktop-gpus"
  plug card0-DP-5 connected
  echo DP-5 >"$NOVA_DGPU_DISPLAY"
  # Started on the Intel card alone: the session's list, no file of its own.
  nova-hw-desktop-gpus notice
  [ "$(cat "$SCRATCH/notified")" = "-u normal -g 󰍹 -- Log out to use this display It is plugged into the discrete GPU, which the desktop takes when it starts. --button Log Out --exec nova-system-logout" ]
  rm "$SCRATCH/notified"
  mkdir -p "${ENV_FILE%/*}"
  : >"$ENV_FILE"
  nova-hw-desktop-gpus notice
  [ -s "$SCRATCH/notified" ]
  rm "$SCRATCH/notified"
  # The desktop started with the card: it lights the display itself.
  printf 'AQ_DRM_DEVICES=%s\n' "$NOVA_DEV_DRI/igpu:$NOVA_DEV_DRI/card0" >"$ENV_FILE"
  nova-hw-desktop-gpus notice
  [ ! -e "$SCRATCH/notified" ]
  # Unplugged, or no record: nothing to say.
  rm "$ENV_FILE"
  : >"$NOVA_DGPU_DISPLAY"
  nova-hw-desktop-gpus notice
  rm "$NOVA_DGPU_DISPLAY"
  nova-hw-desktop-gpus notice
  [ ! -e "$SCRATCH/notified" ]
}

# A process in the copy of /proc: <pid> <name> [its user, this one's if none].
process() {
  mkdir -p "$NOVA_PROC/$1"
  echo "$2" >"$NOVA_PROC/$1/comm"
  printf 'Name:\t%s\nUid:\t%s\t%s\t%s\t%s\n' "$2" "${3:-$(id -u)}" "${3:-$(id -u)}" "${3:-$(id -u)}" "${3:-$(id -u)}" >"$NOVA_PROC/$1/status"
}

# A program that opened the card while it was on the bus to look for a
# display (NVML in btop, a CUDA probe), or one that had it at the unplug,
# holds it on battery as surely: never left on unsaid. Named, as it is what
# to close, once for each record; another account's is not this one's.
@test "notice: a card held on battery by programs alone names them, once" {
  process 4242 btop
  process 5150 steam
  process 777 ollama 0
  echo "battery 4242" >"$NOVA_DGPU_HELD"
  nova-hw-desktop-gpus notice
  [ "$(cat "$SCRATCH/notified")" = "-u normal -g 󰢮 -- The discrete GPU stays on In use by btop (4242): it goes off once that is closed." ]
  nova-hw-desktop-gpus notice
  [ "$(wc -l <"$SCRATCH/notified")" -eq 1 ]
  echo "battery 777 4242 5150" >"$NOVA_DGPU_HELD"
  nova-hw-desktop-gpus notice
  [ "$(tail -1 "$SCRATCH/notified")" = "-u normal -g 󰢮 -- The discrete GPU stays on In use by btop (4242), steam (5150): it goes off once that is closed." ]
  rm "$SCRATCH/notified"
  echo "battery 777" >"$NOVA_DGPU_HELD"
  nova-hw-desktop-gpus notice
  echo "ac 4242" >"$NOVA_DGPU_HELD"
  nova-hw-desktop-gpus notice
  [ ! -e "$SCRATCH/notified" ]
}

# After its display is unplugged, a desktop that started with the card holds
# it until logout. On battery, with this user's Hyprland among the holders
# nova-power put down at its decline, that is said once for each such record.
@test "notice: a card this desktop holds on battery asks for a logout, once" {
  local power=$REPO_ROOT/src/power/bin/nova-power
  # It runs when that record changes, the file nova-power writes.
  grep -qx "PathChanged=$(sed -nE 's|^DGPU_HELD=(/run/.*)$|\1|p' "$power")" \
    "$REPO_ROOT/data/systemd/user/nova-desktop-gpus.path"
  grep -q 'NOVA_DGPU_HELD:-/run/nova-power.dgpu-held}' "$REPO_ROOT/src/cli/bin/nova-hw-desktop-gpus"
  process 1393 Hyprland
  process 4242 steam
  echo "battery 1393" >"$NOVA_DGPU_HELD"
  nova-hw-desktop-gpus notice
  [ "$(cat "$SCRATCH/notified")" = "-u normal -g 󰢮 -- Log out to turn the discrete GPU off The desktop took it for a display, and keeps it on until you log out. --button Log Out --exec nova-system-logout" ]
  # Once: the path's next start, for this record or the display's, says nothing.
  nova-hw-desktop-gpus notice
  [ "$(wc -l <"$SCRATCH/notified")" -eq 1 ]
  # Another holder beside it: a new record, said again.
  echo "battery 1393 4242" >"$NOVA_DGPU_HELD"
  nova-hw-desktop-gpus notice
  [ "$(wc -l <"$SCRATCH/notified")" -eq 2 ]
  rm "$SCRATCH/notified"
  # Plugged in, or no decline: nothing to say.
  echo "ac 1393" >"$NOVA_DGPU_HELD"
  nova-hw-desktop-gpus notice
  rm "$NOVA_DGPU_HELD"
  nova-hw-desktop-gpus notice
  [ ! -e "$SCRATCH/notified" ]
  # Another account's desktop: that account's to end, not this one's.
  process 1393 Hyprland 0
  echo "battery 1393" >"$NOVA_DGPU_HELD"
  nova-hw-desktop-gpus notice
  [ ! -e "$SCRATCH/notified" ]
}
