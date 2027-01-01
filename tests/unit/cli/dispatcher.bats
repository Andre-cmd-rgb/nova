#!/usr/bin/env bats

# The nova command against a scratch folder of helpers: which one a command
# line runs, with which arguments, what the help shows and what the shells
# complete.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_BIN="$SCRATCH/bin"
  mkdir -p "$NOVA_BIN"
  helper nova-apps-search '# nova:summary=Look for an app' '# nova:args=<words>'
  helper nova-font-set '# nova:summary=Choose the font' '# nova:args=<name> | --reset | default'
  helper nova-font-list '# nova:summary=List the fonts'
  helper nova-font '# nova:summary=Font commands'
  helper nova-doctor '# nova:summary=Look this computer over'
  helper nova-boot-check '# nova:summary=For the boot' '# nova:hidden=true'
  printf '\177ELF' >"$NOVA_BIN/nova-pinentry"
  chmod +x "$NOVA_BIN/nova-pinentry"
}

teardown() { teardown_scratch; }

helper() { # name [comment...]: a helper that prints its name, arguments and PATH
  {
    printf '#!/bin/bash\n\n'
    (($# < 2)) || printf '%s\n' "${@:2}"
    printf 'echo "%s $*"\necho "PATH=$PATH"\n' "$1"
  } >"$NOVA_BIN/$1"
  chmod +x "$NOVA_BIN/$1"
}

nova() { "$REPO_ROOT/src/cli/nova" "$@"; }

@test "the longest helper name the words spell wins, the rest are arguments" {
  run nova font set white
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "nova-font-set white" ]
  run nova font 'JetBrains Mono' list
  [ "${lines[0]}" = "nova-font JetBrains Mono list" ]
  # A word a helper's name cannot contain ends the name.
  run nova font --quiet set
  [ "${lines[0]}" = "nova-font --quiet set" ]
}

@test "helpers find one another by name, also under sudo's PATH" {
  PATH=/usr/bin:/bin run nova doctor
  [ "${lines[1]}" = "PATH=$NOVA_BIN:/usr/bin:/bin" ]
}

@test "the help is short, and has nothing that is not installed" {
  local words
  for words in '' help --help; do
    run nova $words
    [ "$status" -eq 0 ]
    [[ $output == *$'\nApps\n  nova apps search'* ]]
    [[ $output == *"nova doctor"* ]]
    [[ $output != *"nova apps install"* ]]
    [[ $output != *"nova font"* ]]
  done
}

@test "every command of the help is in the repository, and there are fifteen" {
  local name
  # nova-remove comes with the area install.
  for name in $(cd "$REPO_ROOT" && git ls-files 'src/*/bin/nova-*' 'src/update/nova-*' 'src/doctor/nova-*' | sed 's|.*/||') nova-theme nova-remove; do
    printf '#!/bin/sh\n' >"$NOVA_BIN/$name"
    chmod +x "$NOVA_BIN/$name"
  done
  run nova help
  [ "$(grep -c '^  nova ' <<<"$output")" -eq 15 ]
  # None too long for its column, or for a narrow window.
  [ "$(awk '{ if (length > n) n = length } END { print n }' <<<"$output")" -le 80 ]
  # And each has more to say when asked, as its last line promises.
  for name in "$REPO_ROOT"/src/{cli,apps}/bin/nova-* "$REPO_ROOT"/src/{update,doctor}/nova-*; do cp "$name" "$NOVA_BIN/"; done
  grep '^  nova ' <<<"$output" | cut -c 8-27 >"$SCRATCH/words"
  while read -ra words; do
    run nova help "${words[@]}"
    [ "$status" -eq 0 ] || { echo "nova help ${words[*]}: $output"; return 1; }
  done <"$SCRATCH/words"
}

@test "help --all has every command but those only Nova runs" {
  run nova help --all
  [ "$status" -eq 0 ]
  [[ $output =~ "  nova font set "\ +"Choose the font" ]]
  [[ $output != *"boot check"* ]]
  [[ $output != *pinentry* ]]
  [ "${#lines[@]}" -eq 5 ]
}

@test "help for one command, and for a group" {
  run nova help apps search
  [ "$status" -eq 0 ]
  [ "$output" = $'Look for an app\n\n  nova apps search <words>' ]
  run nova help font
  [[ $output == "Font commands"*"nova font set"*"Choose the font"* ]] || [[ $output == "Font commands"*"nova font list"* ]]
  [[ $output != *doctor* ]]
  run nova help apps
  [ "$status" -eq 0 ]
  [[ $output == *"nova apps search"* ]]
  run nova apps
  [ "$status" -eq 0 ]
  [[ $output == *"nova apps search"* ]]
  run nova help nonsense
  [ "$status" -eq 2 ]
}

@test "--help never runs a helper that has none of its own" {
  run nova doctor --help
  [ "$status" -eq 0 ]
  [[ $output == "Look this computer over"* ]]
  helper nova-clock '# nova:summary=The time' '# --help is answered here'
  run nova clock --help
  [ "${lines[0]}" = "nova-clock --help" ]
}

@test "an unknown command fails with a pointer to help" {
  run nova frobnicate
  [ "$status" -eq 2 ]
  [[ $output == *"unknown command 'frobnicate'"* ]]
}

@test "nova launch lists the launch helpers, and a typo never reaches the launcher" {
  helper nova-launch-browser '# nova:summary=Open the browser'
  helper nova-launch
  run nova launch
  [ "$status" -eq 0 ]
  [[ $output == *"launch browser"*"Open the browser"* ]]
  run nova launch brwoser
  [ "$status" -eq 2 ]
  [[ $output == *"unknown command 'launch brwoser'"* ]]
  run nova launch browser https://example.org
  [ "${lines[0]}" = "nova-launch-browser https://example.org" ]
}

@test "what can come next, for the shells" {
  [ "$(nova --complete)" = $'apps\t\ndoctor\tLook this computer over\nfont\tFont commands' ]
  [ "$(nova --complete font)" = $'list\tList the fonts\nset\tChoose the font' ]
  [ "$(nova --complete font set)" = $'--reset\ndefault' ]
  [ -z "$(nova --complete nonsense)" ]
  # After help, the commands again.
  [ "$(nova --complete help font)" = $'list\tList the fonts\nset\tChoose the font' ]
  # The themes by name.
  printf '#!/bin/bash\n[[ $* == list ]] && printf "adaptive\\nwhite\\n"\n' >"$NOVA_BIN/nova-theme"
  chmod +x "$NOVA_BIN/nova-theme"
  [[ $(nova --complete theme set) == *white* ]]
  [[ $(nova --complete theme) == *set* ]]
}

@test "bash completes with it" {
  ln -s "$REPO_ROOT/src/cli/nova" "$SCRATCH/nova"
  cat >"$SCRATCH/complete" <<'SH'
source "$REPO_ROOT/src/cli/completions/nova.bash"
COMP_WORDS=(nova font s) COMP_CWORD=2
_nova
echo "${COMPREPLY[*]}"
COMP_WORDS=(nova '') COMP_CWORD=1
_nova
echo "${COMPREPLY[*]}"
SH
  PATH="$SCRATCH:$PATH" run bash "$SCRATCH/complete"
  [ "${lines[0]}" = set ]
  [ "${lines[1]}" = "apps doctor font" ]
}
