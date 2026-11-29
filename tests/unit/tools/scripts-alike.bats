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
