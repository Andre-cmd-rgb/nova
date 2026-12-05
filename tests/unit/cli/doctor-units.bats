#!/usr/bin/env bats

# What starts nova-doctor-services, as systemd reads the units `make install`
# lays out (the script itself is in doctor-services.bats): every unit of
# Nova's that can fail, in both managers.

load ../test_helper

setup_file() {
  export ROOT=$BATS_FILE_TMPDIR/root
  install_tree "$ROOT"
}

setup() { setup_scratch; }

teardown() { teardown_scratch; }

needs_systemd() {
  [[ ! -x /usr/lib/systemd/systemd ]] || return 0
  [[ -z ${NOVA_STRICT_TESTS:-} ]] || return 1
  skip "needs systemd"
}

# Writes to <file> "<unit> <setting> <value>" for each unit's OnFailure= and
# OnSuccess= and their job modes, as `systemd --test` loads the <manager>'s
# units of the tree, and those in $SCRATCH/standins, for a start of all of
# <unit>... It starts nothing, and no generator runs. Each unit is a block,
# "→ Unit <name>:", its settings indented by two tabs.
starts_on_failure() { # file manager unit...
  local file=$1 manager=$2 standins=$SCRATCH/standins target
  shift 2
  mkdir -p "$standins" "$SCRATCH/none"
  for target in basic default shutdown sysinit sockets timers paths multi-user graphical-session graphical-session-pre; do
    printf '[Unit]\nDescription=%s\n' "$target" >"$standins/$target.target"
  done
  printf '[Unit]\nDescription=all of them\nWants=%s\n' "$*" >"$standins/the-test.target"
  if ! env -i HOME="$SCRATCH" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
    SYSTEMD_UNIT_PATH="$ROOT/usr/lib/systemd/$manager:$standins" \
    SYSTEMD_GENERATOR_PATH="$SCRATCH/none" SYSTEMD_ENVIRONMENT_GENERATOR_PATH="$SCRATCH/none" \
    timeout 30 /usr/lib/systemd/systemd --test --"$manager" --unit=the-test.target --no-pager \
    >"$SCRATCH/loaded" 2>"$SCRATCH/systemd.log" || ! grep -q $'^\t→ Unit the-test.target:' "$SCRATCH/loaded"; then
    # CI asks for the check (NOVA_STRICT_TESTS): there a skip would pass it
    # unseen.
    if [[ -n ${NOVA_STRICT_TESTS:-} ]]; then
      cat "$SCRATCH/systemd.log"
      return 1
    fi
    skip "systemd cannot make a test run here, or prints it differently"
  fi
  # A unit systemd could not take is printed short, without the settings
  # looked for (a socket's path in a runtime folder too deep is one).
  awk '
    $1 == "→" && $2 == "Unit" { unit = $3; sub(/:$/, "", unit); next }
    /^\t\tUnit Load State: / && $4 != "loaded" { print unit, "Load", $4 }
    /^\t\tOn(Failure|Success)(JobMode)?: / { setting = $1; sub(/:$/, "", setting); print unit, setting, $2 }' \
    "$SCRATCH/loaded" >"$file"
  if grep -E "^($(printf '%s|' "$@" | sed 's/[.]/[.]/g; s/|$//')) Load " "$file"; then
    grep -i 'bad\|invalid\|fail' "$SCRATCH/systemd.log" || true
    return 1
  fi
}

# The unit files of Nova's of each kind that can fail, in the tree's folder
# of <manager>'s units. A target never fails.
units_that_fail() { # manager
  find "$ROOT/usr/lib/systemd/$1" -maxdepth 1 -type f -name 'nova-*' \
    \( -name '*.service' -o -name '*.socket' -o -name '*.timer' -o -name '*.path' \) -printf '%f\n' | sort
}

# Sockets, timers and paths too: nova-dictationd.socket, the apps' daily
# update, the GPU's retry, Chrome's theme. The doctor's own units have a
# drop-in of the same name in place of the prefix's, or a failure of its own
# would start it again.
@test "every unit of Nova's that can fail starts the doctor, in both managers, and the doctor's own do not" {
  needs_systemd
  local manager unit wrong=()
  local -a nova
  for manager in system user; do
    mapfile -t nova < <(units_that_fail "$manager")
    ((${#nova[@]} >= 5))
    starts_on_failure "$SCRATCH/found" "$manager" "${nova[@]}"
    for unit in "${nova[@]}"; do
      case $unit in
        nova-doctor-services.*)
          if grep -q "^$unit OnFailure " "$SCRATCH/found"; then wrong+=("$manager: $unit starts something when it fails"); fi ;;
        *)
          grep -qx "$unit OnFailure nova-doctor-services.service" "$SCRATCH/found" || wrong+=("$manager: $unit starts no doctor when it fails") ;;
      esac
    done
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  # Each kind there is.
  units_that_fail user | grep -q '\.socket$'
  units_that_fail system | grep -q '\.timer$'
  units_that_fail system | grep -q '\.path$'
}
