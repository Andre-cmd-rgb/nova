#!/usr/bin/env bats

# tools/latency-check boots a VM, so here only what it refuses before it looks
# for one: a wrong experiment, round count or config is said at once, not
# after a minute of booting (docs/performance.md has the runs themselves).

load ../test_helper

TOOL="$REPO_ROOT/tools/latency-check"

setup() { setup_scratch; }
teardown() { teardown_scratch; }

@test "an experiment it does not know is refused with the usage" {
  run "$TOOL" disk base
  [ "$status" -eq 2 ]
  [[ $output == *"cpu|memory|io|net"* ]]
}

@test "an experiment with no config is refused" {
  run "$TOOL" cpu
  [ "$status" -eq 2 ]
}

@test "an option with no value is refused with the usage" {
  run "$TOOL" cpu --rounds
  [ "$status" -eq 2 ]
  run "$TOOL" --rounds
  [ "$status" -eq 2 ]
  [[ $output == *"cpu|memory|io|net"* ]]
}

@test "a count that is not a number is refused" {
  run "$TOOL" --rounds 0 cpu base
  [ "$status" -eq 2 ]
  [[ $output == *"not a number: 0"* ]]
}

@test "a config with what the guest's command line cannot carry is refused" {
  run "$TOOL" cpu 'base,s300'
  [ "$status" -eq 2 ]
  [[ $output == *"not a config"* ]]
  run "$TOOL" cpu 'base s300'
  [ "$status" -eq 2 ]
}

@test "kernel arguments a shell would read are refused before the VM boots" {
  run "$TOOL" --append 'audit=0;reboot' idle base
  [ "$status" -eq 2 ]
  [[ $output == *"not kernel arguments: audit=0;reboot"* ]]
  run "$TOOL" --append '$(id)' idle base
  [ "$status" -eq 2 ]
  run "$TOOL" --append '' idle base
  [ "$status" -eq 2 ]
}

@test "a folder to keep is taken by its whole path, and one the VM cannot be handed is refused before it is made" {
  run "$TOOL" --keep "$SCRATCH/a,b" cpu base
  [ "$status" -eq 2 ]
  [[ $output == *"a folder the VM cannot be handed: "*"/a,b"* ]]
  run "$TOOL" --keep "$SCRATCH/a b" cpu base
  [ "$status" -eq 2 ]
  [ ! -e "$SCRATCH/a,b" ]
  [ ! -e "$SCRATCH/a b" ]
  # A relative one, by its whole path.
  cd "$SCRATCH"
  run "$TOOL" --keep 'c,d/e' cpu base
  [ "$status" -eq 2 ]
  [[ $output == *"cannot be handed: /"*"/c,d/e"* ]]
  [ ! -e "$SCRATCH/c,d" ]
}

@test "the guest it boots is a program the kernel can start" {
  [ -x "$REPO_ROOT/tools/latency-check.guest" ]
  head -n 1 "$REPO_ROOT/tools/latency-check.guest" | grep -q '^#!/bin/bash'
}
