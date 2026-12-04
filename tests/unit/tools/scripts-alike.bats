#!/usr/bin/env bats

# Nova's shell scripts start one way: what tools/lint-patterns lists (--list),
# the scripts under src, data, installer, theme and tools, by their first
# line. A test's own scripts (in a test/ or tests/ folder) count their
# failures themselves and are left out.

load ../test_helper

# The scripts, a line each, those of tests left out.
scripts() {
  (cd "$REPO_ROOT" && tools/lint-patterns --list) | grep -vE '\.(qml|js)$' | grep -vE '(^|/)tests?/'
}

# The battery programs this check leaves out: the battery-rust branch, in
# progress, rewrites them, and takes them off this list and the two below.
UNSAID=(
  src/shell/plugins/batterylife/bin/batterylife
)

@test "every script is bash: #!/bin/bash, or shellcheck's shell=bash for one that is sourced" {
  local file first wrong=() checked=0
  while IFS= read -r file; do
    checked=$((checked + 1))
    first=$(head -n 1 "$REPO_ROOT/$file")
    [[ $first == '#!/bin/bash' || $first == '# shellcheck shell=bash' ]] || wrong+=("$file: $first")
  done < <(scripts)
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  [ "$checked" -ge 200 ]
}

# A script that is run sets errexit, nounset and pipefail before anything
# else. One that goes on past a failure on purpose (it says what it could
# read, or every step is checked by itself) sets nounset and pipefail alone,
# and its comment right above says why, beginning "No errexit:". So does
# one that turns errexit off further down (set +e, set +o errexit).
set_problems() { # file
  local file=$1 line set_at text at
  # The comment block right above line <at>, from its first line.
  above() { # at
    awk -v at="$1" 'NR < at { if (/^[[:space:]]*#/) block = block $0 "\n"; else block = "" } END { printf "%s", block }' "$file"
  }
  # The first line that is neither blank nor a comment.
  set_at=$(awk 'NR > 1 && !/^[[:space:]]*(#|$)/ { print NR; exit }' "$file")
  line=$(sed -n "${set_at:-1}p" "$file")
  case $line in
    'set -euo pipefail') ;;
    'set -uo pipefail')
      [[ $(above "$set_at") == *'# No errexit: '* ]] || echo "$set_at: set -uo pipefail with no \"No errexit:\" comment right above it"
      ;;
    *) echo "$set_at: $line (not set -euo pipefail)" ;;
  esac
  while IFS=: read -r at _; do
    [[ $(above "$at") == *'# No errexit: '* ]] || echo "$at: errexit turned off with no \"No errexit:\" comment right above it"
  done < <(grep -nE '^[^#]*(^|[[:space:];({])set[[:space:]]+(\+[a-zA-Z]*e[a-zA-Z]*|\+o[[:space:]]+errexit)([[:space:];)]|$)' "$file")
}

@test "every script that is run starts with set -euo pipefail, or says why it has no errexit" {
  local file line wrong=()
  while IFS= read -r file; do
    [[ $(head -n 1 "$REPO_ROOT/$file") == '#!/bin/bash' ]] || continue
    [[ " ${UNSAID[*]} " != *" $file "* ]] || continue
    while IFS= read -r line; do wrong+=("$file:$line"); done < <(set_problems "$REPO_ROOT/$file")
  done < <(scripts)
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}

@test "the set check finds errexit off, at the top or further down, with no word why" {
  setup_scratch
  printf '%s\n' '#!/bin/bash' '# A script.' 'set -uo pipefail' 'echo' >"$SCRATCH/top"
  printf '%s\n' '#!/bin/bash' '' 'set -euo pipefail' 'f() {' '  ( set +e; false )' '}' 'set +o errexit' 'set -x' >"$SCRATCH/later"
  printf '%s\n' '#!/bin/bash' '# No errexit: it says what it read.' 'set -uo pipefail' 'f() {' '  (' '    # No errexit: a part gives what it has.' '    set +eu' '  )' '}' '# set +e here would be a comment' >"$SCRATCH/said"
  local top later said
  top=$(set_problems "$SCRATCH/top")
  later=$(set_problems "$SCRATCH/later")
  said=$(set_problems "$SCRATCH/said")
  teardown_scratch
  [ "$top" = '3: set -uo pipefail with no "No errexit:" comment right above it' ]
  [ "$later" = '5: errexit turned off with no "No errexit:" comment right above it
7: errexit turned off with no "No errexit:" comment right above it' ]
  [ -z "$said" ]
}

# The helpers `nova` runs are the bash programs `make install` puts in
# /usr/lib/nova/bin. Each names itself the one way `nova help` reads, at the
# top: after its first line, a blank one, then its summary, then the words it
# takes (nova:args), whether it stays out of the help (nova:hidden), and
# nova-update-apply's mark for the release it comes with (nova:after-pacman),
# in that order, and a blank line under them. A helper that prints its header
# as its help (nova input --help) reads it so.
HEAD_KEYS=(summary args hidden after-pacman)

# The battery programs left out, as UNSAID's are.
HEAD_UNSAID=(
  data/battery/nova-battery-limit
  src/cli/bin/nova-battery-info
  src/shell/plugins/batterylife/bin/batterylife
)

# The tracked file the install copied to <path>, by its bytes.
source_of() {
  local sum
  sum=$(sha1sum <"$1" | cut -d' ' -f1)
  awk -v sum="$sum" '$1 == sum { print $2; exit }' "$BATS_FILE_TMPDIR/sums"
}

setup_file() {
  local file
  export ROOT=$BATS_FILE_TMPDIR/root
  install_tree "$ROOT"
  while IFS= read -r file; do
    [[ -f $REPO_ROOT/$file ]] && printf '%s %s\n' "$(sha1sum <"$REPO_ROOT/$file" | cut -d' ' -f1)" "$file"
  done < <(git -C "$REPO_ROOT" ls-files src data installer) >"$BATS_FILE_TMPDIR/sums"
}

# What is wrong with a helper's header, a line each, "<line>: <what>".
head_problems() { # file
  local file=$1 key keys='' at=3 line
  [[ -z $(sed -n 2p "$file") ]] || echo "2: not blank"
  while line=$(sed -n "${at}p" "$file") && [[ $line == '# nova:'* ]]; do
    key=${line#\# nova:}
    keys+="${key%%=*} "
    at=$((at + 1))
  done
  line=$(awk -v at="$at" 'NR > at && /^# nova:/ { print NR; exit }' "$file")
  if [[ -z $keys ]]; then
    echo "3: no nova: lines here, the first its nova:summary"
    [[ -z $line ]] || echo "$line: a nova: line away from the top"
    return 0
  fi
  [[ $(sed -n 3p "$file") == '# nova:summary='?* ]] || echo "3: not its nova:summary"
  [[ -z $(sed -n "${at}p" "$file") ]] || echo "$at: no blank line under the nova: lines"
  [[ -z $line ]] || echo "$line: a nova: line away from the others"
  # The keys it has, in the order of HEAD_KEYS.
  local -a want=()
  for key in "${HEAD_KEYS[@]}"; do [[ " $keys" != *" $key "* ]] || want+=("$key"); done
  if [[ $keys != "${want[*]} " ]]; then
    keys=${keys% }
    want=("${HEAD_KEYS[@]/#/nova:}")
    echo "3: nova:${keys// /, nova:}, not in the order ${want[*]}, each once"
  fi
}

@test "every helper starts with its nova: lines, in one order, between blank lines" {
  local path file source key line wrong=() checked=0
  for path in "$ROOT"/usr/lib/nova/bin/nova-*; do
    file=$(readlink -f "$path")
    [[ -f $file && $(head -n 1 "$file") == '#!/bin/bash' ]] || continue
    source=$(source_of "$file")
    [[ -n $source ]] || { wrong+=("${path##*/}: not found in the tree"); continue; }
    for key in "${HEAD_UNSAID[@]}"; do [[ $source != "$key" ]] || continue 2; done
    checked=$((checked + 1))
    while IFS= read -r line; do wrong+=("$source:$line"); done < <(head_problems "$file")
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  [ "$checked" -ge 150 ]
}

@test "the header check says what is wrong: no nova: lines, their order, a blank line, one away" {
  setup_scratch
  printf '%s\n' '#!/bin/bash' '' 'set -euo pipefail' '# nova:summary=Late' >"$SCRATCH/none"
  printf '%s\n' '#!/bin/bash' '' '# nova:args=<x>' '# nova:summary=Said' '' 'set -euo pipefail' >"$SCRATCH/order"
  printf '%s\n' '#!/bin/bash' 'x=1' '# nova:summary=Said' 'set -euo pipefail' '# nova:hidden=true' >"$SCRATCH/apart"
  printf '%s\n' '#!/bin/bash' '' '# nova:summary=Said' '# nova:args=<x>' '# nova:hidden=true' '' 'set -euo pipefail' >"$SCRATCH/kept"
  local none order apart kept
  none=$(head_problems "$SCRATCH/none")
  order=$(head_problems "$SCRATCH/order")
  apart=$(head_problems "$SCRATCH/apart")
  kept=$(head_problems "$SCRATCH/kept")
  teardown_scratch
  [ "$none" = '3: no nova: lines here, the first its nova:summary
4: a nova: line away from the top' ]
  [ "$order" = '3: not its nova:summary
3: nova:args, nova:summary, not in the order nova:summary nova:args nova:hidden nova:after-pacman, each once' ]
  [ "$apart" = '2: not blank
4: no blank line under the nova: lines
5: a nova: line away from the others' ]
  [ -z "$kept" ]
}

# A helper whose help is its header prints it through nova-cmd-help, the one
# reader of nova:args. The two that travel alone, nova-usb on a release page
# and nova-install on the stick, read their own comment from the line that
# names them, not from a line number.
@test "a helper prints its header as its help one way" {
  local wrong
  wrong=$(cd "$REPO_ROOT" && git grep -n -E 'nova:args=/|(sed|awk)[^|;]*"(\$0|\$\{BASH_SOURCE\[0\]\})"' -- src data installer |
    grep -vE '^src/cli/bin/nova-cmd-help:|^installer/nova-(install|usb):[0-9]+:[[:space:]]*sed -n '\''/\^# nova-(install|usb):/,/\^\$/' || true)
  [ -z "$wrong" ] || { echo "$wrong"; false; }
  run "$REPO_ROOT/src/cli/bin/nova-cmd-help" "$REPO_ROOT/src/cli/bin/nova-input"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Usage: nova-input $(sed -n 's/^# nova:args=//p' "$REPO_ROOT/src/cli/bin/nova-input")" ]
  [[ ${lines[1]} != '#'* && ${lines[1]} != *nova:* ]]
  run "$REPO_ROOT/installer/nova-install" --help
  [[ ${lines[0]} == "nova-install: install Nova"* ]]
}

# Each runs the nova-cmd-help beside the file itself, so its help is there
# whether or not PATH has Nova's helpers (a full path from a terminal, or
# the installer's stick, where nova-hw-packages has one of its own), and
# whatever ran it: a link to it elsewhere, bash with a relative path, or
# the source tree.
@test "every helper that prints its header as its help runs nova-cmd-help from beside it" {
  local file name checked=0 wrong=() source
  setup_scratch
  mkdir "$SCRATCH/links"
  for file in "$ROOT"/usr/lib/nova/bin/*; do
    name=${file##*/}
    [[ $name != nova-cmd-help ]] && grep -q nova-cmd-help "$file" || continue
    checked=$((checked + 1))
    PATH=/usr/bin:/bin run "$file" --help
    [[ $status -eq 0 && ${lines[0]} == "Usage: $name "* ]] || wrong+=("$name: $status ${lines[0]:-}")
    ln -s "$file" "$SCRATCH/links/$name"
    PATH=/usr/bin:/bin run "$SCRATCH/links/$name" --help
    [[ $status -eq 0 && ${lines[0]} == "Usage: $name "* ]] || wrong+=("$name through a link: $status ${lines[0]:-}")
    run bash -c 'cd "${1%/*}" && PATH=/usr/bin:/bin bash "${1##*/}" --help' _ "$file"
    [[ $status -eq 0 && ${lines[0]} == "Usage: $name "* ]] || wrong+=("bash $name: $status ${lines[0]:-}")
    source=$(source_of "$(readlink -f "$file")")
    PATH=/usr/bin:/bin run "$REPO_ROOT/$source" --help
    [[ $status -eq 0 && ${lines[0]} == "Usage: $name "* ]] || wrong+=("$source: $status ${lines[0]:-}")
  done
  teardown_scratch
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  [ "$checked" -ge 5 ]
}

# Only the comment under the header is help: none for a file with no header,
# or with no comment under it, however many come further down; and a file
# named like an awk variable is read as a file.
@test "nova-cmd-help reads the header at the top of the file, and only that" {
  setup_scratch
  printf '%s\n' '#!/bin/bash' '' '# nova:summary=Said' '# nova:args=<x>' '' '# Its help,' '# in two lines.' '' 'set -euo pipefail' '# Not help.' >"$SCRATCH/a=b"
  printf '%s\n' '#!/bin/bash' '' '# nova:summary=Said' '# nova:args=<x>' '' 'set -euo pipefail' '' '# Not help.' >"$SCRATCH/bare"
  printf '%s\n' '#!/bin/bash' '' 'set -euo pipefail' '' '# nova:args=<x>' '# Not help.' >"$SCRATCH/none"
  local named bare
  run timeout 5 "$REPO_ROOT/src/cli/bin/nova-cmd-help" "$SCRATCH/a=b"
  named=$output
  run timeout 5 "$REPO_ROOT/src/cli/bin/nova-cmd-help" "$SCRATCH/bare"
  bare=$output
  run timeout 5 "$REPO_ROOT/src/cli/bin/nova-cmd-help" "$SCRATCH/none"
  teardown_scratch
  [ "$named" = $'Usage: a=b <x>\n\nIts help,\nin two lines.' ]
  [ "$bare" = 'Usage: bare <x>' ]
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# The Usage line alone ends there: no blank line under it.
@test "nova-cmd-help ends a help with no comment at its Usage line" {
  setup_scratch
  printf '%s\n' '#!/bin/bash' '' '# nova:summary=Said' '# nova:args=<x>' '' 'set -euo pipefail' >"$SCRATCH/bare"
  "$REPO_ROOT/src/cli/bin/nova-cmd-help" "$SCRATCH/bare" >"$SCRATCH/out"
  local lines said
  lines=$(wc -l <"$SCRATCH/out")
  said=$(cat "$SCRATCH/out")
  teardown_scratch
  [ "$lines" -eq 1 ]
  [ "$said" = 'Usage: bare <x>' ]
}

# An error, or a warning, on stderr begins with the name of the program that
# says it, `nova-update: ...`, as the Rust programs' do: the file's own name,
# whatever words ran it (nova update) and whatever ran it (pkexec, systemd).
# A file that is sourced says the name of the one that sources it,
# ${0##*/}. error-prefix.awk says what it reads, and how.
#
# A program that says another name than its file's, and why, "<file>=<name>":
SAYS_AS=(
  # The root step's errors begin "nova update: " while a system may update
  # from 1.0.0-rc.17 or earlier, whose nova update reads only those words;
  # its warn says why, and when they go.
  "src/cli/bin/nova-update-apply=nova update"
)
error_prefix() { # file
  local name=${1##*/} shipped=0 entry
  [[ $(head -n 1 "$1") == '#!/bin/bash' ]] || name=''
  [[ $1 == "$REPO_ROOT"/src/* || $1 == "$REPO_ROOT"/data/* || $1 == "$REPO_ROOT"/installer/* ]] && shipped=1
  for entry in "${SAYS_AS[@]}"; do [[ $1 != "$REPO_ROOT/${entry%%=*}" ]] || name=${entry#*=}; done
  awk -v name="$name" -v shipped="$shipped" -f "$BATS_TEST_DIRNAME/error-prefix.awk" "$1" "$1"
}

@test "every error a script says begins with the script's own name" {
  local file line wrong=() checked=0
  while IFS= read -r file; do
    checked=$((checked + 1))
    while IFS= read -r line; do wrong+=("$file:$line"); done < <(error_prefix "$REPO_ROOT/$file")
  done < <(scripts)
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  [ "$checked" -ge 200 ]
}

@test "the error check reads a helper's body, a group said to stderr, printf --, a bare error and a bare helper's words" {
  setup_scratch
  mkdir -p "$SCRATCH/src"
  cat >"$SCRATCH/src/said" <<'EOF'
#!/bin/bash
die() {
  local code=1
  out 2 "error: $*"
  exit "$code"
}
{
  echo "warning: it is late"
} >&2
printf -- 'error: %s\n' "$1" >&2
if [[ -z $1 ]]; then
  echo "Nothing to say." >&2
  exit 1
fi
check() {
  echo "$1: it changed again" >&2
  return 1
}
gone() {
  echo "It is gone." >&2
  rm -f "$1"
  exit 1
}
echo "No code." >&2
exit "$code"
err() { echo "$*" >&2; return 1; }
err "Out of room."
err "said: out of room"
EOF
  cat >"$SCRATCH/src/kept" <<'EOF'
#!/bin/bash
die() { printf 'kept: %s\n' "$*" >&2; exit 1; }
if [[ -z ${1:-} ]]; then
  echo "kept: the speaker tuning needs plugins:" >&2
  sed 's/^/  /' <<<"$1" >&2
  echo "nova update installs them." >&2
  exit 1
fi
[[ -n $2 ]] || { echo "Usage: kept <a> <b>" >&2; exit 2; }
[[ -n $3 ]] || { echo "$message" >&2; exit 1; }
ui_warn "That is a big disk for a stick."
ui_ask ui_confirm "Go back?" && return 1
echo "Done." >&2
echo "Starting." >&2
[[ -x /bin/true ]] || exit 1
if [[ -n ${4:-} ]]; then
  echo "Note: it is late." >&2
fi
exit 1
EOF
  printf '%s\n' '# shellcheck shell=bash' 'fail() { echo "${0##*/}: $*" >&2; exit 1; }' 'warn() { echo "nova apps: $*" >&2; }' >"$SCRATCH/src/common"
  REPO_ROOT=$SCRATCH run error_prefix "$SCRATCH/src/said"
  local said=$output
  REPO_ROOT=$SCRATCH run error_prefix "$SCRATCH/src/kept"
  local kept=$output
  REPO_ROOT=$SCRATCH run error_prefix "$SCRATCH/src/common"
  teardown_scratch
  [ -z "$kept" ]
  [ "$output" = '3: says "nova apps:", not "${0##*/}:"' ]
  [ "$said" = '4: says "error:", not "said:"
8: says "warning:", not "said:"
10: says "error:", not "said:"
12: an error with no name before it: "Nothing to say." >&2"
16: an error with no name before it: "$1: it changed again" >&2"
20: an error with no name before it: "It is gone." >&2"
24: an error with no name before it: "No code." >&2"
27: an error with no name before it: "Out of room.""' ]
}

# A usage error, words a program does not take (one it does not know, one
# missing or one more, two that cannot go together), says "Usage:" and how
# the program is run, or its name and what is wrong with the words, on
# stderr, and exits 2, as `nova` itself does; 1 is for a failure, a value of
# the wrong form among them. In what Nova ships and runs: tools/ and theme/
# build it, and say theirs through their die. usage-errors.awk says what it
# sees, and how.
USAGE_UNSAID=(
  src/cli/bin/nova-battery-low                  # a battery program, as UNSAID's are
  src/cli/bin/nova-update                       # its 2 is a declined update, which Settings reads
  data/hardware/bin/nova-hw-detect              # its 2 is a computer it cannot tell, which nova-hw-apply and nova-hw-packages read
  src/shell/plugins/batterylife/bin/batterylife # a battery program, as UNSAID's are
)

usage_errors() { # file
  awk -f "$BATS_TEST_DIRNAME/usage-errors.awk" "$1" "$1"
}

@test "every usage error says Usage: and exits 2" {
  local file key skip line wrong=() checked=0
  while IFS= read -r file; do
    [[ $file == src/* || $file == data/* || $file == installer/* ]] || continue
    skip=0
    for key in "${USAGE_UNSAID[@]}"; do [[ $file != "$key" ]] || skip=1; done
    ((skip == 0)) || continue
    checked=$((checked + 1))
    while IFS= read -r line; do wrong+=("$file:$line"); done < <(usage_errors "$REPO_ROOT/$file")
  done < <(scripts)
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  [ "$checked" -ge 200 ]
}

# More lines said to stderr after the Usage line do not count towards the
# three an exit 2 is looked for in; exit "${1:-2}" exits 2.
@test "the usage check finds each form, and stops where a usage function ends" {
  setup_scratch
  cat >"$SCRATCH/forms" <<'EOF'
#!/bin/bash
help() {
  cat <<'TEXT'
usage: forms [command]
TEXT
}
kind=${1:?usage: forms <kind>}
file=${2:?}
say() { # word
  local word=${1:?a word}
}
usage() {
  echo "Usage: forms [command]" >&2
}
quiet() {
  echo "Usage: forms [command]"
}
case $kind in
  a) usage >&2; exit 1 ;;
  b) usage; exit 1 ;;
  c)
    echo "Usage: forms c <file>" >&2
    exit 1
    ;;
  d) echo "forms: unknown option $2" >&2; exit 1 ;;
  e) die "no command '$2'" ;;
  f) echo "forms: $2 needs a value" >&2 ;;
  g) echo "Usage: forms g" >&2; exit 2 ;;
  h) usage; exit 2 ;;
  i) quiet; exit 0 ;;
  j) usage_error "unknown argument: $2" ;;
  k) die "Usage: forms k <file>" ;;
  l) fail "unknown sms command: $2" ;;
  m) die "m needs a program: forms m <program>" ;;
  n) die "n takes --stamp and --after" ;;
  o) die "--only needs a --package" ;;
  p)
    cat >&2 <<TEXT
Usage: forms p <file>
TEXT
    exit 1
    ;;
  q)
    echo "Usage: forms q <file>" >&2
    echo "       forms q --all" >&2
    echo "       forms q --none" >&2
    echo "       forms q --some" >&2
    exit 1
    ;;
  r)
    echo "Usage: forms r" >&2
    one
    two
    three
    exit 2
    ;;
esac
usage_error() { echo "forms: $*" >&2; exit 2; }
logind() {
  return 1
}
echo "Usage: forms" >&2
EOF
  cat >"$SCRATCH/kept" <<'EOF'
#!/bin/bash
usage() { echo "Usage: kept <unit>" >&2; }
logind() {
  [[ -n ${1:-} ]] || return 1
}
fail_usage() {
  echo "Usage: $*" >&2
  exit 2
}
echo "Memory usage: 42%" # usage: not a usage
cat <<TEXT
Memory usage: 42%
TEXT
quiet_usage() {
  $quiet && exit 0
  echo "Usage: kept" >&2
  exit 2
}
long_usage() {
  echo "Usage: kept <unit>" >&2
  echo "       kept --all" >&2
  echo "       kept --none" >&2
  echo "       kept --list" >&2
  exit 2
}
own_usage() {
  echo "Usage: kept <unit>" >&2
  exit "${1:-2}"
}
(($# == 1)) || own_usage 2
EOF
  run usage_errors "$SCRATCH/forms"
  local forms=$output
  run usage_errors "$SCRATCH/kept"
  teardown_scratch
  [ -z "$output" ]
  [ "$forms" = "4: usage: in lower case
7: usage: in lower case
7: \${N:?} for a missing word, which exits 1: say Usage: and exit 2
8: \${N:?} for a missing word, which exits 1: say Usage: and exit 2
19: exit 1 after a usage on stderr
20: exit 1 after a usage on stderr
22: exit 1 after the Usage line
25: exit 1 after the word it does not take
26: a word it does not take, said through a function that exits 1 (die, fail): exit 2
27: no exit 2 after the word it does not take
32: a Usage line said through a function that exits 1 (die, fail): exit 2
33: a word it does not take, said through a function that exits 1 (die, fail): exit 2
34: a word it does not take, said through a function that exits 1 (die, fail): exit 2
35: a word it does not take, said through a function that exits 1 (die, fail): exit 2
36: a word it does not take, said through a function that exits 1 (die, fail): exit 2
40: exit 1 after the Usage text
44: exit 1 after the Usage line
51: no exit 2 after the Usage line
62: no exit 2 after the Usage line" ]
}

# The Rust programs say "Usage:" too, and exit 2 after it, or after a word
# they do not know.
@test "every Rust usage error says Usage: and exits 2" {
  local wrong
  wrong=$(cd "$REPO_ROOT" && git ls-files -z '*.rs' | xargs -0 awk '
    FNR == 1 { at = 0 }
    /^[[:space:]]*\/\// { next }
    /"usage:/ { printf "%s:%d: usage: in lower case\n", FILENAME, FNR }
    /eprint(ln)?!\(.*(Usage:|\{USAGE\}|unknown (command|option|argument))/ { at = FNR; next }
    at && /exit\(2\)|ExitCode::from\(2\)|return 2;|Ok\(2\)|^[[:space:]]*2[[:space:]]*$/ { at = 0; next }
    at && FNR > at + 2 { printf "%s:%d: no exit 2 after its usage\n", FILENAME, at; at = 0 }')
  [ -z "$wrong" ] || { echo "$wrong"; false; }
}
