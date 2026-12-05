#!/usr/bin/env bats

# What runs as root or unattended: the polkit actions Nova ships, the helpers
# they run, the units, and every other way the tree starts a program as root
# (ROOT_WAYS). Each is checked as `make install` lays the tree out
# (install_tree: the Rust programs as stand-ins; the cursor, which needs
# xcursorgen, and the ad blocker, which needs its rules made, left out).

load ../test_helper

setup_file() {
  export ROOT=$BATS_FILE_TMPDIR/root
  install_tree "$ROOT"
}

# Each action of the installed policies, a line each: its id, its three
# defaults (any, inactive, active) and the helper pkexec runs for it.
actions() {
  awk '
    /<action[[:space:]]/ { match($0, /id="[^"]*"/); id = substr($0, RSTART + 4, RLENGTH - 5); any = inactive = active = path = "" }
    /<allow_any>/ { any = $0; gsub(/.*<allow_any>|<\/allow_any>.*/, "", any) }
    /<allow_inactive>/ { inactive = $0; gsub(/.*<allow_inactive>|<\/allow_inactive>.*/, "", inactive) }
    /<allow_active>/ { active = $0; gsub(/.*<allow_active>|<\/allow_active>.*/, "", active) }
    /org\.freedesktop\.policykit\.exec\.path/ { path = $0; gsub(/.*exec\.path">|<\/annotate>.*/, "", path) }
    /<\/action>/ { print id, any, inactive, active, (path == "" ? "-" : path) }
  ' "$ROOT"/usr/share/polkit-1/actions/org.nova.*.policy
}

@test "every policy in the tree is installed, and each has its actions" {
  local policy missing=()
  for policy in $(git -C "$REPO_ROOT" ls-files '*.policy'); do
    [[ -f $ROOT/usr/share/polkit-1/actions/${policy##*/} ]] || missing+=("$policy")
  done
  [ "${#missing[@]}" -eq 0 ] || { printf 'not installed: %s\n' "${missing[@]}"; false; }
  [ "$(actions | wc -l)" -ge "$(git -C "$REPO_ROOT" ls-files '*.policy' | wc -l)" ]
}

# polkit keeps an authorization (auth_*_keep) for the caller's whole session,
# any program in it, for five minutes. An action that keeps one is named here,
# with why that is safe; none does.
KEPT=()

@test "every action asks each time: none keeps an authorization for the session" {
  local id any inactive active path kept=()
  while read -r id any inactive active path; do
    [[ " $any $inactive $active " == *_keep\ * ]] || continue
    [[ " ${KEPT[*]} " == *" $id "* ]] || kept+=("$id: $any $inactive $active")
  done < <(actions)
  [ "${#kept[@]}" -eq 0 ] || { printf 'keeps an authorization: %s\n' "${kept[@]}"; false; }
}

@test "every action runs a helper that is installed where its policy says" {
  local id any inactive active path wrong=()
  while read -r id any inactive active path; do
    [[ $path == /usr/lib/nova/* && -f $ROOT$path && -x $ROOT$path ]] || wrong+=("$id: $path")
  done < <(actions)
  [ "${#wrong[@]}" -eq 0 ] || { printf 'no helper: %s\n' "${wrong[@]}"; false; }
}

# A oneshot unit has no start timeout unless it sets one: systemd waits for it
# for good. A helper that reads a file the user can replace (a pipe that never
# ends, in place of a theme's file) or waits on something that never answers
# would hold its job, and whatever waits for it, until the next boot. So each
# one Nova ships sets a timeout; the few that may run as long as they need are
# named here, with why.
UNBOUNDED=(
  # It keeps its own time, 75 asks cut off after two seconds each.
  nova-session-guard.service
  # It rebuilds the boot entries, which a kill would leave half-written, and
  # reads only root's files.
  nova-patch-ram.service
)

@test "every oneshot unit has a start timeout, or is named with why it needs none" {
  local unit name timeout found=0 wrong=()
  while IFS= read -r unit; do
    grep -qx 'Type=oneshot' "$unit" || continue
    found=$((found + 1))
    name=${unit##*/}
    timeout=$(sed -nE 's/^Timeout(Start)?Sec=//p' "$unit" | tail -n 1)
    if [[ -z $timeout ]]; then
      wrong+=("$name: no TimeoutStartSec=")
    elif [[ $timeout == infinity || $timeout == 0 ]] && [[ " ${UNBOUNDED[*]} " != *" $name "* ]]; then
      wrong+=("$name: TimeoutStartSec=$timeout, and not named here")
    fi
  done < <(find "$ROOT/usr/lib/systemd" -type f -name '*.service')
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  [ "$found" -ge 10 ]
}

# The ways the tree starts a program as root, each a kind of root_programs.
ROOT_WAYS=(polkit unit drop-in sleep udev pacman install pam)

# A unit's commands, a line each: the program, and the programs of Nova's a
# shell given as the program is told to run (ExecStart=/bin/sh -c '...').
unit_commands() { # files
  sed -nE 's/^Exec[A-Za-z]*=[-@:+!]*//p' "$@" | while IFS= read -r line; do
    echo "${line%% *}"
    case ${line%% *} in
      */sh | */bash) grep -oE '/usr/lib/nova/[A-Za-z0-9/_.-]+' <<<"$line" || true ;;
    esac
  done
}

# The programs the tree starts as root one way (ROOT_WAYS), a line each: a
# polkit action's helper, a system unit's command, one a drop-in adds to a
# unit (Nova's or another package's), a sleep hook, what a udev rule runs
# (RUN, PROGRAM, IMPORT{program}), a pacman hook's Exec, what the package's
# own install script runs around an upgrade, and a PAM stack's pam_exec,
# after its options.
root_programs_by() { # way
  local path
  case $1 in
    polkit) actions | awk '{ print $5 }' ;;
    unit) unit_commands "$ROOT"/usr/lib/systemd/system/*.service ;;
    drop-in) unit_commands "$ROOT"/usr/lib/systemd/system/*.d/*.conf ;;
    sleep) for path in "$ROOT"/usr/lib/systemd/system-sleep/*; do echo "${path#"$ROOT"}"; done ;;
    udev) grep -ohE '(RUN\+=|PROGRAM==?|IMPORT\{program\}==?)"[^" ]+' "$ROOT"/usr/lib/udev/rules.d/*.rules | sed 's/^[^"]*"//' ;;
    pacman) sed -nE 's/^Exec *= *([^ ]+).*/\1/p' "$ROOT"/usr/share/libalpm/hooks/*.hook ;;
    install) grep -v '^[[:space:]]*#' "$REPO_ROOT"/packaging/nova/*.install | grep -oE '/usr/lib/nova/[A-Za-z0-9/_.-]+' ;;
    pam)
      awk '!/^[[:space:]]*#/ {
        for (i = 1; i <= NF; i++) if ($i ~ /(^|\/)pam_exec\.so$/) {
          for (j = i + 1; j <= NF; j++) if ($j ~ /^\//) { print $j; break }
          break
        }
      }' "$ROOT"/etc/pam.d/* ;;
  esac
}

# Every program the tree runs as root, every way, and the programs of Nova's
# that a sleep hook among them runs.
root_programs() {
  local way path
  for way in "${ROOT_WAYS[@]}"; do root_programs_by "$way"; done | sort -u | while IFS= read -r path; do
    echo "$path"
    if [[ $path == /usr/lib/systemd/system-sleep/* && -f $ROOT$path ]]; then
      grep -ohE '/usr/lib/nova/[A-Za-z0-9/_.-]+' "$ROOT$path" || true
    fi
  done | sort -u
}

@test "each way the tree starts a program as root is read, and finds one" {
  local way empty=()
  for way in "${ROOT_WAYS[@]}"; do
    [[ -n $(root_programs_by "$way") ]] || empty+=("$way")
  done
  [ "${#empty[@]}" -eq 0 ] || { printf 'finds nothing: %s\n' "${empty[@]}"; false; }
  # The two a drop-in and PAM start, which a look at the units alone missed.
  root_programs | grep -qx /usr/lib/nova/nova-memory-reserve
  root_programs | grep -qx /usr/lib/nova/bin/nova-fingerprint-allowed
}

# mkinitcpio reads its install hooks as bash, as root, inside its own run:
# they are no programs, so they carry no guard, and need none while they name
# no NOVA_ variable and run nothing of Nova's.
@test "mkinitcpio's install hooks name no NOVA_ variable and run nothing of Nova's" {
  local path found=0
  for path in "$ROOT"/usr/lib/initcpio/install/*; do
    [[ -f $path ]] || continue
    found=$((found + 1))
    if grep -v '^[[:space:]]*#' "$path" | grep -nE 'NOVA_|/usr/lib/nova/'; then
      echo "${path#"$ROOT"} reads a seam or runs a program of Nova's as root"
      false
    fi
  done
  [ "$found" -ge 1 ]
}

# A NOVA_ variable in what runs as root is a test seam, set by a test that
# runs the program as an ordinary account, and is never read as root: each
# such program drops them all before anything reads one, with this line, and
# so for whatever it runs too. pkexec, systemd and udev empty the environment
# anyway; a root shell, sudo -E or a pacman run from one would not. The one
# whose NOVA_ variables are more than seams is named here, with why.
#
# This covers the bash programs. The Rust ones that run as root read their
# environment under systemd alone, which empties it: nova-memory-pressure's
# NOVA_PROC and NOVA_RUN are seams it still reads as root.
SEAMS_DROPPED="for seam in \$(compgen -e -X '!NOVA_*'); do unset \"\$seam\"; done"
OWN_VARIABLES=(
  # NOVA_POWER_LOCKED marks its own run again under its lock, and
  # NOVA_POWER_BOOST_EXPIRY the boost's end, a unit it starts as root. Its
  # seams have other names (SYS_PCI, IW, the files in /run) and are read as
  # root too: not dropped yet.
  /usr/lib/nova/bin/nova-power
)
# Settings given on purpose to a program that drops the seams, as path:name:
# it reads each into a variable of its own (name=${NOVA_...:-}) before it
# drops them, and nothing else of them.
KNOBS=(
  # nova-install gives NOVA_BOOT_CHECK=skip to pacstrap, whose hooks run it
  # as root before Limine is in; its header gives sudo NOVA_BOOT_CHECK=skip
  # pacman for an update that cannot wait for the fallback.
  /usr/lib/nova/bin/nova-boot-check:NOVA_BOOT_CHECK
  # nova usb's wizard hands its writer NOVA_USB_ALLOW_ANY through sudo, for
  # CI's stick test on a loop device; the writer checks the stick again.
  /usr/lib/nova/bin/nova-usb:NOVA_USB_ALLOW_ANY
)

# The line, as grep -n gives it, that reads <path>'s knob before the seams go.
knob_read() { # path
  local entry
  for entry in "${KNOBS[@]}"; do
    [[ ${entry%%:*} == "$1" ]] && printf '^[0-9]+:[a-z_]+=\\$\\{%s:-\\}$' "${entry#*:}" && return
  done
  printf '^$'
}

@test "every bash program run as root drops the NOVA_ test seams before anything reads one" {
  local path file first line checked=0 wrong=()
  while IFS= read -r path; do
    file=$ROOT$path
    [[ -f $file ]] && head -n 1 "$file" | grep -q bash || continue
    [[ " ${OWN_VARIABLES[*]} " != *" $path "* ]] || continue
    checked=$((checked + 1))
    # The first line that names a NOVA_ variable, comments and a knob's read
    # aside: the guard, under an EUID of 0, on that line or the one before.
    first=$(grep -nE '^[^#]*NOVA_' "$file" | grep -vE "$(knob_read "$path")" | head -n 1 | cut -d: -f1)
    if [[ -n $first && $(knob_read "$path") != '^$' ]] &&
      ! head -n "$((first - 1))" "$file" | grep -nE '' | grep -qE "$(knob_read "$path")"; then
      wrong+=("$path: does not read its knob before it drops the NOVA_ variables")
    fi
    line=''
    [[ -z $first ]] || line=$(sed -n "${first}p" "$file")
    if [[ $line != *"$SEAMS_DROPPED"* ]]; then
      wrong+=("$path: reads a NOVA_ variable before it drops them, or never drops them")
    elif [[ $line != *'if ((EUID == 0)); then'* && $(sed -n "$((first - 1))p" "$file") != *'if ((EUID == 0)); then'* ]]; then
      wrong+=("$path: drops them, but not only as root")
    fi
  done < <({ root_programs; self_elevated; } | sort -u)
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  [ "$checked" -ge 15 ]
}

# What else of the environment a program that drops the seams may read as a
# default (${NAME:-...}), with why: a seam under another name than NOVA_ would
# pass the guard (nova-hyprland-reload-guard's hyprctl was HYPRCTL).
ENVIRONMENT=(
  PKEXEC_UID           # pkexec's: the user who asked
  SUDO_UID             # sudo's: the user who asked (nova apps install, the installer)
  SYSTEMD_SLEEP_ACTION # systemd-sleep's, to its hooks: the sleep being done
  TERM                 # the terminal nova usb's portable writer draws in, checked against the live system's terminfo
  XDG_CACHE_HOME       # nova usb's wizard, as the account: where it keeps the ISO; its writer reads it nowhere
)

@test "a bash program run as root that drops the seams reads no seam under another name" {
  local path file name wrong=()
  while IFS= read -r path; do
    file=$ROOT$path
    [[ -f $file ]] && head -n 1 "$file" | grep -q bash || continue
    [[ " ${OWN_VARIABLES[*]} " != *" $path "* ]] || continue
    for name in $(grep -v '^[[:space:]]*#' "$file" | grep -oE '\$\{[A-Z_][A-Z0-9_]*:-' | sed -E 's/^\$\{//; s/:-$//' | sort -u); do
      [[ $name == NOVA_* || " ${ENVIRONMENT[*]} " == *" $name "* ]] || wrong+=("$path: \${$name:-...}")
    done
  done < <({ root_programs; self_elevated; } | sort -u)
  [ "${#wrong[@]}" -eq 0 ] || { printf 'a seam the guard does not drop: %s\n' "${wrong[@]}"; false; }
}

# The programs that run themselves as root through sudo or pkexec, for a half
# of theirs (nova usb's writer: sudo "$BASH" "$self" write <plan>).
self_elevated() {
  local file
  while IFS= read -r file; do
    head -n 1 "$file" | grep -q bash || continue
    if grep -v '^[[:space:]]*#' "$file" | grep -qE '(sudo|pkexec)[^#]*"\$self"'; then echo "${file#"$ROOT"}"; fi
  done < <(find "$ROOT/usr/bin" "$ROOT/usr/lib/nova" -type f -perm -u+x)
}

# A command that installs, mounts or runs a file as root: pacman's -U, a loop
# mount or losetup, a chroot or systemd-nspawn into one (nova usb runs the
# ISO's installer in a chroot). Text cannot see one run through a variable
# or a function of another name, nor a script read with source.
FILE_SINKS='(^|[[:space:];&|(])(pacman[[:space:]][^#]*-U\b|pacman[[:space:]][^#]*--upgrade|losetup|mount[[:space:]][^#]*\bloop\b|(arch-)?chroot[[:space:]]|systemd-nspawn)'
# The root programs with one, each with the test that shows it copies what an
# account hands it into a folder of root's own and checks that copy, never
# the account's file, which its owner could change until root reads it
# (nova-patch-apply's "a copy is checked, not its source"; the security
# sweep of 2026-12-04, B2 and B8): path|test file|test name. Each copies
# with dd's iflag=nofollow,nonblock (copy_file), which follows no link and
# waits for nothing: cp, even cp -RP, opens a FIFO swapped in after it looked
# and hangs root, and waits out a lease (the review of 2026-12-04, W2).
ROOT_COPIES=(
  "/usr/lib/nova/bin/nova-update-apply|tests/unit/cli/update-apply.bats|nothing of a package is read before root copies it: one swapped for a FIFO or a link meanwhile is refused at once"
  "/usr/lib/nova/bin/nova-usb|tests/unit/installer/usb.bats|the writer's ISO is a copy of root's own, checked there against the hash the wizard saw and Nova's signature"
)

@test "every root program that installs, mounts or runs a file checks a copy of root's own, as its test shows" {
  local path file entry tests name found=0 wrong=()
  while IFS= read -r path; do
    file=$ROOT$path
    [[ -f $file ]] && head -n 1 "$file" | grep -q bash || continue
    grep -v '^[[:space:]]*#' "$file" | grep -qE "$FILE_SINKS" || continue
    found=$((found + 1))
    if ! entry=$(printf '%s\n' "${ROOT_COPIES[@]}" | grep -m 1 -F "$path|"); then
      wrong+=("$path: installs, mounts or runs a file as root, and ROOT_COPIES names no test that it checks a copy of root's own")
      continue
    fi
    IFS='|' read -r _ tests name <<<"$entry"
    grep -qxF "@test \"$name\" {" "$REPO_ROOT/$tests" || wrong+=("$path: $tests has no test \"$name\"")
    grep -v '^[[:space:]]*#' "$file" | grep -qE '(^|[[:space:];&|(])dd[[:space:]][^#]*iflag=nofollow,nonblock' ||
      wrong+=("$path: copies nothing with dd's iflag=nofollow,nonblock, which follows no link and waits for nothing")
  done < <({ root_programs; self_elevated; } | sort -u)
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  # Both, and each entry still one of them.
  [ "$found" -ge 2 ]
  for entry in "${ROOT_COPIES[@]}"; do
    path=${entry%%|*}
    grep -v '^[[:space:]]*#' "$ROOT$path" | grep -qE "$FILE_SINKS" || wrong+=("$path is named in ROOT_COPIES, and has no such command")
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}
