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
ROOT_WAYS=(polkit unit drop-in sleep udev pacman install pam snapper)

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
# own install script runs around an upgrade, a PAM stack's pam_exec, after
# its options, and a plugin snapper runs at each snapshot.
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
    snapper) for path in "$ROOT"/usr/lib/snapper/plugins/*; do echo "${path#"$ROOT"}"; done ;;
  esac
}

# Every program the tree runs as root, every way, and the programs of Nova's
# that a sleep hook among them runs (not a folder of the PATH it sets).
root_programs() {
  local way path
  for way in "${ROOT_WAYS[@]}"; do root_programs_by "$way"; done | sort -u | while IFS= read -r path; do
    echo "$path"
    if [[ $path == /usr/lib/systemd/system-sleep/* && -f $ROOT$path ]]; then
      grep -ohE '/usr/lib/nova/[A-Za-z0-9/_.-]+:?' "$ROOT$path" | grep -v ':$' || true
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
# NOVA_PROC and NOVA_RUN are seams it still reads as root; the nova-sleep
# hook reads its seams only when not root, as the bash version did (its
# `Places`, which a Rust test holds to that).
SEAMS_DROPPED="for seam in \$(compgen -e -X '!NOVA_*'); do unset \"\$seam\"; done"
OWN_VARIABLES=(
  # NOVA_POWER_LOCKED marks its own run again under its lock, and
  # NOVA_POWER_BOOST_EXPIRY the boost's end, a unit it starts as root. Its
  # NOVA_ seams it reads only when not root; its other seams have other
  # names (SYS_PCI, the files in /run) and are read as root too, but none
  # names a program it runs.
  /usr/lib/nova/bin/nova-power
)
# The NOVA_ variables of its own each of those reads as root, as path:name.
OWN_NAMES=(
  /usr/lib/nova/bin/nova-power:NOVA_POWER_LOCKED
  /usr/lib/nova/bin/nova-power:NOVA_POWER_BOOST_EXPIRY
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
  done < <({ root_programs; elevated_programs; } | sort -u)
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  [ "$checked" -ge 15 ]
}

# sudo keeps the caller's PATH unless sudoers sets secure_path, which Arch's
# does not (Nova's drop-in does now; the recheck of 2026-12-05): a program
# the account put first on its PATH would run as root in place of dd, mount
# or pacman, and so would one that a root shell or sudo -E hands down. So
# each bash program run as root sets its own PATH, of root's folders alone
# (ROOT_PATHS), as its first command after the set line, whoever started
# it; pkexec and systemd hand down one of root's anyway. /usr/sbin is a link
# to /usr/bin on Arch, and where nova usb's writer runs elsewhere (CI's
# Ubuntu) it holds wipefs and sfdisk.
ROOT_PATHS=(/usr/lib/nova/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin /usr/bin)

@test "every bash program run as root sets root's own PATH as its first command" {
  local path file first checked=0 wrong=()
  while IFS= read -r path; do
    file=$ROOT$path
    [[ -f $file ]] && head -n 1 "$file" | grep -q bash || continue
    checked=$((checked + 1))
    first=$(code_of "$file" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' | grep -vE '^(set -[A-Za-z]+( -o [a-z]+)*( pipefail)?)?$' | head -n 1)
    if [[ ! $first =~ ^(\(\(EUID\ !=\ 0\)\)\ \|\|\ )?export\ PATH=([^[:space:]\;]+)$ ]] || [[ " ${ROOT_PATHS[*]} " != *" ${BASH_REMATCH[2]} "* ]]; then
      wrong+=("$path: its first command is not root's own PATH: $first")
    fi
  done < <({ root_programs; elevated_programs; } | sort -u)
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
  done < <({ root_programs; elevated_programs; } | sort -u)
  [ "${#wrong[@]}" -eq 0 ] || { printf 'a seam the guard does not drop: %s\n' "${wrong[@]}"; false; }
}

# The lines of <file>, comments aside, that read a NOVA_ variable other than
# those <own> matches (a regex) where root would read it: neither after
# "((EUID == 0)) ||" on the line nor inside "if ((EUID != 0)); then", as
# "<number>:<line>".
seams_read_as_root() { # file own
  awk -v own="${2:-^$}" '
    /^[[:space:]]*#/ { next }
    inside && $0 ~ ("^" indent "fi([[:space:];]|$)") { inside = 0; next }
    /^[[:space:]]*if \(\(EUID != 0\)\); then[[:space:]]*$/ { inside = 1; indent = $0; sub(/if.*/, "", indent); next }
    {
      line = $0
      gsub(own, "", line)
      if (!inside && line ~ /[$][{]?NOVA_[A-Z0-9_]/ && line !~ /^[[:space:]]*\(\(EUID == 0\)\) \|\| /) print NR ":" $0
    }' "$1"
}

# The variables whose value <file> runs as a program (variable_commands),
# a name a line, positional ones aside.
command_variables() { # file
  variable_commands "$1" | cut -d: -f2- |
    grep -oE "${C}(exec[[:space:]]+)?\"?\\\$\{?[A-Za-z_][A-Za-z0-9_]*(\[@\])?\}?\"?([[:space:];)]|\$)" |
    sed -E 's/.*\$\{?([A-Za-z_][A-Za-z0-9_]*).*/\1/' | sort -u
}

# A program in OWN_VARIABLES has no guard that drops the seams, and the two
# checks above pass it by. So it reads each NOVA_ variable but its own
# (OWN_NAMES) only when not root, as root_own takes a NOVA_ seam to be
# dropped; and the programs it runs from a variable it sets itself, from no
# variable of the environment's by its own name. nova-power ran the iw IW
# named, which root read too (sec-root-2's follow-up): NOVA_IW now, read
# only when not root.
@test "a program with NOVA_ variables of its own reads its seams only when not root, and runs no program the environment names" {
  local path file own name wrong=()
  for path in "${OWN_VARIABLES[@]}"; do
    file=$ROOT$path
    [ -f "$file" ]
    own=$(printf '%s\n' "${OWN_NAMES[@]}" | sed -n "s|^$path:||p" | paste -sd'|')
    [ -n "$own" ] || wrong+=("$path: no variables of its own in OWN_NAMES")
    while IFS= read -r name; do wrong+=("$path:$name"); done < <(seams_read_as_root "$file" "[\$][{]?($own)([^A-Z0-9_]|\$)")
    for name in $(command_variables "$file"); do
      if grep -v '^[[:space:]]*#' "$file" | grep -qE "\\\$\{$name:?[-=+?]"; then wrong+=("$path: runs \$$name, which the environment names"); fi
      if ! code_lines "$file" | grep -qE "(^|[^A-Za-z0-9_\$-])$name(\[[^]]*\])?\+?=|(^|[^A-Za-z0-9_])for[[:space:]]+$name[[:space:]]+in([[:space:]]|\$)|(^|[^A-Za-z0-9_])(read|mapfile|readarray)[[:space:]]([^;&|]*[[:space:]])?$name([[:space:];]|\$)"; then
        wrong+=("$path: runs \$$name, which it never sets")
      fi
    done
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}

# --- What installs, mounts, unpacks or runs a file as root ---
#
# A root program that installs, mounts, unpacks or runs a file must never
# take one where an account can change it until root reads it (the security
# sweep of 2026-12-04, B2 and B8). These checks find every program that runs
# as root (root_set), every line of theirs that does one of those (SINKS),
# and hold a registry of each program with such a line: a key made of those
# lines and of what sets the variables they read (sink_key), and why each
# runs only a file of root's own (the review of 2026-12-04, W3).
# Text cannot see a command run from a variable of another name than its
# own, a function handed the command as a word, or eval of a string built
# elsewhere: those are for review.

# A file's lines as the shell reads its commands, a line for each: comments
# gone, every quoted string with a space in it (a message, not a word of a
# command) emptied, across lines too, though not a $( ) in one, which is
# code; and a here-document's lines emptied.
code_lines() { # file
  awk '
    function flushq(closing) { out = out (q ~ /[[:space:]]/ ? "" : q) closing; q = "" }
    BEGIN { state = 0; sp = 0; here = "" }
    {
      line = $0
      if (here != "") {
        if (line ~ ("^\t*" here "$")) here = ""
        print ""; next
      }
      if (state == 0 && sp == 0 && line ~ /^[[:space:]]*#/) { print ""; next }
      out = ""; n = length(line); i = 1
      while (i <= n) {
        c = substr(line, i, 1)
        if (state == 0) {
          if (c == "\\") { out = out substr(line, i, 2); i += 2; continue }
          if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[[:space:];&|(]/)) break
          if (c == "\"") { state = 1; out = out "\""; q = ""; i++; continue }
          if (c == "\047") { state = 2; out = out "\047"; q = ""; i++; continue }
          if (sp > 0 && c == "(") depth[sp]++
          if (sp > 0 && c == ")" && --depth[sp] == 0) { sp--; out = out ")"; state = 1; i++; continue }
          out = out c; i++; continue
        }
        if (state == 1) {
          if (c == "\\") { q = q substr(line, i, 2); i += 2; continue }
          if (c == "\"") { flushq("\""); state = 0; i++; continue }
          if (c == "$" && substr(line, i + 1, 1) == "(" && substr(line, i + 2, 1) != "(") {
            flushq(""); out = out "$("; depth[++sp] = 1; state = 0; i += 2; continue
          }
          q = q c; i++; continue
        }
        if (c == "\047") { flushq("\047"); state = 0; i++; continue }
        q = q c; i++
      }
      if (state != 0) q = q "\n"
      if (state == 0 && match(out, /<<-?[[:space:]]*["\047]?[A-Za-z_][A-Za-z0-9_]*/) && substr(out, RSTART, 3) != "<<<") {
        here = substr(out, RSTART, RLENGTH); sub(/^<<-?[[:space:]]*["\047]?/, "", here)
      }
      print out
    }' "$1"
}

# Those lines, with a for loop's list of words emptied too: what the checks
# below read for commands.
code_of() { # file
  code_lines "$1" | sed -E 's/^([[:space:]]*)for[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]+in[[:space:]][^;]*;[[:space:]]*do([[:space:]]|$)/\1do\2/'
}

# A command that installs, mounts, unpacks or runs a file, at a word's start
# (W): pacman's or pacstrap's -U, by any name ("$PACMAN", "${PACMAN[@]}"); a
# mount (a file is loop-mounted by mount alone), losetup, kpartx, a chroot or
# a container of one, systemd-dissect, unsquashfs, unzip, guestmount; tar's,
# bsdtar's or cpio's extract; a kernel module or a kernel by its file
# (insmod, kexec); an image or a root given to a unit or to systemd-run; a
# shell or another interpreter (INTERPRETERS) or eval given a word from a
# variable, "$BASH" too, or its code through a redirection or a pipe
# (bash <"$f", ... | sh); awk's or sed's script from a variable (-f); source
# or . of a variable, a process substitution or /dev/stdin at a command's
# start (C; jq's --arg source "$x" is no command); a key or a certificate
# trusted from a file (pacman-key --add or --import, trust anchor); install
# at a command's start, unless it only makes folders (-d); sysctl's -p or
# --load; systemctl link, and enable of a unit by its path; and a Flatpak
# bundle, a .flatpakref or a remote's key from a file (--bundle, --from,
# --gpg-import). A program a variable names is variable_commands' (the
# recheck of 2026-12-05, m12, had these pass).
W='(^|[^A-Za-z0-9_.-])'
E='([[:space:]]|$)'
C='(^|[;&|({!]|\$\(|(^|[^A-Za-z0-9_.-])(then|do|else|exec|sudo|env|if|while|until|time)[[:space:]])[[:space:]]*'
INTERPRETERS='(bash|sh|dash|zsh|ksh|mksh|python[0-9.]*|perl|ruby|node|nodejs|lua[0-9.]*|luajit|php|tclsh)'
SINK_FORMS=(
  "${W}\"?\\\$?\\{?[A-Za-z_]*([Pp][Aa][Cc][Mm][Aa][Nn]|[Pp][Aa][Cc][Ss][Tt][Rr][Aa][Pp])[A-Za-z_]*(\\[@\\])?\\}?\"?[[:space:]]+([^;&|]*[[:space:]])?(-[A-Za-z]*U[A-Za-z]*|--upgrade)${E}"
  "${W}(mount|losetup|kpartx|chroot|arch-chroot|systemd-nspawn|systemd-dissect|unsquashfs|unzip|guestmount|insmod|kexec)${E}"
  "${W}(bsdtar|tar)[[:space:]]+([^;&|]*[[:space:]])?(-[A-Za-z]*x[A-Za-z]*|x[A-Za-z]*|--extract|--get)${E}"
  "${W}(bsdcpio|cpio)[[:space:]]+([^;&|]*[[:space:]])?(-[A-Za-z]*i[A-Za-z]*|--extract)${E}"
  "(RootImage|MountImages|ExtensionImages|RootDirectory|ExtensionDirectories)="
  "${W}(${INTERPRETERS}|eval)[[:space:]]+(-[A-Za-z]+[[:space:]]+)*\"?\\\$"
  "${W}${INTERPRETERS}([[:space:]]+-[A-Za-z]+)*[[:space:]]*<"
  "(^|[^|])\\|[[:space:]]+(exec[[:space:]]+)?([^;&|[:space:]]*/)?${INTERPRETERS}([[:space:]]+-[A-Za-z]+)*[[:space:]]*(\$|[;&|)])"
  "\"?\\\$\\{?BASH\\}?\"?[[:space:]]+(-[A-Za-z]+[[:space:]]+)*(\"?\\\$|<)"
  "${W}(awk|gawk|mawk|sed)[[:space:]]+([^;&|]*[[:space:]])?(-[A-Za-z]*f|--file)(=|[[:space:]]+)?\"?\\\$"
  "${C}(source|\\.)[[:space:]]+(\"?\\\$|<\\(|/dev/(stdin|fd/)|/proc/)"
  "${W}pacman-key[[:space:]]+([^;&|]*[[:space:]])?(-a|--add|--import)${E}"
  "${W}trust[[:space:]]+([^;&|]*[[:space:]])?anchor${E}"
  "${C}install([[:space:]]+([^-;&|[:space:]][^;&|[:space:]]*|-[A-Za-ce-z0-9]+|--[a-ce-z][A-Za-z-]*(=[^;&|[:space:]]*)?|--))+[[:space:]]*(\$|[;&|)])"
  "${W}sysctl[[:space:]]+([^;&|]*[[:space:]])?(-[A-Za-z]*[pf][A-Za-z]*|--load)(=|[[:space:]]|\$)"
  "${W}systemctl[[:space:]]+([^;&|]*[[:space:]])?(link${E}|enable[[:space:]]+([^;&|]*[[:space:]])?\"?/)"
  "${W}flatpak[[:space:]]+([^;&|]*[[:space:]])?(--bundle|--from|--gpg-import)(=|[[:space:]]|\$)"
)
SINKS=$(IFS='|'; echo "${SINK_FORMS[*]}")

# Whether every value <file> gives <name> is root's own, so that what it
# names as a command is: true or false; a path under /usr or /bin; the
# program's own folder or the program itself (BASH_SOURCE, $0); another
# variable of the same kind, a path after it or not; a NOVA_ test seam,
# which a root program drops (the guard above), with such a default; or an
# array whose first word is one of those, or a command by its name, which
# root finds in its own PATH (below). A name that a loop or a read sets, or
# that nothing sets, is not. Reads the file's code_lines from CODE.
root_own() { # file name [depth]
  local file=$1 name=$2 depth=${3:-0} value found=0
  ((depth < 5)) && [[ $name =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 1
  ! grep -qE "(^|[^A-Za-z0-9_])for[[:space:]]+$name[[:space:]]+in([[:space:]]|\$)|(^|[^A-Za-z0-9_])(read|mapfile|readarray|printf[[:space:]]+-v)[[:space:]]([^;&|]*[[:space:]])?$name([[:space:];]|\$)" <<<"$CODE" || return 1
  while IFS= read -r value; do
    found=1
    value=${value//\"/}
    case $value in
      '$(cd -- $(dirname -- ${BASH_SOURCE[0]}) && pwd)'* | '${BASH_SOURCE[0]%/*}'* | '${0%/*}'* | '$(realpath -e -- ${BASH_SOURCE[0]})'*) continue ;;
    esac
    value=${value%%[[:space:];]*}
    if [[ $value =~ ^\$\{NOVA_[A-Z0-9_]+:-(.*)\}$ ]]; then value=${BASH_REMATCH[1]}; fi
    if [[ $value == '('* ]]; then
      value=${value#(}
      value=${value%)}
      [[ ! $value =~ ^[a-z][a-z0-9_.+-]*$ ]] || continue
    fi
    case $value in
      '' | "''" | true | false) continue ;;
      /usr/* | /bin/*) [[ $value == *'$'* ]] || continue ;;
    esac
    if [[ $value =~ ^\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?(/[^\$]*)?$ ]] && root_own "$file" "${BASH_REMATCH[1]}" $((depth + 1)); then continue; fi
    return 1
  done < <(grep -E "(^|[^A-Za-z0-9_\$-])$name(\\[[^]]*\\])?\\+?=" <<<"$CODE" | sed -E "s/^(.*[^A-Za-z0-9_\$-])?$name(\\[[^]]*\\])?\\+?=//")
  ((found))
}

# The lines of <file> that run a program a variable names, whose first word
# is a variable ("$x" ..., "${x[@]}" ..., exec "$1" ...), unless that is $0,
# the program itself, or a variable all of whose values are root's own
# (root_own), as "<number>:<line>". Each line is read as code_of has it, one
# continued with \ or within [[ ]] as one line, with what holds no command
# taken out ([[ ]], (( )), an array's words, a redirection to or from a
# variable's file).
variable_commands() { # file
  local file=$1 line n text name bad CODE
  CODE=$(code_lines "$file")
  while IFS= read -r line; do
    n=${line%%:*} text=${line#*:} bad=0
    while IFS= read -r name; do
      [[ $name != 0 ]] || continue
      root_own "$file" "$name" || bad=1
    done < <(grep -oE "${C}(exec[[:space:]]+)?\"?\\\$(\\{?[A-Za-z_][A-Za-z0-9_]*(\\[@\\])?\\}?|[0-9@*]|\\{[0-9@*]\\})\"?([[:space:];)]|\$)" <<<"$text" |
      sed -E 's/.*\$\{?([A-Za-z_][A-Za-z0-9_]*|[0-9@*]).*/\1/')
    ((bad == 0)) || echo "$n:$(code_of "$file" | sed -n "${n}p")"
  done < <(code_of "$file" | awk '
    {
      if (pending != "") { text = pending " " $0 } else { text = $0; first = NR }
      probe = text
      opened = gsub(/\[\[/, "", probe); probe = text; closed = gsub(/\]\]/, "", probe)
      if (text ~ /\\$/ || opened > closed) { pending = text; sub(/\\$/, "", pending); next }
      pending = ""
      while (match(text, /\[\[([^]]|\][^]])*\]\]/)) text = substr(text, 1, RSTART - 1) substr(text, RSTART + RLENGTH)
      while (match(text, /\(\(([^)]|\)[^)])*\)\)/)) text = substr(text, 1, RSTART - 1) substr(text, RSTART + RLENGTH)
      gsub(/[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=\([^)]*\)/, "", text)
      gsub(/[0-9]*[<>]+&?[[:space:]]*"?\$\{?[A-Za-z0-9_@]+\}?"?/, "", text)
      print first ":" text
    }')
}

# What of <file> installs, mounts, unpacks or runs a file: its lines of the
# SINKS forms, and those that run a program a variable names
# (variable_commands), as code_of has them, in order.
runs_of() { # file
  { code_of "$1" | grep -nE "$SINKS"; variable_commands "$1"; } | sort -t: -k1,1n -u | cut -d: -f2-
}

# What the registry's key of <file> is made of, sorted: each line of its
# code that installs, mounts, unpacks or runs a file (runs_of, "runs: "), and each
# that sets a variable one of those reads ("sets: ", as name=, name+=,
# name[...]=, for name in, or read, mapfile or readarray into name), as
# code_lines has them, their spaces evened out. A line moved keeps the key,
# and one edited, added or gone changes it: the count it replaced let
# `. "$conf"` become `. "$HOME/.config/nova/power.conf"` in a root program
# unread (the recheck of 2026-12-05, m10).
sink_lines() { # file
  local code runs name
  code=$(code_lines "$1")
  runs=$(runs_of "$1")
  [[ -n $runs ]] || return 0
  {
    sed 's/^/runs: /' <<<"$runs"
    for name in $(grep -oE '\$\{?[A-Za-z_][A-Za-z0-9_]*' <<<"$runs" | sed -E 's/^\$\{?//' | sort -u); do
      grep -nE "(^|[^A-Za-z0-9_\$-])$name(\[[^]]*\])?\+?=|(^|[^A-Za-z0-9_])for[[:space:]]+$name[[:space:]]+in([[:space:]]|\$)|(^|[^A-Za-z0-9_])(read|mapfile|readarray)[[:space:]]([^;&|]*[[:space:]])?$name([[:space:];]|\$)" <<<"$code" || true
    done | sort -t: -k1,1n -u | sed -E 's/^[0-9]+:/sets: /'
  } | sed -E 's/^(runs|sets): [[:space:]]*/\1: /; s/[[:space:]]+$//; s/[[:space:]]+/ /g' | LC_ALL=C sort
}

# The registry's key of <file>: the first 12 hex digits of the SHA-256 of
# its sink_lines.
sink_key() { # file
  sink_lines "$1" | sha256sum | cut -c1-12
}

# What a line runs through sudo, pkexec, run0 or doas: the first word after
# them that is none of their options (and its argument), env, a NAME=value,
# or a shell; nothing for one that only asks for the password (sudo -v).
elevated_word() { # line
  local -a words
  local i=0
  read -ra words <<<"$(sed -E "s/.*${W}(sudo|pkexec|run0|doas)[[:space:]]+//" <<<"$1")"
  while ((i < ${#words[@]})); do
    case ${words[i]} in
      -u | -g | -C | -D | -h | -p | -r | -t | -T | -U | --user | --group | --chdir | --prompt) i=$((i + 2)); continue ;;
      -* | env | [A-Za-z_]*=*) ;;
      '"$BASH"' | '$BASH' | '"${BASH}"' | bash | sh | */bin/bash | */bin/sh) ;;
      *) printf '%s\n' "${words[i]//\"/}"; return ;;
    esac
    i=$((i + 1))
  done
}

# The calls through sudo, pkexec, run0 or doas in one program of Nova's, at
# <path> in the tree, as "<what runs as root> <line>": the program itself
# ($0, $self, ${BASH_SOURCE[0]}, or a variable set to its own path),
# another of Nova's (by its path, or a variable whose first assignment ends
# in one), "system:<name>" for a command of the system's, "-" for a call
# that runs nothing (sudo -v), or "?" where the text does not say.
elevations_in() { # file path
  local file=$1 path=$2 n line word name value target
  while IFS=: read -r n line; do
    word=$(elevated_word "$line")
    case $word in
      '') target=- ;;
      '$0' | '$self' | '${BASH_SOURCE[0]}' | '${BASH_SOURCE}') target=$path ;;
      '$'*)
        name=${word#\$}; name=${name#\{}; name=${name%\}}
        value=$(code_of "$file" | grep -m 1 -E "^[[:space:]]*(local |readonly |declare -[a-z]+ )?$name=" || true)
        value=$(grep -oE '/nova-[A-Za-z0-9_.-]+' <<<"$value" | tail -n 1 || true)
        if [[ -z $value ]]; then target='?'
        elif [[ ${value#/} == "${path##*/}" ]]; then target=$path
        else
          target=$(cd "$ROOT" && find usr/lib/nova usr/bin -type f -name "${value#/}" 2>/dev/null | head -n 1)
          if [[ -n $target ]]; then target=/$target; else target='?'; fi
        fi
        ;;
      /usr/lib/nova/* | /usr/bin/nova*) target=$word ;;
      [a-z]*) target=system:$word ;;
      *) target='?' ;;
    esac
    echo "$target $n"
  done < <(code_of "$file" | grep -nE "${W}(sudo|pkexec|run0|doas)[[:space:]]" || true)
}

# Every such call in the bash programs of the tree, as "<program> <what
# runs as root> <line>".
elevations() {
  local file path
  while IFS= read -r file; do
    head -n 1 "$file" | grep -q bash || continue
    path=${file#"$ROOT"}
    elevations_in "$file" "$path" | sed "s|^|$path |"
  done < <(find "$ROOT/usr/bin" "$ROOT/usr/lib/nova" "$ROOT/usr/share/nova" -type f -perm -u+x 2>/dev/null | sort)
}

# The programs of Nova's that a program runs as root through sudo, pkexec,
# run0 or doas: itself (nova usb's writer, nova power, nova dns) or a helper.
elevated_programs() {
  elevations | awk '$2 ~ /^\// { print $2 }' | sort -u
}

# Every program the tree runs as root: root_programs, the elevated ones, and
# every program of Nova's that one of those names by its path.
root_set() {
  { root_programs; elevated_programs; } | sort -u | {
    local -A seen=()
    local -a queue=()
    local path next
    mapfile -t queue
    while ((${#queue[@]})); do
      path=${queue[0]}
      queue=("${queue[@]:1}")
      [[ -z ${seen[$path]:-} ]] || continue
      seen[$path]=1
      echo "$path"
      [[ -f $ROOT$path ]] && head -n 1 "$ROOT$path" | grep -q bash || continue
      while IFS= read -r next; do
        [[ ! -f $ROOT$next || ! -x $ROOT$next ]] || queue+=("$next")
      done < <(code_of "$ROOT$path" | grep -oE '/usr/lib/nova/[A-Za-z0-9/_.-]*[A-Za-z0-9_-]' | sort -u)
    done
  } | sort
}

# The programs of Nova's run as root that are not bash, which these checks
# cannot read: each with its sources, which must start no other program,
# and what it does (path|source folder|what). The tree has them as stand-ins.
# What starts a program in Rust (RUST_STARTS): std's Command by any path or
# name it is imported under (use std::process::{Command as C} names it
# too), or a function of the exec family, posix_spawn, fork, vfork or
# system(), from libc or nix, imported or not.
# The sources are read without their modules compiled for tests alone
# (rust_code), which are no part of the program: nova-powerd's test of its
# pressure trigger forks a child, which runs nothing, for a user namespace.
RUST_STARTS='\bCommand\b|\b(execv|execve|execvp|execvpe|execl|execle|execlp|execlpe|fexecve|execveat|posix_spawnp?|vfork)\b|\bfork[[:space:]]*\(|(\bsystem|libc::system)[[:space:]]*\([[:space:]]*[^)[:space:]]'
rust_code() { # folder: its .rs files' lines, file:line:text, but those of a
  # module under #[cfg(test)], to the brace in the first column that closes it
  find "$1" -name '*.rs' -type f -print0 | sort -z | xargs -0 -r awk '
    FNR == 1 { skip = 0; armed = 0 }
    skip { if ($0 ~ /^}/) skip = 0; next }
    armed && /^(pub(\([a-z]+\))? )?mod [A-Za-z_][A-Za-z0-9_]* *\{ *$/ { skip = 1; armed = 0; next }
    { armed = ($0 ~ /^#\[cfg\(test\)\] *$/); print FILENAME ":" FNR ":" $0 }'
}
NOT_BASH=(
  "/usr/lib/nova/nova-powerd|src/power/daemon/src|reads sysfs and root's settings, and writes sysfs"
  "/usr/lib/nova/bin/nova-undervolt|src/power/undervolt/src|writes the CPU's voltage offset, from root's settings"
  "/usr/lib/nova/nova-memory-pressure|src/memory/src|reads the kernel's memory pressure, and sets its reserve"
  "/usr/lib/systemd/system-sleep/nova-sleep|src/sleep/src/hook|reads sysfs, turns wake-ups and the kernel's sleep messages off and on, and writes an entry to the journal's socket"
)

# The root programs with a line that installs, mounts, unpacks or runs a
# file, each with the key of those lines and of what sets the variables they
# read (sink_key), and why each runs only a file of root's own. ROOT_COPIES
# copy what an account hands them into a folder of root's own and check that
# copy, never the account's file, which its owner could change until root
# reads it, as their test shows (path|key|test file|test name); each copies
# with copy_file, dd's iflag=nofollow,nonblock, which follows no link and
# waits for nothing (cp, even cp -RP, opens a FIFO swapped in after it
# looked, and hangs root). The lines of ROOT_OWN run only files no account
# can write (path|key|which). A line added, gone or edited fails the check
# until its key is put right, and so until someone has read it: the check
# prints the lines and the key they make now.
ROOT_COPIES=(
  "/usr/lib/nova/bin/nova-update-apply|64f20b58d184|tests/unit/cli/update-apply.bats|nothing of a package is read before root copies it: one swapped for a FIFO or a link meanwhile is refused at once"
  "/usr/lib/nova/bin/nova-usb|fb97a0531060|tests/unit/installer/usb.bats|the writers mount no ISO but the copy checked_iso checked"
  # It sources nova-patch-ram, beside it in /usr/lib/nova, and installs into
  # /etc the files of the patches in /etc/nova/patches; a patch an account
  # adds is copied there a file at a time first.
  "/usr/lib/nova/nova-patch-apply|16b03051e9c9|tests/unit/cli/patch.bats|a patch's notes or files that are no files, or are swapped for a FIFO as root copies them, are refused at once"
)
ROOT_OWN=(
  # Its settings in /etc/nova, and debugfs. As root, IW is iw, which root
  # finds in its own PATH: NOVA_IW, a test's stand-in, it reads only when
  # not root (OWN_VARIABLES above). run and prefer start the program their
  # caller names, as that caller: the menu's, as the account.
  "/usr/lib/nova/bin/nova-power|468aba9bf346|sources /etc/nova/power.conf, mounts debugfs, runs iw, and the program its caller names"
  # The files of this computer's hardware profile, from /usr/share/nova.
  "/usr/lib/nova/bin/nova-hw-apply|d76ffc297e89|installs its hardware profile's files into /etc"
  # put runs the function of its own that its caller names.
  "/usr/lib/nova/bin/nova-os-release|c3b83b3e1fcd|runs a function of its own"
)

@test "every program the tree runs as root is found, those that run themselves as root through sudo or pkexec too" {
  local set unnamed
  set=$(root_set)
  # A polkit helper, one run through sudo, three that run themselves, and
  # one only another root program names.
  grep -qx /usr/lib/nova/nova-apps-apply <<<"$set"
  grep -qx /usr/lib/nova/bin/nova-update-apply <<<"$set"
  grep -qx /usr/lib/nova/bin/nova-usb <<<"$set"
  grep -qx /usr/lib/nova/bin/nova-power <<<"$set"
  grep -qx /usr/lib/nova/bin/nova-dns <<<"$set"
  grep -qx /usr/lib/nova/bin/nova-session-start <<<"$set"
  # Every call through sudo, pkexec, run0 or doas says what it runs.
  unnamed=$(elevations | awk '$2 == "?"')
  [ -z "$unnamed" ] || { echo "runs as root what the text does not name: $unnamed"; false; }
  [ "$(elevations | awk '$2 ~ /^\//' | wc -l)" -ge 20 ]
}

@test "the class check reads what runs as root, and sees through a sudo, a variable and a message" {
  local sample=$BATS_TEST_TMPDIR/sample
  cat >"$sample" <<'EOF'
#!/bin/bash
helper=/usr/lib/nova/nova-patch-apply
self=$(realpath -e -- "${BASH_SOURCE[0]}")
sudo -- env A=1 "$BASH" "$self" write
pkexec "$helper" add
exec sudo "$0" --root
doas -u root /usr/lib/nova/bin/nova-usb write
reason=$(pkexec pacman -Rns -- "$package")
pkexec "$elsewhere"
sudo -v
die "run sudo pacman -U by hand"
EOF
  [ "$(elevations_in "$sample" /usr/lib/nova/bin/nova-x | tr '\n' ' ')" = \
    "/usr/lib/nova/bin/nova-x 4 /usr/lib/nova/nova-patch-apply 5 /usr/lib/nova/bin/nova-x 6 /usr/lib/nova/bin/nova-usb 7 system:pacman 8 ? 9 - 10 " ]
  # The review's five, which the list of 2026-12-04 passed, and the rest.
  cat >"$sample" <<'EOF'
  mount -o ro -- "$target" /mnt
  "$PACMAN" -U --noconfirm "$target"
  bsdtar -xpf "$target" -C /
  unsquashfs -f -d / "$target"
  bash "$target"
  "${PACMAN[@]}" --upgrade "$f"
  pacstrap -U /mnt "$f"
  transaction "$@" pacman -U --needed "${packages[@]}"
  tar -C / -xf "$f"
  cpio -idm <"$f"
  losetup -fP "$f"
  systemd-dissect --mount "$f" /mnt
  systemd-run -p RootImage="$f" true
  arch-chroot /mnt true
  insmod "$f"
  "$BASH" "$f"
  [[ -r $conf ]] && . "$conf"
  eval "$(cat "$f")"
  out="$(mount -o loop "$f" /mnt 2>&1)"
  source "$f"
EOF
  [ "$(code_of "$sample" | grep -cE "$SINKS")" -eq 20 ]
  # Messages, comments, here-documents and look-alikes.
  cat >"$sample" <<'EOF'
  die "run sudo pacman -U $f by hand"
  echo 'mount it: sudo mount x'
  # mount "$f"
  mountpoint -q /mnt
  umount "$WORK/iso"
  pacman-key --init
  pacman -Qqp "$copy"
  jq -cn --arg source "$source" '{}'
  tar -cf "$out" -C "$dir" .
  for tool in sudo chroot mount umount; do
  cat <<NOTE
It can't mount "$f"
NOTE
  echo done
EOF
  [ -z "$(code_of "$sample" | grep -nE "$SINKS")" ]
  [ "$(code_of "$sample" | wc -l)" -eq 14 ]
}

# The recheck of 2026-12-05, m12: ten lines added to a root program, each of
# which installs or runs a file, passed every check; so did std's Command
# imported under another name in a Rust one.
@test "the class check reads a file run through a redirection, a pipe, another interpreter, a key, install, sysctl, systemctl, Flatpak or a variable" {
  local sample=$BATS_TEST_TMPDIR/sample rust=$BATS_TEST_TMPDIR/rust.rs
  cat >"$sample" <<'EOF'
#!/bin/bash
review_bypass() { # file
  bash <"$1"
  . <(cat "$1")
  pacman-key --add "$1"
  trust anchor --store "$1"
  install -m 0755 -- "$1" /usr/local/bin/x
  sysctl -p "$1"
  systemctl link "$1"
  "$1" --run
  flatpak install --system -y --bundle "$1"
  python3 "$1"
}
EOF
  [ "$(runs_of "$sample" | wc -l)" -eq 10 ]
  # More of each kind, and programs that variables name, set where an
  # account reaches.
  cat >"$sample" <<'EOF'
#!/bin/bash
read -r f <"$list"
"$f" --run
tool=$HOME/bin/tool
"$tool"
curl -fsS "$url" | sh
bash -s <<<"$script"
"$BASH" <"$f"
source /dev/stdin <"$f"
python3 -I "$f"
perl "$f"
awk -f "$f" /etc/x
pacman-key --import "$dir"
install -Dm644 -- "$f" /etc/x
sysctl --load="$f"
systemctl enable /tmp/x.service
flatpak install --from "$ref"
flatpak remote-add --gpg-import="$key" x y
EOF
  [ "$(runs_of "$sample" | wc -l)" -eq 15 ]
  # Look-alikes, and programs that variables name, every value of which is
  # root's own.
  cat >"$sample" <<'EOF'
#!/bin/bash
HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
HELPER=${NOVA_HELPER:-$HERE/bin/nova-helper}
loginctl=${NOVA_LOGINCTL:-/usr/bin/loginctl}
AS=(setpriv --reuid=1000 --)
quiet=false
install -d -m 0700 "$dir"
install -m 0700 -d "$dir"
flatpak install --system -y flathub org.example.App
systemctl enable --now nova-x.service
sysctl -w vm.swappiness=10
python3 -c 'print(1)'
"$HELPER" --apply
sessions=$("$loginctl" list-sessions)
"${AS[@]}" env HOME=/home/x true
if $quiet; then echo; fi
[[ $x == y && $z =~ ^[0-9]+$ ]] || exit 1
exec "$0" --again
cases='png|lua|json'
printf '%s\n' "$x" >&"$fd"
EOF
  [ -z "$(runs_of "$sample")" ]
  # Std's Command by another name, and the exec family from libc; and a
  # function of one's own named system.
  printf 'use std::process::{Command as C, Stdio};\nfn f() { C::new("x"); }\n' >"$rust"
  grep -qE "$RUST_STARTS" "$rust"
  printf 'use libc::{execv as run};\n' >"$rust"
  grep -qE "$RUST_STARTS" "$rust"
  printf 'fn system() -> Paths { Paths::system() }\n// the system agent\n' >"$rust"
  fails grep -qE "$RUST_STARTS" "$rust"
  # A start in a module compiled for tests alone is no part of the program;
  # one beside it, or after it, is.
  rm -f "$rust"
  mkdir -p "$BATS_TEST_TMPDIR/src"
  printf 'fn main() {}\n\n#[cfg(test)]\nmod tests {\n    fn f() {\n        unsafe { fork() };\n    }\n}\n' >"$BATS_TEST_TMPDIR/src/a.rs"
  fails grep -qE "$RUST_STARTS" <(rust_code "$BATS_TEST_TMPDIR/src")
  printf '\nfn g() { unsafe { fork() }; }\n' >>"$BATS_TEST_TMPDIR/src/a.rs"
  grep -qE "$RUST_STARTS" <(rust_code "$BATS_TEST_TMPDIR/src")
  printf '#[cfg(test)]\nfn helper() { std::process::Command::new("x"); }\n' >"$BATS_TEST_TMPDIR/src/a.rs"
  grep -qE "$RUST_STARTS" <(rust_code "$BATS_TEST_TMPDIR/src")
}

# The recheck of 2026-12-05, m10: the registry held how many such lines a
# program had, so one edited in place passed unread.
@test "the registry's key changes with any edit to a line that runs a file or sets what it reads, not with a move or a message" {
  local sample=$BATS_TEST_TMPDIR/sample key
  cat >"$sample" <<'EOF'
#!/bin/bash
CONFIG=/etc/nova/power.conf
for conf in /etc/nova/power.conf.d/*.conf "$CONFIG"; do
  [[ -r $conf ]] && . "$conf"
done
echo "read the settings"
EOF
  key=$(sink_key "$sample")
  [[ $key =~ ^[0-9a-f]{12}$ ]]
  [ "$(sink_lines "$sample")" = "$(printf '%s\n' 'runs: [[ -r $conf ]] && . "$conf"' 'sets: for conf in /etc/nova/power.conf.d/*.conf "$CONFIG"; do')" ]
  # Moved, indented otherwise, a message changed: the same key.
  cat >"$sample" <<'EOF'
#!/bin/bash
echo "read the settings, all of them"
CONFIG=/etc/nova/power.conf
for conf in /etc/nova/power.conf.d/*.conf "$CONFIG";   do
    [[ -r $conf ]]   &&   . "$conf"   # each
done
EOF
  [ "$(sink_key "$sample")" = "$key" ]
  # The line that runs it edited (m10), what sets its variable, or one more
  # such line: another key each.
  sed 's|\. "\$conf"|. "$HOME/.config/nova/power.conf"|' "$sample" >"$sample.1"
  sed 's|for conf in /etc/nova|for conf in "$HOME"/.config/nova|' "$sample" >"$sample.2"
  sed 's|^done$|  [[ -r $conf ]] \&\& . "$conf"\ndone|' "$sample" >"$sample.3"
  [ "$(sink_key "$sample.1")" != "$key" ]
  [ "$(sink_key "$sample.2")" != "$key" ]
  [ "$(sink_key "$sample.3")" != "$key" ]
  [ "$(sink_key "$sample.1")" != "$(sink_key "$sample.2")" ]
}

@test "every program of Nova's run as root is bash, which these checks read, or is named with sources that start nothing" {
  local set path file entry src wrong=()
  set=$(root_set)
  while IFS= read -r path; do
    file=$ROOT$path
    if [[ ! -f $file ]]; then
      [[ $path != /usr/lib/nova/* ]] || wrong+=("$path: runs as root, and is not in the tree")
      continue
    fi
    ! head -n 1 "$file" | grep -q bash || continue
    if ! entry=$(printf '%s\n' "${NOT_BASH[@]}" | grep -m 1 -F "$path|"); then
      wrong+=("$path: runs as root, is not bash, and NOT_BASH does not name it")
      continue
    fi
    IFS='|' read -r _ src _ <<<"$entry"
    if [[ ! -d $REPO_ROOT/$src ]]; then
      wrong+=("$path: NOT_BASH's $src is no folder")
    elif rust_code "$REPO_ROOT/$src" | grep -E "$RUST_STARTS"; then
      wrong+=("$path: its sources, $src, start another program")
    fi
  done <<<"$set"
  for entry in "${NOT_BASH[@]}"; do
    grep -qxF "${entry%%|*}" <<<"$set" || wrong+=("${entry%%|*}: named in NOT_BASH, and does not run as root")
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}

@test "every line of a root program that installs, mounts, unpacks or runs a file is in its key, with why it runs only root's own" {
  local set path file key entry want tests name found=0 wrong=()
  set=$(root_set)
  while IFS= read -r path; do
    file=$ROOT$path
    [[ -f $file ]] && head -n 1 "$file" | grep -q bash || continue
    [[ -n $(runs_of "$file") ]] || continue
    key=$(sink_key "$file")
    found=$((found + 1))
    if entry=$(printf '%s\n' "${ROOT_COPIES[@]}" | grep -m 1 -F "$path|"); then
      IFS='|' read -r _ want tests name <<<"$entry"
      grep -qxF "@test \"$name\" {" "$REPO_ROOT/$tests" || wrong+=("$path: $tests has no test \"$name\"")
      sed -n '/^copy_file() {/,/^}/p' "$file" | grep -qE '(^|[[:space:]])dd[[:space:]][^#]*iflag=nofollow,nonblock' ||
        wrong+=("$path: has no copy_file that copies with dd's iflag=nofollow,nonblock")
      code_of "$file" | grep -vE '^copy_file\(\)' | grep -qE "${W}copy_file[[:space:]]" ||
        wrong+=("$path: copies nothing with copy_file")
    elif entry=$(printf '%s\n' "${ROOT_OWN[@]}" | grep -m 1 -F "$path|"); then
      IFS='|' read -r _ want _ <<<"$entry"
    else
      wrong+=("$path: installs, mounts, unpacks or runs a file as root, and neither ROOT_COPIES nor ROOT_OWN names it; its key is $key, of:" "$(sink_lines "$file")")
      continue
    fi
    [[ $key == "$want" ]] ||
      wrong+=("$path: its lines that run a file, or set what they read, are not those its entry's key $want was made of; read them, then put its key, $key, in the entry:" "$(sink_lines "$file")")
  done <<<"$set"
  for entry in "${ROOT_COPIES[@]}" "${ROOT_OWN[@]}"; do
    path=${entry%%|*}
    grep -qxF "$path" <<<"$set" || wrong+=("$path: named in ROOT_COPIES or ROOT_OWN, and does not run as root")
    [[ ! -f $ROOT$path || -n $(runs_of "$ROOT$path") ]] || wrong+=("$path: named in ROOT_COPIES or ROOT_OWN, and has no such line")
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  [ "$found" -ge 4 ]
}

@test "no unit, hook or rule, and nothing a program runs as root by name, installs, mounts, unpacks or runs a file" {
  local program target n line wrong=()
  while IFS= read -r line; do
    wrong+=("$line")
  done < <(
    {
      sed -nE 's/^Exec[A-Za-z]*=[-@:+!|]*//p' "$ROOT"/usr/lib/systemd/system/*.service "$ROOT"/usr/lib/systemd/system/*.d/*.conf
      grep -hE '^(RootImage|MountImages|ExtensionImages|RootDirectory|ExtensionDirectories)=' "$ROOT"/usr/lib/systemd/system/*.service "$ROOT"/usr/lib/systemd/system/*.d/*.conf
      sed -nE 's/^Exec *= *//p' "$ROOT"/usr/share/libalpm/hooks/*.hook
      grep -ohE '(RUN\+=|PROGRAM==?|IMPORT\{program\}==?)"[^"]+' "$ROOT"/usr/lib/udev/rules.d/*.rules | sed 's/^[^"]*"//'
    } 2>/dev/null | grep -E "$SINKS" || true
  )
  while read -r program target n; do
    [[ $target == system:* ]] || continue
    line=$(code_of "$ROOT$program" | sed -n "${n}p")
    if grep -qE "$SINKS" <<<"$line"; then wrong+=("$program:$n: $line"); fi
  done < <(elevations)
  [ "${#wrong[@]}" -eq 0 ] || { printf 'installs, mounts or runs a file as root: %s\n' "${wrong[@]}"; false; }
}

# A root program that acts as an account does it with setpriv, which opens
# no session for it: runuser and su open a PAM one, which
# nova-browser-install's timer did every few minutes (the review of
# 2026-12-04, W4).
@test "no program run as root switches to an account through PAM, as runuser or su do" {
  local path file found wrong=()
  while IFS= read -r path; do
    file=$ROOT$path
    [[ -f $file ]] && head -n 1 "$file" | grep -q bash || continue
    found=$(code_of "$file" | grep -nE "${W}(runuser|su)${E}" || true)
    [[ -z $found ]] || wrong+=("$path: $found")
  done < <(root_set)
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}
