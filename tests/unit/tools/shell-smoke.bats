#!/usr/bin/env bats

# tools/shell-smoke's checks before it starts anything. Under
# NOVA_STRICT_TESTS, which CI sets, a run with no PAM service for the boot
# lock fails there, rather than skips the lock and passes: CI installs the
# service (workflows.bats), and a ci.yml that stopped would pass unseen.
# NOVA_PAM_DIR stands in for /etc/pam.d, and the tools it asks for are
# stand-ins that start nothing. A run that gets past those checks stops at
# its next step, reading the session's environment from env.lua, which this
# tree has none of: no compositor or shell is started here.

load ../test_helper

setup() {
  setup_scratch
  root=$SCRATCH/root
  mkdir -p "$SCRATCH/bin" "$SCRATCH/pam.d" "$root/usr/share/nova/shell" "$root/usr/bin"
  : >"$root/usr/share/nova/shell/shell.qml"
  # Each tool it asks for, read from its own list: one missing here was
  # looked for on the computer, and where that has no sway (the package's
  # check()) the run stopped there, at "needs swaymsg".
  local tool tools
  tools=$(sed -n 's/^for tool in \(.*\); do$/\1/p' "$REPO_ROOT/tools/shell-smoke")
  [[ $tools == *' lua '* ]]
  for tool in $tools; do
    printf '#!/bin/sh\necho "%s ran" >>"%s/ran"\nexit 1\n' "$tool" "$SCRATCH" >"$SCRATCH/bin/$tool"
    chmod +x "$SCRATCH/bin/$tool"
  done
  # A session is started with the tree's commands first: its
  # dbus-run-session is a stand-in too, should a run ever get that far.
  cp "$SCRATCH/bin/dbus-run-session" "$root/usr/bin/"
}

teardown() { teardown_scratch; }

smoke() { # [NAME=value...]
  env -u WAYLAND_DISPLAY -u NOVA_STRICT_TESTS PATH="$SCRATCH/bin:$PATH" NOVA_PAM_DIR="$SCRATCH/pam.d" \
    TMPDIR="$SCRATCH" "$@" "$REPO_ROOT/tools/shell-smoke" --root "$root"
}

@test "under NOVA_STRICT_TESTS, no PAM service for the boot lock fails the run before it starts anything" {
  run smoke NOVA_STRICT_TESTS=1
  [ "$status" -eq 1 ]
  [ "$output" = "shell-smoke: no $SCRATCH/pam.d/nova-lock-password, which CI installs: under NOVA_STRICT_TESTS the boot lock fails rather than skips" ]
  [ ! -e "$SCRATCH/ran" ]
}

@test "with the boot lock's PAM service there, or not under NOVA_STRICT_TESTS, the run goes on" {
  : >"$SCRATCH/pam.d/nova-lock-password"
  run smoke NOVA_STRICT_TESTS=1
  [ "$status" -eq 1 ]
  [[ $output == *"shell-smoke: could not read the session's environment from env.lua" ]]
  [[ $output != *"which CI installs"* ]]
  rm "$SCRATCH/pam.d/nova-lock-password"
  run smoke
  [ "$status" -eq 1 ]
  [[ $output == *"shell-smoke: could not read the session's environment from env.lua" ]]
  [[ $output != *"which CI installs"* ]]
  [ ! -e "$SCRATCH/ran" ]
}
