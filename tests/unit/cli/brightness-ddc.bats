#!/usr/bin/env bats

load ../test_helper

ddc="$REPO_ROOT/src/cli/bin/nova-brightness-display-ddc"

# The first block of a real screen's EDID: a 1024x600 HDMI panel whose
# brightness runs backwards, HCH:HETECH to ddcutil.
HETECH_EDID='
00ffffffffffff002068040080ee33011a1c010380a05a78ea5525a1574fa028
0f50540000000100010001000100010001000100010101140040415823202010
9300dc0c1100001e000000ff0032303230303931350a20202020000000fd0018
461a8c1e000a202020202020000000fc004845544543480a20202020202001f5'

setup() {
  setup_scratch
  export XDG_RUNTIME_DIR="$SCRATCH/run" NOVA_HARDWARE="$REPO_ROOT/data/hardware"
  export NOVA_DRM_PATH="$SCRATCH/drm" VCP="$SCRATCH/vcp"
  mkdir -p "$XDG_RUNTIME_DIR" "$SCRATCH/bin"
  # ddcutil for one screen on bus 14 (or the one in $SCRATCH/bus), which
  # answers on that bus alone, its brightness in $VCP, out of 100.
  # With $SCRATCH/hang, it never answers, as a monitor or a bus that hangs;
  # with $SCRATCH/deaf, it does not end at a TERM either, and says its
  # process in $SCRATCH/deaf.pid. $SCRATCH/detect-takes holds the seconds a
  # detect takes. With $SCRATCH/replug, the next detect is overtaken by the
  # shell's --forget of the monitor ($HELPER), as when it is replugged, and
  # finds no monitor on HDMI-A-2, as it went.
  cat >"$SCRATCH/bin/ddcutil" <<'EOF'
#!/bin/bash
[[ ! -e $SCRATCH/hang ]] || exec /usr/bin/sleep 20
if [[ -e $SCRATCH/deaf ]]; then
  echo $$ >"$SCRATCH/deaf.pid"
  trap '' TERM
  exec /usr/bin/sleep 20
fi
bus=$(cat "$SCRATCH/bus" 2>/dev/null || echo 14)
case " $* " in
  *" detect "*)
    [[ ! -e $SCRATCH/detect-takes ]] || /usr/bin/sleep "$(<"$SCRATCH/detect-takes")"
    if [[ -e $SCRATCH/replug ]]; then
      /usr/bin/rm "$SCRATCH/replug"
      "$HELPER" --forget HDMI-A-2
      printf 'Display 1\n   I2C bus:          /dev/i2c-3\n   DRM connector:    card1-DP-9\n'
      exit 0
    fi
    printf 'Display 1\n   I2C bus:          /dev/i2c-%s\n   DRM connector:    card1-HDMI-A-2\n' "$bus"
    ;;
  *" --bus $bus "*"getvcp 10 "*) printf 'VCP 10 C %s 100\n' "$(<"$VCP")" ;;
  *" --bus $bus "*"setvcp 10 "*) [[ ! -e $SCRATCH/set-fails ]] || exit 1; echo "${@: -1}" >"$VCP" ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$SCRATCH/bin/ddcutil"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() {
  # A deaf ddcutil the code under test left behind.
  [[ ! -r $SCRATCH/deaf.pid ]] || kill -KILL "$(<"$SCRATCH/deaf.pid")" 2>/dev/null || true
  teardown_scratch
}

# The screen on HDMI-A-2, with the EDID given as hex.
screen() { # hex
  mkdir -p "$NOVA_DRM_PATH/card1-HDMI-A-2"
  local hex=${1//[$'\n ']/} i
  for ((i = 0; i < ${#hex}; i += 2)); do printf "\\x${hex:i:2}"; done >"$NOVA_DRM_PATH/card1-HDMI-A-2/edid"
}

# The same block with another maker and name, DEL:U2720Q: an ordinary screen.
# The maker is bytes 8-9, the name bytes 113-125.
ordinary_edid() {
  local hex=${HETECH_EDID//[$'\n ']/}
  hex=${hex:0:16}10ac${hex:20}
  printf '%s' "${hex:0:226}5532373230510a202020202020${hex:252}"
}

@test "an ordinary screen: Nova's numbers are the screen's" {
  screen "$(ordinary_edid)"
  echo 6 >"$VCP"
  run "$ddc" HDMI-A-2
  [ "$output" = 6 ]
  run "$ddc" HDMI-A-2 25%
  [ "$status" -eq 0 ]
  [ "$(<"$VCP")" = 25 ]
}

@test "a screen that runs backwards reads flipped" {
  screen "$HETECH_EDID"
  echo 0 >"$VCP"
  run "$ddc" HDMI-A-2
  [ "$output" = 100 ]
  echo 94 >"$VCP"
  run "$ddc" HDMI-A-2
  [ "$output" = 6 ]
}

@test "a screen that runs backwards is set flipped" {
  screen "$HETECH_EDID"
  echo 50 >"$VCP"
  run "$ddc" HDMI-A-2 100%
  [ "$output" = 100 ]
  [ "$(<"$VCP")" = 0 ]
  run "$ddc" HDMI-A-2 25%
  [ "$(<"$VCP")" = 75 ]
}

@test "a step up on a screen that runs backwards brightens it" {
  screen "$HETECH_EDID"
  echo 60 >"$VCP"
  run "$ddc" HDMI-A-2 +10%
  [ "$output" = 50 ]
  [ "$(<"$VCP")" = 50 ]
}

@test "a screen without an EDID is driven as it says" {
  echo 6 >"$VCP"
  run "$ddc" HDMI-A-2
  [ "$output" = 6 ]
}

# How many times ddcutil was asked this, once log_calls has it log.
asked() { grep -c -- " $1 " "$SCRATCH/ddc-calls" 2>/dev/null || true; }

log_calls() {
  sed -i '2i echo " $* " >>"'"$SCRATCH"'/ddc-calls"' "$SCRATCH/bin/ddcutil"
}

@test "the keys' 5% steps go by 1% at 5% and under, and stop at 1% and 100%" {
  screen "$(ordinary_edid)"
  for case in 4:+5%:5 5:+5%:10 5:5%-:4 6:5%-:1 2:5%-:1 98:+5%:100 50:+10%:60 50:20%-:30 1:1%-:1; do
    IFS=: read -r from step to <<<"$case"
    echo "$from" >"$VCP"
    run "$ddc" HDMI-A-2 "$step"
    [ "$status" -eq 0 ] || { echo "$case: status $status"; return 1; }
    [ "$output" = "$to" ] || { echo "$case: said $output"; return 1; }
    [ "$(<"$VCP")" = "$to" ] || { echo "$case: set $(<"$VCP")"; return 1; }
  done
}

@test "a percentage set just after a reading needs no reading of its own" {
  screen "$(ordinary_edid)"
  log_calls
  echo 40 >"$VCP"
  "$ddc" HDMI-A-2 >/dev/null
  "$ddc" HDMI-A-2 70% >/dev/null
  [ "$(<"$VCP")" = 70 ]
  [ "$(asked detect)" = 1 ]
  [ "$(asked getvcp)" = 1 ]
}

@test "a display without DDC/CI is not looked for again for a minute" {
  sed -i 's#card1-HDMI-A-2#card1-DP-9#' "$SCRATCH/bin/ddcutil"
  log_calls
  run "$ddc" HDMI-A-2
  [ "$status" -eq 1 ]
  run "$ddc" HDMI-A-2 +5%
  [ "$status" -eq 1 ]
  [ "$(asked detect)" = 1 ]
}

@test "a brightness that cannot be set fails, and the display is looked for again" {
  screen "$(ordinary_edid)"
  echo 40 >"$VCP"
  "$ddc" HDMI-A-2 >/dev/null
  touch "$SCRATCH/set-fails"
  log_calls
  run "$ddc" HDMI-A-2 50%
  [ "$status" -eq 1 ]
  rm "$SCRATCH/set-fails"
  run "$ddc" HDMI-A-2 50%
  [ "$output" = 50 ]
  [ "$(asked detect)" = 1 ]
}

@test "no monitor, or a step it does not take, fails" {
  run "$ddc"
  [ "$status" -eq 1 ]
  for step in 5 +5 up -5% 5%+; do
    run "$ddc" HDMI-A-2 "$step"
    [ "$status" -eq 1 ] || { echo "took $step"; return 1; }
  done
}

# The connector's own link to its DDC bus, as i915 and amdgpu make it, a
# dock's or an MST hub's display too: the screen moved to bus 7, and no
# ddcutil detect is needed to find it.
@test "a connector that names its bus in sysfs is driven on it, with no detect" {
  screen "$(ordinary_edid)"
  mkdir -p "$SCRATCH/devices/i2c-7"
  ln -s "$SCRATCH/devices/i2c-7" "$NOVA_DRM_PATH/card1-HDMI-A-2/ddc"
  echo 7 >"$SCRATCH/bus"
  log_calls
  echo 40 >"$VCP"
  run "$ddc" HDMI-A-2 +5%
  [ "$output" = 45 ]
  [ "$(<"$VCP")" = 45 ]
  [ "$(asked detect)" = 0 ]
  [ "$(asked "--bus 7")" = 2 ]
}

@test "a DisplayPort connector without the link: the AUX channel's adapter under it" {
  screen "$(ordinary_edid)"
  mkdir -p "$NOVA_DRM_PATH/card1-HDMI-A-2/i2c-9"
  echo 9 >"$SCRATCH/bus"
  log_calls
  echo 30 >"$VCP"
  run "$ddc" HDMI-A-2
  [ "$output" = 30 ]
  [ "$(asked detect)" = 0 ]
}

@test "a connector's link wins over a bus kept for it from another display" {
  screen "$(ordinary_edid)"
  echo 40 >"$VCP"
  "$ddc" HDMI-A-2 >/dev/null
  mkdir -p "$SCRATCH/devices/i2c-8"
  ln -s "$SCRATCH/devices/i2c-8" "$NOVA_DRM_PATH/card1-HDMI-A-2/ddc"
  echo 8 >"$SCRATCH/bus"
  run "$ddc" HDMI-A-2 60%
  [ "$output" = 60 ]
  [ "$(<"$VCP")" = 60 ]
}

# NVIDIA's buses come from ddcutil detect alone, and are kept: one that has
# gone to another display since is looked for again in the same run, so that
# no key press is lost to it.
@test "a kept bus that no longer answers is looked for again at once" {
  screen "$(ordinary_edid)"
  echo 40 >"$VCP"
  "$ddc" HDMI-A-2 >/dev/null
  echo 15 >"$SCRATCH/bus"
  log_calls
  run "$ddc" HDMI-A-2 +5%
  [ "$status" -eq 0 ]
  [ "$output" = 45 ]
  [ "$(asked detect)" = 1 ]
}

# The shell forgets a display as it comes or goes: one plugged in with
# DDC/CI just after another without it is looked for at once, not after a
# minute.
# How long the helper took, in ms, from <since> ($EPOCHREALTIME).
took() { # since
  local now=${EPOCHREALTIME/./} then=${1/./}
  echo $(((now - then) / 1000))
}

@test "a display that stops answering is given up in about five seconds, whatever was to follow" {
  screen "$(ordinary_edid)"
  echo 40 >"$VCP"
  "$ddc" HDMI-A-2 >/dev/null
  touch "$SCRATCH/hang"
  local since=$EPOCHREALTIME ms
  run "$ddc" HDMI-A-2 +5%
  ms=$(took "$since")
  [ "$status" -eq 1 ]
  echo "took $ms ms" >&2
  ((ms >= 4500 && ms < 8000))
}

# NVIDIA's driver can take more than five seconds over a detect, every bus
# in turn, with monitors that answer (recheck 168).
@test "a detect that takes six seconds, as NVIDIA's can, finds the display" {
  screen "$(ordinary_edid)"
  echo 6 >"$SCRATCH/detect-takes"
  echo 30 >"$VCP"
  run "$ddc" HDMI-A-2
  [ "$status" -eq 0 ]
  [ "$output" = 30 ]
}

# Whether the deaf ddcutil is gone, within <tenths> of a second.
deaf_gone() { # tenths
  local pid i
  pid=$(<"$SCRATCH/deaf.pid")
  for ((i = 0; i < $1; i++)); do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.1
  done
  ! kill -0 "$pid" 2>/dev/null
}

# A ddcutil left running holds its bus's lock, and the next press loses the
# bus to it (recheck 168, finding 4).
@test "a ddcutil that does not end at the TERM is killed a second later" {
  screen "$(ordinary_edid)"
  echo 40 >"$VCP"
  "$ddc" HDMI-A-2 >/dev/null
  touch "$SCRATCH/deaf"
  local since=$EPOCHREALTIME ms
  run "$ddc" HDMI-A-2 +5%
  ms=$(took "$since")
  [ "$status" -eq 1 ]
  echo "took $ms ms" >&2
  ((ms >= 5500 && ms < 9000))
  deaf_gone 10
}

# As the shell's keys run it, under timeout -k 1 <limit>, which stops the
# helper's whole process group at the limit: its own timeout, in that group,
# passes the TERM on to ddcutil, and kills it a second later.
@test "the helper stopped at the shell's limit leaves no ddcutil behind" {
  screen "$(ordinary_edid)"
  echo 40 >"$VCP"
  "$ddc" HDMI-A-2 >/dev/null
  touch "$SCRATCH/deaf"
  run timeout -k 1 2 "$ddc" HDMI-A-2 +5%
  [ "$status" -eq 124 ]
  deaf_gone 20
}

# A detect cut off says nothing of the display: it is not kept as one
# without DDC/CI, and the next press looks again.
@test "a detect that hangs is given up in about ten seconds, and the next press looks again" {
  screen "$(ordinary_edid)"
  log_calls
  touch "$SCRATCH/hang"
  local since=$EPOCHREALTIME ms
  run "$ddc" HDMI-A-2
  ms=$(took "$since")
  [ "$status" -eq 1 ]
  echo "took $ms ms" >&2
  ((ms >= 9500 && ms < 13000))
  rm "$SCRATCH/hang"
  echo 30 >"$VCP"
  run "$ddc" HDMI-A-2 +5%
  [ "$status" -eq 0 ]
  [ "$output" = 35 ]
  [ "$(asked detect)" = 2 ]
}

# A run still going as the monitor is replugged was for the monitor that
# went: what it found, no monitor on the connector, is not kept for the one
# that came (recheck 168, finding 7).
@test "a run the shell's --forget overtook keeps nothing for the monitor after it" {
  screen "$(ordinary_edid)"
  export HELPER=$ddc
  touch "$SCRATCH/replug"
  run "$ddc" HDMI-A-2
  [ "$status" -eq 1 ]
  echo 30 >"$VCP"
  run "$ddc" HDMI-A-2
  [ "$status" -eq 0 ]
  [ "$output" = 30 ]
}

@test "--forget: a display is looked for again at once" {
  sed -i 's#card1-HDMI-A-2#card1-DP-9#' "$SCRATCH/bin/ddcutil"
  run "$ddc" HDMI-A-2
  [ "$status" -eq 1 ]
  sed -i 's#card1-DP-9#card1-HDMI-A-2#' "$SCRATCH/bin/ddcutil"
  echo 20 >"$VCP"
  run "$ddc" HDMI-A-2
  [ "$status" -eq 1 ]
  "$ddc" --forget HDMI-A-2
  run "$ddc" HDMI-A-2
  [ "$output" = 20 ]
}

@test "--forget without a name forgets every display, and with nothing kept is no failure" {
  run "$ddc" --forget
  [ "$status" -eq 0 ]
  screen "$(ordinary_edid)"
  echo 20 >"$VCP"
  "$ddc" HDMI-A-2 >/dev/null
  [ -n "$(ls "$XDG_RUNTIME_DIR/nova/brightness-ddc")" ]
  run "$ddc" --forget
  [ "$status" -eq 0 ]
  [ -z "$(ls "$XDG_RUNTIME_DIR/nova/brightness-ddc")" ]
}
