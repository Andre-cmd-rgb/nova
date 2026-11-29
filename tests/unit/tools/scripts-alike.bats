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

# Being reworked beside this check as it was written: each says the why of
# its own `set` line once that work is in.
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
# and its comment right above says why, beginning "No errexit:".
@test "every script that is run starts with set -euo pipefail, or says why it has no errexit" {
  local file line set_at text wrong=()
  while IFS= read -r file; do
    [[ $(head -n 1 "$REPO_ROOT/$file") == '#!/bin/bash' ]] || continue
    [[ " ${UNSAID[*]} " != *" $file "* ]] || continue
    # The first line that is neither blank nor a comment.
    set_at=$(awk 'NR > 1 && !/^[[:space:]]*(#|$)/ { print NR; exit }' "$REPO_ROOT/$file")
    line=$(sed -n "${set_at:-1}p" "$REPO_ROOT/$file")
    case $line in
      'set -euo pipefail') ;;
      'set -uo pipefail')
        # The comment block right above it, from its first line.
        text=$(awk -v at="$set_at" 'NR < at { if (/^#/) block = block $0 "\n"; else block = "" } END { printf "%s", block }' "$REPO_ROOT/$file")
        [[ $text == *'# No errexit: '* ]] || wrong+=("$file: set -uo pipefail with no \"No errexit:\" comment right above it")
        ;;
      *) wrong+=("$file:$set_at: $line (not set -euo pipefail)") ;;
    esac
  done < <(scripts)
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}

# The helpers `nova` runs are the bash programs `make install` puts in
# /usr/lib/nova/bin. Each names itself the one way `nova help` reads, at the
# top: after its first line, a blank one, then its summary, then the words it
# takes (nova:args), whether it stays out of the help (nova:hidden), and
# nova-update-apply's mark for the release it comes with (nova:after-pacman),
# in that order, and a blank line under them. A helper that prints its header
# as its help (nova input --help) reads it so.
HEAD_KEYS=(summary args hidden after-pacman)

# Being reworked beside this check as it was written: they take the layout
# once that work is in.
HEAD_UNSAID=(
  data/battery/nova-battery-limit
  src/apps/bin/
  src/cli/bin/nova-battery-info
  src/cli/bin/nova-settings
  src/shell/plugins/batterylife/bin/batterylife
)

# The tracked file the install copied to <path>, by its bytes.
source_of() {
  local sum
  sum=$(sha1sum <"$1" | cut -d' ' -f1)
  awk -v sum="$sum" '$1 == sum { print $2; exit }' "$BATS_FILE_TMPDIR/sums"
}

setup_file() {
  local target=$BATS_FILE_TMPDIR/target name targets file
  export ROOT=$BATS_FILE_TMPDIR/root
  mkdir -p "$target/release"
  for name in $(grep -ohE 'target\)/release/[A-Za-z0-9_.-]+' "$REPO_ROOT"/Makefile "$REPO_ROOT"/*/install.mk "$REPO_ROOT"/*/*/install.mk | sed 's|.*/||' | sort -u); do
    printf '#!/bin/sh\n' >"$target/release/$name"
  done
  targets=$(make -s -C "$REPO_ROOT" --eval='print-%: ; @echo $($*)' print-INSTALL_TARGETS)
  # shellcheck disable=SC2046 # the targets, a word each
  make -s -C "$REPO_ROOT" DESTDIR="$ROOT" CARGO_TARGET_DIR="$target" $(tr ' ' '\n' <<<"$targets" | grep -vxE 'install-cursor(-tools)?') >/dev/null
  while IFS= read -r file; do
    [[ -f $REPO_ROOT/$file ]] && printf '%s %s\n' "$(sha1sum <"$REPO_ROOT/$file" | cut -d' ' -f1)" "$file"
  done < <(git -C "$REPO_ROOT" ls-files src data installer) >"$BATS_FILE_TMPDIR/sums"
}

@test "every helper starts with its nova: lines, in one order, between blank lines" {
  local path file source key keys at line wrong=() checked=0
  for path in "$ROOT"/usr/lib/nova/bin/nova-*; do
    file=$(readlink -f "$path")
    [[ -f $file && $(head -n 1 "$file") == '#!/bin/bash' ]] || continue
    source=$(source_of "$file")
    [[ -n $source ]] || { wrong+=("${path##*/}: not found in the tree"); continue; }
    for key in "${HEAD_UNSAID[@]}"; do [[ $source != "$key"* ]] || continue 2; done
    checked=$((checked + 1))
    [[ -z $(sed -n 2p "$file") ]] || wrong+=("$source: line 2 is not blank")
    [[ $(sed -n 3p "$file") == '# nova:summary='?* ]] || wrong+=("$source: line 3 is not its nova:summary")
    keys='' at=3
    while line=$(sed -n "${at}p" "$file") && [[ $line == '# nova:'* ]]; do
      key=${line#\# nova:}
      keys+="${key%%=*} "
      at=$((at + 1))
    done
    [[ -z $(sed -n "${at}p" "$file") ]] || wrong+=("$source:$at: no blank line under the nova: lines")
    line=$(awk -v at="$at" 'NR > at && /^# nova:/ { print NR; exit }' "$file")
    [[ -z $line ]] || wrong+=("$source:$line: a nova: line away from the others")
    # The keys it has, in the order of HEAD_KEYS.
    local -a want=()
    for key in "${HEAD_KEYS[@]}"; do [[ " $keys" != *" $key "* ]] || want+=("$key"); done
    [[ $keys == "${want[*]} " ]] || wrong+=("$source: nova:${keys// /, nova:}not ${HEAD_KEYS[*]}, in that order, each once")
  done
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
  [ "$checked" -ge 150 ]
}

# An error, or a warning, on stderr begins with the name of the program that
# says it, `nova-update: ...`, as the Rust programs' do: the file's own name,
# whatever words ran it (nova update) and whatever ran it (pkexec, systemd).
# Text cannot see every message; it sees each echo or printf to stderr, and
# the error helpers (die, warn, fail), whose first words name a program or
# say "error:" or "warning:" in place of one.
MESSAGE_UNSAID=(
  src/apps/bin/
)

@test "every error a script says begins with the script's own name" {
  local file wrong=()
  while IFS= read -r file; do
    [[ $(head -n 1 "$REPO_ROOT/$file") == '#!/bin/bash' ]] || continue
    local key skip=0
    for key in "${MESSAGE_UNSAID[@]}"; do [[ $file != "$key"* ]] || skip=1; done
    ((skip == 0)) || continue
    while IFS= read -r line; do wrong+=("$file:$line"); done < <(awk -v name="${file##*/}" '
      /^[[:space:]]*#/ { next }
      />&2/ || /^[[:space:]]*(die|warn|fail|error|err)\(\)/ {
        rest = $0
        while (match(rest, /(echo|printf|out 2)( +-[a-z]+)* +["\047]/)) {
          rest = substr(rest, RSTART + RLENGTH)
          if (match(rest, /^(nova[a-z0-9 -]*|[Ee]rror|ERROR|[Ww]arning|WARNING|fatal):/)) {
            said = substr(rest, 1, RLENGTH - 1)
            if (said != name) printf "%d: says \"%s:\", not \"%s:\"\n", NR, said, name
          }
        }
      }' "$REPO_ROOT/$file")
  done < <(scripts)
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}

# A usage error says "Usage:" and how the program is run, on stderr, and
# exits 2, as `nova` itself does; 1 is for a failure. In what Nova ships and
# runs: tools/ and theme/ build it, and say theirs through their die. The
# Rust programs say "Usage:" too.
USAGE_UNSAID=(
  src/apps/bin/
  src/cli/bin/nova-battery-low
  src/shell/plugins/batterylife/bin/batterylife
)

@test "every usage error says Usage: and exits 2" {
  local file key skip line wrong=()
  while IFS= read -r file; do
    [[ $file == src/* || $file == data/* || $file == installer/* ]] || continue
    skip=0
    for key in "${USAGE_UNSAID[@]}"; do [[ $file != "$key"* ]] || skip=1; done
    ((skip == 0)) || continue
    while IFS= read -r line; do wrong+=("$file:$line"); done < <(awk '
      /^[[:space:]]*#/ { next }
      /["\047]usage:/ { printf "%d: usage: in lower case\n", NR }
      /Usage:/ && />&2/ { at = NR }
      at && NR <= at + 3 && match($0, /(exit|return) [0-9]+/) {
        code = substr($0, RSTART, RLENGTH)
        if (code !~ / 2$/) printf "%d: %s after the Usage line\n", at, code
        at = 0
      }' "$REPO_ROOT/$file")
  done < <(scripts)
  while IFS= read -r line; do wrong+=("$line: usage: in lower case"); done < <(git -C "$REPO_ROOT" grep -n -F '"usage:' -- '*.rs' | cut -d: -f1,2)
  [ "${#wrong[@]}" -eq 0 ] || { printf '%s\n' "${wrong[@]}"; false; }
}
