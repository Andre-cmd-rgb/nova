# Shared bats helpers for every unit test. Load with `load ../test_helper`.

# Never as root. The programs Nova runs as root drop their NOVA_ test seams
# when they run so (tests/unit/tools/installed-tree.bats), and the tests of
# them would then act on this computer: the undervolt's offset, logind's and
# sleep's settings, /etc/pam.d.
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

# Nor who ran the suite through sudo (CI's `sudo -u builder make test`, which
# sets SUDO_UID=0) or pkexec: nova-update-apply takes either for the account
# that handed it a package, and a run of root's own has neither. A test that
# means one sets it.
unset SUDO_UID SUDO_GID SUDO_USER SUDO_COMMAND PKEXEC_UID

# No test reaches the desktop it runs on. A command a test forgot to stub
# would otherwise act on it: one test's "VS Code is waiting for you" was a
# real notification at every run of the suite. The session's bus is one that
# is not there, and the scratch has the runtime directory, where the shell's
# and Hyprland's sockets would be.
export DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent/nova-test-session-bus
unset WAYLAND_DISPLAY DISPLAY HYPRLAND_INSTANCE_SIGNATURE

# Nor the hardware profiles its owner made (/etc/nova/hardware): nova-hw-detect
# reads none unless a test gives it some.
export NOVA_HARDWARE_LOCAL=/nonexistent/nova-test-hardware

# The tree as `make install` lays it out, under <root>, for the tests that
# read it whole (from setup_file): the Rust programs as stand-ins, a line of
# sh each; the cursor, which needs xcursorgen, and the ad blocker, which
# needs its rules made by its Rust, left out.
install_tree() { # root
  local target=$BATS_FILE_TMPDIR/target name targets
  mkdir -p "$target/release"
  for name in $(grep -ohE 'target\)/release/[A-Za-z0-9_.-]+' "$REPO_ROOT"/Makefile "$REPO_ROOT"/*/install.mk "$REPO_ROOT"/*/*/install.mk | sed 's|.*/||' | sort -u); do
    printf '#!/bin/sh\n' >"$target/release/$name"
  done
  targets=$(make -s -C "$REPO_ROOT" --eval='print-%: ; @echo $($*)' print-INSTALL_TARGETS)
  # shellcheck disable=SC2046 # the targets, a word each
  make -s -C "$REPO_ROOT" DESTDIR="$1" CARGO_TARGET_DIR="$target" $(tr ' ' '\n' <<<"$targets" | grep -vxE 'install-cursor(-tools)?|install-adblock') >/dev/null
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
# CI installs what each such test needs, and a skip there would pass what
# never ran. STRICT_TESTS in tests/unit/tools/workflows.bats lists each file
# that calls this with the packages CI installs for it. A test CI may skip
# (it has no Google Chrome, and no user namespaces in its container) calls
# bats' own skip, its line listed with why in tests/unit/allowed-skips.txt. Exits as skip does,
# so it ends the test from a function called in an if as well; but in a
# $( ), a ( ) or a part of a pipeline it would end that alone, and the test
# would go on as though it had run, so there it fails the test: it signals
# the test's own shell, which fails it once that part has ended (an exit 1
# alone went by in `local x=$(f)` and `f | grep`, whose status is not f's).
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
# public half, armored as nova-keyring ships it, and test_sign <file> writes
# <file>.sig with it.
test_key() {
  export GNUPGHOME="$SCRATCH/gnupg" TEST_KEY="$SCRATCH/test-key.asc"
  mkdir -m 700 "$GNUPGHOME"
  gpg --batch --quiet --passphrase '' --quick-gen-key 'Nova test <test@example.org>' ed25519 sign never 2>/dev/null
  gpg --batch --armor --export >"$TEST_KEY"
}

test_sign() { gpg --batch --quiet --yes --detach-sign --output "$1.sig" -- "$1"; }

# Create a file with its parent directories: write_file <path> [content]
write_file() {
  mkdir -p -- "$(dirname -- "$1")"
  printf '%s' "${2:-}" >"$1"
}

# A kernel image as far as its build line goes, the line `file` and Nova read
# from a bzImage: "HdrS" at 0x202 in its setup header, and at 0x20E where the
# line is, counted from 0x200 (here 0x200 on, so at 0x400), ending in a NUL.
bzimage() { # path build-line
  mkdir -p -- "$(dirname -- "$1")"
  {
    head -c $((0x202)) /dev/zero
    printf 'HdrS'
    head -c $((0x20E - 0x206)) /dev/zero
    printf '\x00\x02'
    head -c $((0x400 - 0x210)) /dev/zero
    printf '%s\0' "$2"
    head -c 64 /dev/zero
  } >"$1"
}

# A scripted gum on PATH, for the setup screens: each prompt answers with the
# next of the replies given, "!1" being Esc and "!130" Ctrl+C, and a reply's
# \n separating the lines of a multiple choice. `gum style` prints its text to
# stderr. Each call is logged to $GUM_LOG, one line each.
stub_gum() { # reply...
  mkdir -p "$SCRATCH/gum-bin"
  printf '%s\n' "$@" >"$SCRATCH/gum-replies"
  : >"$SCRATCH/gum-log"
  cat >"$SCRATCH/gum-bin/gum" <<'GUM'
#!/bin/bash
printf '%s\n' "$*" >>"$GUM_LOG"
case $1 in
  style)
    shift
    while [[ ${1:-} == --* ]]; do shift 2; done
    printf '%s\n' "$@" >&2
    exit 0
    ;;
  filter) cat >"$GUM_LOG.filter" ;;
esac
if [[ ! -s $GUM_REPLIES ]]; then
  echo "gum stub: no reply left for: $*" >&2
  exit 99
fi
reply=$(head -n 1 "$GUM_REPLIES")
sed -i 1d "$GUM_REPLIES"
case $reply in
  '!'*) exit "${reply#!}" ;;
  *) [[ $1 == confirm ]] || printf '%b\n' "$reply" ;;
esac
GUM
  chmod +x "$SCRATCH/gum-bin/gum"
  export GUM_REPLIES="$SCRATCH/gum-replies" GUM_LOG="$SCRATCH/gum-log" PATH="$SCRATCH/gum-bin:$PATH"
}

# The screens a test saved, without their colours, to grep as they read.
uncolour() { sed -i $'s/\e\\[[0-9;]*m//g' "$@"; }

# What a screen said, on one line and without its colours: the setup's text
# wraps to its column (installer/ui.bash), each line in the colour, so a
# message is matched with its lines joined and its runs of spaces made one.
said() { sed $'s/\e\\[[0-9;]*m//g' <<<"$1" | tr -s ' \n' '  '; }

# The replies stub_gum has not given yet.
gum_replies_left() { wc -l <"$GUM_REPLIES"; }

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

# A write lease on <file>, held by a process of the test's own that never
# gives it up when asked (it ignores SIGIO), as a program of an account's
# could hold one on its own file: whoever else opens the file then waits
# for the kernel's lease-break-time, 45 s, unless it opens it without
# waiting (O_NONBLOCK), which fails at once. Its PID is LEASE_PID, which the
# test kills.
hold_lease() { # file
  local ready=$BATS_TEST_TMPDIR/lease-ready i
  rm -f -- "$ready"
  # 1024 is F_SETLEASE, 1 F_WRLCK.
  perl -e '$SIG{IO} = "IGNORE"; open(my $fh, "<", $ARGV[0]) or die "open: $!\n";
    fcntl($fh, 1024, 1) or die "F_SETLEASE: $!\n"; open(my $r, ">", $ARGV[1]) or die; close($r); sleep 300' \
    "$1" "$ready" 3>&- &
  LEASE_PID=$!
  for ((i = 0; i < 100; i++)); do
    [[ -e $ready ]] && return 0
    sleep 0.05
  done
  return 1
}

# The lines of the step named <name> in job <job> of .github/workflows/<file>.
workflow_step() { # file job name
  awk -v job="$2" -v name="$3" '
    function flush() { if (found) printf "%s", lines; lines = ""; found = 0 }
    /^jobs:/ { injobs = 1; next }
    injobs && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { flush(); injob = ($1 == job ":"); next }
    !injob { next }
    /^      - / { flush() }
    { lines = lines $0 "\n" }
    /^      (- |  )name: / { n = $0; sub(/^ *(- )?name: */, "", n); if (n == name) found = 1 }
    END { flush() }' "$REPO_ROOT/.github/workflows/$1"
}

# That step's run: script, as GitHub hands it to bash, written to
# $SCRATCH/step.sh; what it reads from expressions comes through env:
# (workflows.bats), which a test sets. Fails when the step has none.
take_step() { # file job name
  workflow_step "$@" | awk '
    /^        run: \|/ { inside = 1; next }
    inside && (/^          / || /^[[:space:]]*$/) { sub(/^          /, ""); print; next }
    inside { exit }' >"$SCRATCH/step.sh"
  [ -s "$SCRATCH/step.sh" ]
}

# A user manager is started only where nothing of a real session answers:
# no system bus, logind or user manager, as inside bin/seal, where
# nova-verify runs the tests. On 12-04 one started beside a real session
# loaded the installed units, and the session guard among them ended that
# session. (The session's bus is this file's, one that is not there.) Used
# by doctor-units.bats and session/batch-move.bats.
alone() {
  [[ ! -e /run/dbus/system_bus_socket && ! -e /var/run/dbus/system_bus_socket ]] || return 1
  [[ -z ${DBUS_SYSTEM_BUS_ADDRESS:-} && ${DBUS_SESSION_BUS_ADDRESS:-} == *nonexistent* ]] || return 1
  ! timeout 5 busctl --system --no-pager status >/dev/null 2>&1 || return 1
  ! timeout 5 loginctl --no-pager list-sessions >/dev/null 2>&1 || return 1
  ! XDG_RUNTIME_DIR=/run/user/$(id -u) timeout 5 systemctl --user --no-pager is-system-running >/dev/null 2>&1 || return 1
}
