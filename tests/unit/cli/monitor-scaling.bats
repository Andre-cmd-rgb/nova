#!/usr/bin/env bats

# nova-hyprland-monitor-scaling, behind the scale keys and the bar: the focused
# display's scale shown, or the change asked of Nova's config
# (tests/unit/session/hypr-displays.bats has what comes of it).

load ../test_helper

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls"
  mkdir -p "$SCRATCH/bin"
  cat >"$SCRATCH/bin/hyprctl" <<'EOF'
#!/bin/bash
echo "$*" >>"$CALLS"
[[ $1 != monitors ]] || echo '[{"name": "DP-9", "scale": 1, "focused": false}, {"name": "eDP-1", "scale": 1.600000023841858, "focused": true}]'
EOF
  chmod +x "$SCRATCH/bin/hyprctl"
  : >"$CALLS"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:/usr/bin"
}

teardown() { teardown_scratch; }

@test "the focused display's scale, as a plain number" {
  run nova-hyprland-monitor-scaling
  [ "$status" -eq 0 ]
  [ "$output" = 1.6 ]
}

@test "up, down and a scale from 1 to 4 are the config's to make" {
  for to in up down 1 1.3333333333333333 4.0; do nova-hyprland-monitor-scaling "$to"; done
  [ "$(cat "$CALLS")" = 'eval nova.displays.rescale("up")
eval nova.displays.rescale("down")
eval nova.displays.rescale(1)
eval nova.displays.rescale(1.3333333333333333)
eval nova.displays.rescale(4.0)' ]
}

@test "anything else is the usage, and nothing changes" {
  for scale in 0.5 4.5 10 abc 1,5 -2 '1) os.exit('; do
    run nova-hyprland-monitor-scaling "$scale"
    [ "$status" -eq 2 ]
    [ "$output" = "Usage: nova hyprland monitor scaling [up|down|SCALE]" ]
  done
  [ ! -s "$CALLS" ]
}
