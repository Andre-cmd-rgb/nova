#!/usr/bin/env bats

# Whether the computer has to restart to run what is installed.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_MODULES_DIR=$SCRATCH/modules NOVA_NVIDIA_VERSION_FILE=$SCRATCH/nvidia OWNED=1 DRIVER=
  MODULES=$NOVA_MODULES_DIR/$(uname -r)
  write_file "$MODULES/modules.order"
  write_file "$MODULES/pkgbase" linux-cachyos
  mkdir "$SCRATCH/bin"
  cat >"$SCRATCH/bin/pacman" <<'SH'
#!/bin/bash
case $1 in
  -Qqo) [[ -n $OWNED ]] ;;
  -Q) [[ -n $DRIVER ]] && echo "nvidia-utils $DRIVER" ;;
esac
SH
  chmod +x "$SCRATCH/bin/pacman"
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

expect() { # status output
  run "$REPO_ROOT/src/update/nova-update-restart-needed"
  [ "$status" -eq "$1" ]
  [ "$output" = "$2" ]
}

@test "what runs is what is installed" {
  expect 1 ''
  # A driver with no card on, and a card with another driver.
  DRIVER=620.73.04-1 expect 1 ''
  echo 620.73.04 >"$NOVA_NVIDIA_VERSION_FILE"
  expect 1 ''
  DRIVER=1:620.73.04-2 expect 1 ''
}

@test "the kernel's package was replaced" {
  OWNED= expect 0 "The running kernel was replaced"
  rm -r "$MODULES"
  expect 0 "The running kernel was replaced"
}

@test "NVIDIA's driver was updated under its module" {
  echo 615.10 >"$NOVA_NVIDIA_VERSION_FILE"
  DRIVER=620.73.04-1 expect 0 "The NVIDIA driver was updated"
}
