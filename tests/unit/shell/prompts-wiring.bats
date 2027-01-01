#!/usr/bin/env bats

# Who the polkit card says is asking (plugins/polkit/bin/asker), from a
# stand-in for /proc.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_PROC=$SCRATCH/proc
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/sh\necho 100\n' >"$SCRATCH/bin/pgrep"
  # A service's action, and a program's that pkexec runs.
  cat >"$SCRATCH/bin/pkaction" <<'STUB'
#!/bin/sh
echo "$3:"
echo "  message:           Authentication is required"
echo "  vendor:            The systemd Project"
echo "  vendor_url:        https://systemd.io"
[ "$3" != org.nova.update ] || echo "  annotation:        org.freedesktop.policykit.exec.path -> /usr/lib/nova/bin/nova-update"
STUB
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$PATH"
  process 100 90 /usr/bin/pkexec
}

teardown() { teardown_scratch; }

process() { # pid parent file
  mkdir -p "$NOVA_PROC/$1"
  printf 'Name:\tNova\nPPid:\t%s\n' "$2" >"$NOVA_PROC/$1/status"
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

@test "Nova's own shell is Nova" {
  process 90 80 /usr/bin/quickshell
  [ "$(asker org.nova.update)" = "by Nova" ]
}

@test "a service's action is asked through the service" {
  [ "$(asker org.freedesktop.systemd1.manage-units)" = "through The systemd Project" ]
}

@test "nobody is named where nobody is known" {
  process 90 1 /usr/bin/bash
  run asker org.freedesktop.policykit.exec
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}
