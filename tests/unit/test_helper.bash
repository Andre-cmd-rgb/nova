# Shared bats helpers for every unit test. Load with `load ../test_helper`.

# Never as root. The programs Nova runs as root drop their NOVA_ test seams
# when they run so (tests/unit/tools/installed-tree.bats), and the tests of
# them would then act on this computer: its packages, its login screen.
if ((EUID == 0)); then
  echo "The unit tests do not run as root: as root, the programs they test ignore the tests' stand-ins and would change this computer. Run them as an ordinary user." >&2
  exit 1
fi

REPO_ROOT=$(cd "$BATS_TEST_DIRNAME/../../.." && pwd)
export REPO_ROOT
FIXTURES="$BATS_TEST_DIRNAME/fixtures"
export FIXTURES

# Where cargo puts what it builds, as a whole path. The package's check()
# (packaging/nova/PKGBUILD) exports CARGO_TARGET_DIR=target, which cargo
# reads from the folder it runs in, and a test that runs a program built
# there from another folder, or links to one (a link's target is read from
# the link's own folder), would find nothing: launch-browser.bats' link to
# nova-launch did so in the rc.18 build. Read from the folder bats runs in,
# as cargo would there.
if [[ -n ${CARGO_TARGET_DIR:-} && $CARGO_TARGET_DIR != /* ]]; then
  CARGO_TARGET_DIR=$PWD/$CARGO_TARGET_DIR
  export CARGO_TARGET_DIR
fi

# A session exports these with the real home's folders: a test that gives a
# tool a scratch HOME would still have it read and write the real ones.
unset XDG_STATE_HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME

# Nor who ran the suite through sudo or pkexec, which nova-update-system takes
# for the account it works for. A test that means one sets it.
unset SUDO_UID SUDO_GID SUDO_USER SUDO_COMMAND PKEXEC_UID

# No test reaches the desktop it runs on. A command a test forgot to stub
# would otherwise act on it: one test's "VS Code is waiting for you" was a
# real notification at every run of the suite. The session's bus is one that
# is not there, and the scratch has the runtime directory, where the shell's
# and Hyprland's sockets would be.
export DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent/nova-test-session-bus
unset WAYLAND_DISPLAY DISPLAY HYPRLAND_INSTANCE_SIGNATURE

# The tree as `make install` lays it out, under <root>, for the tests that
# read it whole (from setup_file): the Rust programs as stand-ins, a line of
# sh each, and without the cursor, which needs xcursorgen.
install_tree() { # root
  local target=$BATS_FILE_TMPDIR/target name targets
  mkdir -p "$target/release"
  for name in $(grep -ohE 'target\)/release/[A-Za-z0-9_.-]+' "$REPO_ROOT"/Makefile "$REPO_ROOT"/*/install.mk "$REPO_ROOT"/*/*/install.mk | sed 's|.*/||' | sort -u); do
    printf '#!/bin/sh\n' >"$target/release/$name"
    chmod +x "$target/release/$name"
  done
  targets=$(make -s -C "$REPO_ROOT" --eval='print-%: ; @echo $($*)' print-INSTALL_TARGETS)
  # shellcheck disable=SC2046 # the targets, a word each
  make -s -C "$REPO_ROOT" DESTDIR="$1" CARGO_TARGET_DIR="$target" $(tr ' ' '\n' <<<"$targets" | grep -vxE 'install-cursor(-tools)?') >/dev/null
}

# Every test gets its own scratch directory, removed afterwards, with its own
# runtime directory in it.
setup_scratch() {
  SCRATCH=$(mktemp -d "${BATS_TMPDIR:-/tmp}/nova-test.XXXXXX")
  export SCRATCH
  mkdir -m 700 "$SCRATCH/xdg-runtime"
  export XDG_RUNTIME_DIR="$SCRATCH/xdg-runtime"
}

# A bare `! cmd` fails a bats test only as its last line; this fails it
# anywhere.
fails() { if "$@"; then return 1; fi; }

# A test that needs what this computer lacks (a tool, a program built from
# Nova's Rust, a locale) is skipped, saying so: `command -v socat >/dev/null
# || needs socat`. Under NOVA_STRICT_TESTS, which CI sets, it fails instead:
# CI installs what each such test needs (ci/image/packages), and a skip
# there would pass what never ran. A test CI may skip (it has no user
# namespaces in its container) calls bats' own skip. Exits as skip does, so
# it ends the test from a function called in an if as well; but in a $( ), a
# ( ) or a part of a pipeline it would end that alone, and the test would go
# on as though it had run, so there it fails the test: it signals the test's
# own shell, which fails it once that part has ended (an exit 1 alone went
# by in `local x=$(f)` and `f | grep`, whose status is not f's).
needs() { # what
  if ((BASHPID != $$)); then
    echo "needs $1, asked in a \$( ), a ( ) or a pipeline, where a skip ends that alone and not the test" >&2
    kill -USR1 $$
    exit 1
  fi
  if [[ -n ${NOVA_STRICT_TESTS:-} ]]; then
    echo "needs $1, which CI has: under NOVA_STRICT_TESTS a test fails rather than skips" >&2
    exit 1
  fi
  skip "needs $1"
}

# needs' signal from a $( ), a ( ) or a pipeline: the test fails.
trap 'echo "a needs in a \$( ), a ( ) or a pipeline ended the test (test_helper.bash)" >&2; exit 1' USR1

# Whether the process <pid> runs: there, and not a zombie. kill -0 finds a
# zombie too, and where the first process reaps nothing (a container's
# without --init) an orphan that ended stays one.
running() { # pid
  local stat
  stat=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
  stat=${stat##*) }
  [[ ${stat%% *} != Z ]]
}

# Each gpg home a test made ($SCRATCH/gnupg, gnupg-other) has its agent
# stopped, and the folder gpg made for its sockets in the runtime directory
# goes with it.
teardown_scratch() {
  local home
  for home in "${SCRATCH:-}"/gnupg*/; do
    [[ -d $home ]] || continue
    gpgconf --homedir "${home%/}" --kill all 2>/dev/null || true
    gpgconf --homedir "${home%/}" --remove-socketdir 2>/dev/null || true
  done
  [[ -n ${SCRATCH:-} && -d $SCRATCH ]] && rm -rf -- "$SCRATCH"
  return 0
}

# A signing key of the test's own, standing in for Nova's: TEST_KEY is its
# public half, armored as nova-keyring ships it.
test_key() {
  export GNUPGHOME="$SCRATCH/gnupg" TEST_KEY="$SCRATCH/test-key.asc"
  mkdir -m 700 "$GNUPGHOME"
  gpg --batch --quiet --passphrase '' --quick-gen-key 'Nova test <test@example.org>' ed25519 sign never 2>/dev/null
  gpg --batch --armor --export >"$TEST_KEY"
}

# Create a file with its parent directories: write_file <path> [content]
write_file() {
  mkdir -p -- "$(dirname -- "$1")"
  printf '%s' "${2:-}" >"$1"
}

# A path that is a Unix socket nothing listens on, as a program's leftover one
# is: socat binds it and is stopped, with the file left in place
# (unlink-close=0). It goes with the scratch folder.
bind_socket() { # path
  local pid i
  socat -u /dev/null "UNIX-LISTEN:$1,unlink-close=0" >/dev/null 2>&1 3>&- &
  pid=$!
  for i in {1..100}; do
    [[ -S $1 ]] && break
    sleep 0.02
  done
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  [[ -S $1 ]]
}
