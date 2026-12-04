#!/usr/bin/env bats

# Nova's user units run in a person's session, never in a system account's
# user manager. The greeter (greetd's `greeter` account) has a user manager
# too, as every login does, and its Hyprland, started without uwsm, started
# graphical-session.target there: every unit of a desktop session then ran as
# the greeter, and on 12-04 the session guard ended the greeter 16 s in,
# after every logout. Each unit file Nova installs for the user manager, as
# `make install` lays them out, says ConditionUser=!@system; systemd itself
# is asked about each, and starts nothing.

load ../test_helper

setup_file() {
  export ROOT=$BATS_FILE_TMPDIR/root
  install_tree "$ROOT"
}

setup() {
  setup_scratch
  if [[ ! -x /usr/lib/systemd/systemd ]]; then
    [[ -z ${NOVA_STRICT_TESTS:-} ]] || return 1
    skip "needs systemd"
  fi
  units=$ROOT/usr/lib/systemd/user
  # Nova's unit files there: the links that mask an autostart entry, the
  # .wants links and the drop-in folders aside.
  mapfile -t nova < <(find "$units" -maxdepth 1 -type f -printf '%f\n' | sort)
  # The units around them that are not Nova's, as stand-ins.
  standins=$SCRATCH/standins
  mkdir -p "$standins"
  for target in graphical-session.target graphical-session-pre.target basic.target default.target shutdown.target; do
    printf '[Unit]\nDescription=%s\n' "$target" >"$standins/$target"
  done
}

teardown() { teardown_scratch; }

@test "systemd reads ConditionUser=!@system in every unit Nova installs for the user manager" {
  ((${#nova[@]} > 10))
  # One start that pulls in every one of them, as systemd prints it.
  printf '[Unit]\nDescription=all of them\nWants=%s\n' "${nova[*]}" >"$standins/the-test.target"
  if ! env -i HOME="$SCRATCH" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" SYSTEMD_UNIT_PATH="$units:$standins" \
    timeout 30 /usr/lib/systemd/systemd --test --user --unit=the-test.target --no-pager >"$SCRATCH/transaction" 2>"$SCRATCH/systemd.log" ||
    ! grep -q $'^\t→ Unit the-test.target:' "$SCRATCH/transaction"; then
    if [[ -n ${NOVA_STRICT_TESTS:-} ]]; then
      cat "$SCRATCH/systemd.log"
      return 1
    fi
    skip "systemd cannot make a test run here, or prints it differently"
  fi
  # A unit's block starts with a tab, an arrow and "Unit <name>:"; its
  # conditions are indented by two tabs.
  conditioned=$(awk '
    $2 == "Unit" && NF == 3 { unit = $3; sub(/:$/, "", unit) }
    /^\t\tConditionUser: !@system / { print unit }' "$SCRATCH/transaction")
  missing=$(printf '%s\n' "${nova[@]}" | grep -vxF -f <(printf '%s\n' "$conditioned") || true)
  if [[ -n $missing ]]; then
    printf 'runs in a system account'\''s user manager (no ConditionUser=!@system): %s\n' $missing
    return 1
  fi
}

@test "as a system account, systemd skips every one of them; as a person, their ConditionUser lets each run" {
  # 963 is the greeter's uid on the P1: a user namespace's, mapped to the
  # test's own.
  unshare -U --map-user=963 --map-group=963 true 2>/dev/null || skip "no user namespaces here to be a system account in"
  # systemd stops at the first condition that fails: each unit is asked
  # about with its ConditionUser alone, its other conditions taken out.
  mkdir "$SCRATCH/alone"
  for unit in "${nova[@]}"; do
    awk '!/^(Condition|Assert)[A-Za-z]+=/ || /^ConditionUser=/' "$units/$unit" >"$SCRATCH/alone/$unit"
  done
  for unit in "${nova[@]}"; do
    run env SYSTEMD_UNIT_PATH="$SCRATCH/alone:$standins" unshare -U --map-user=963 --map-group=963 \
      systemd-analyze --user condition --unit="$unit"
    if ((status == 0)) || [[ $output != *"$unit: ConditionUser=!@system failed."* ]]; then
      printf 'runs as a system account: %s\n%s\n' "$unit" "$output"
      return 1
    fi
    # A person's account; the tests may run as another.
    (($(id -u) >= 1000)) || continue
    run env SYSTEMD_UNIT_PATH="$SCRATCH/alone:$standins" systemd-analyze --user condition --unit="$unit"
    [ "$status" -eq 0 ]
  done
}
