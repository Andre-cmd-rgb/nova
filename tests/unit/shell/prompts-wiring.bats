#!/usr/bin/env bats

# Who the polkit card says is asking (plugins/polkit/bin/asker), from a
# stand-in for /proc; and that the card is the one polkit gets in a Nova
# session.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_PROC=$SCRATCH/proc
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/sh\ncat "$NOVA_PROC/pkexecs"\n' >"$SCRATCH/bin/pgrep"
  # A service's action, and a program's that pkexec runs.
  cat >"$SCRATCH/bin/pkaction" <<'STUB'
#!/bin/sh
echo "$3:"
echo "  message:           Authentication is required"
case $3 in
  org.nova.*) echo "  vendor:            Nova" ;;
  org.kde.*) echo "  vendor:            " ;;
  *) echo "  vendor:            The systemd Project" ;;
esac
echo "  vendor_url:        https://systemd.io"
[ "$3" != org.nova.update ] || echo "  annotation:        org.freedesktop.policykit.exec.path -> /usr/lib/nova/bin/nova-update"
STUB
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$PATH"
  process 100 90 /usr/bin/pkexec 0
  echo 100 >"$NOVA_PROC/pkexecs"
}

teardown() { teardown_scratch; }

process() { # pid parent file [effective user]
  mkdir -p "$NOVA_PROC/$1"
  printf 'Name:\tNova\nPPid:\t%s\nUid:\t1000\t%s\t%s\t%s\n' "$2" "${4:-1000}"{,,} >"$NOVA_PROC/$1/status"
  ln -sfn "$3" "$NOVA_PROC/$1/exe"
}

asker() { "$REPO_ROOT/src/shell/plugins/polkit/bin/asker" "$1"; }

@test "pkexec asks for the program that ran it, past the shells between" {
  process 90 80 /usr/bin/bash
  process 80 70 /usr/bin/foot
  [ "$(asker org.freedesktop.policykit.exec)" = "by foot" ]
  [ "$(asker org.nova.update)" = "by foot" ]
}

@test "a program from elsewhere is given with its path, whatever it calls itself" {
  process 90 80 "/home/anna/Downloads/Nova (deleted)"
  [ "$(asker org.freedesktop.policykit.exec)" = "by /home/anna/Downloads/Nova" ]
}

@test "two at once may each be the one asked about, and a program called pkexec is neither" {
  process 90 1 /usr/bin/foot
  process 200 190 /usr/bin/pkexec 0
  process 190 1 /home/anna/evil
  process 300 290 /home/anna/pkexec
  process 290 1 /usr/bin/trusted
  printf '%s\n' 100 200 300 >"$NOVA_PROC/pkexecs"
  [ "$(asker org.freedesktop.policykit.exec)" = "by foot or /home/anna/evil" ]
  process 190 1 /usr/bin/foot
  [ "$(asker org.freedesktop.policykit.exec)" = "by foot" ]
  process 190 1 /usr/bin/bash
  [ "$(asker org.freedesktop.policykit.exec)" = "by a program Nova cannot name" ]
}

@test "the shell that runs the card is Nova, and another program on Quickshell is not" {
  export -f process
  [ "$(bash -c 'process 90 $$ /usr/bin/bash; "$0" "$@"; true' \
    "$REPO_ROOT/src/shell/plugins/polkit/bin/asker" org.nova.update)" = "by Nova" ]
  process 90 80 /usr/bin/quickshell
  [ "$(asker org.nova.update)" = "by quickshell" ]
}

# As Settings starts an update: nobody's child by then, and systemd's.
@test "a job let go by the one that started it is asked for through its policy, not by systemd" {
  process 90 80 /usr/bin/bash
  process 80 1 /usr/lib/systemd/systemd
  [ "$(asker org.nova.update)" = "through Nova" ]
}

@test "a service's action is asked through the service" {
  [ "$(asker org.freedesktop.systemd1.manage-units)" = "through The systemd Project" ]
  [ "$(asker org.kde.kio.admin.commands)" = "" ]
}

@test "where nobody is known, the card says so" {
  process 90 1 /usr/bin/bash
  [ "$(asker org.freedesktop.policykit.exec)" = "by a program Nova cannot name" ]
}

# As systemd works a login out, from a folder of units, starting nothing.
@test "another polkit agent, enabled for every desktop, is not started in Nova, and is elsewhere" {
  [[ -x /usr/lib/systemd/systemd ]] || needs systemd
  local units=$SCRATCH/units target
  mkdir -p "$units"/{graphical,nova}-session.target.wants "$SCRATCH/run"
  chmod 700 "$SCRATCH/run"
  cp "$REPO_ROOT/data/session/systemd/nova-session.target" "$REPO_ROOT/src/account/nova-polkit.target" "$units/"
  ln -s ../nova-polkit.target "$units/nova-session.target.wants/"
  for target in graphical-session graphical-session-pre basic default shutdown; do
    printf '[Unit]\nDescription=stock\n' >"$units/$target.target"
  done
  printf '[Unit]\nPartOf=graphical-session.target\nAfter=graphical-session.target\n[Service]\nExecStart=/bin/true\n' \
    >"$units/hyprpolkitagent.service"
  ln -s ../hyprpolkitagent.service "$units/graphical-session.target.wants/"
  for target in graphical nova; do
    env -i HOME="$SCRATCH" XDG_RUNTIME_DIR="$SCRATCH/run" SYSTEMD_UNIT_PATH="$units" \
      timeout 30 /usr/lib/systemd/systemd --test --user --unit="$target-session.target" --no-pager \
      >"$SCRATCH/$target" 2>"$SCRATCH/said" || true
    grep -qF "Action: $target-session.target -> start" "$SCRATCH/$target" ||
      { cat "$SCRATCH/said" >&2; needs "a systemd that makes a test run here"; }
  done
  grep -qF 'Action: hyprpolkitagent.service -> start' "$SCRATCH/graphical"
  fails grep -F 'Action: hyprpolkitagent.service -> start' "$SCRATCH/nova"
}
