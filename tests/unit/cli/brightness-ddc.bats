#!/usr/bin/env bats

# nova-brightness-display-ddc: which bus a monitor is on, and what it answers.
# ddcutil is a stub for one monitor, on the bus in $SCRATCH/bus, at 60 of 100.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_DRM_PATH=$SCRATCH/drm NOVA_HARDWARE=$REPO_ROOT/data/hardware CALLS=$SCRATCH/calls
  connector=$NOVA_DRM_PATH/card1-HDMI-A-2
  mkdir -p "$SCRATCH/bin" "$connector"
  printf 'an EDID, and the name\0\0\0\xfc\0DELL U2720Q\n' >"$connector/edid"
  echo 14 >"$SCRATCH/bus"
  cat >"$SCRATCH/bin/ddcutil" <<'STUB'
#!/bin/bash
echo "${*:2}" >>"$CALLS"
bus=$(<"$SCRATCH/bus")
case " $* " in
  *" detect "*)
    printf 'Display 1\n   I2C bus:          /dev/i2c-3\n   DRM connector:    card1-DP-9\n'
    printf 'Display 2\n   I2C bus:          /dev/i2c-%s\n   DRM connector:    card1-HDMI-A-2\n' "$bus"
    ;;
  *" --bus $bus getvcp 10 "*) echo 'VCP 10 C 60 100' ;;
  *) exit 1 ;;
esac
STUB
  chmod +x "$SCRATCH/bin/ddcutil"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
}

teardown() { teardown_scratch; }

@test "the bus is the one the connector names, and no other is asked" {
  ln -s ../../../i2c-14 "$connector/ddc"
  [ "$(nova-brightness-display-ddc HDMI-A-2)" = "14 60 100 0" ]
  [ "$(cat "$CALLS")" = '--bus 14 getvcp 10 --brief' ]
}

@test "or a DisplayPort's own channel" {
  mkdir "$connector/i2c-14"
  [ "$(nova-brightness-display-ddc HDMI-A-2)" = "14 60 100 0" ]
}

@test "named by none, it is the one ddcutil finds the monitor on" {
  [ "$(nova-brightness-display-ddc HDMI-A-2)" = "14 60 100 0" ]
  grep -qx 'detect --brief' "$CALLS"
}

@test "the one it was on before is asked first, and looked for again when it does not answer" {
  [ "$(nova-brightness-display-ddc HDMI-A-2 14)" = "14 60 100 0" ]
  fails grep -q detect "$CALLS"
  [ "$(nova-brightness-display-ddc HDMI-A-2 3)" = "14 60 100 0" ]
  grep -q detect "$CALLS"
}

@test "a model that runs backwards is told as one" {
  printf 'an EDID, and the name\0\0\0\xfc\0HETECH\n' >"$connector/edid"
  [ "$(nova-brightness-display-ddc HDMI-A-2)" = "14 60 100 1" ]
}

@test "a monitor that does not answer, and one that is not there, fail" {
  run nova-brightness-display-ddc DP-4
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  printf '#!/bin/sh\nexit 1\n' >"$SCRATCH/bin/ddcutil"
  run nova-brightness-display-ddc HDMI-A-2
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}
