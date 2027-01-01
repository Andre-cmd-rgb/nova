#!/usr/bin/env bats

# The font and the text size: what of theirs is written where, in Nova's
# session only.

load ../test_helper

setup() {
  setup_scratch
  export HOME=$SCRATCH/home XDG_RUNTIME_DIR=$SCRATCH/run
  unset XDG_STATE_HOME XDG_CONFIG_HOME
  mkdir -p "$SCRATCH/bin" "$HOME"
  stub fc-list "echo 'Noto Sans Mono,Noto Sans Mono Regular'; seq 100000 | sed 's/^/Family /'"
  ln -s "$REPO_ROOT/src/install/bin/nova-home" "$SCRATCH/bin/nova-home"
  export PATH="$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH"
  config=$HOME/.config/fontconfig/conf.d/50-nova-monospace.conf
  kept=$HOME/.local/state/nova/look/fonts.conf
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

toml() { cat "$HOME/.config/nova/shell.toml"; }

@test "a font is the shell's at once, and in Nova's session everybody's who asks for monospace" {
  nova-font-set 'Noto Sans Mono'
  [ "$(toml)" = $'[font]\nfamily = "Noto Sans Mono"' ]
  # The user's own file names one that is there only while Nova runs.
  grep -Fq "$XDG_RUNTIME_DIR/nova/look/fonts.conf</include>" "$config"
  grep -Fq '<string>Noto Sans Mono</string></edit>' "$kept"
  command -v fc-match >/dev/null || needs fc-match
  printf '<fontconfig><include>%s</include></fontconfig>' "$config" >"$SCRATCH/fonts.conf"
  asked() { FONTCONFIG_FILE=$SCRATCH/fonts.conf fc-pattern --config monospace family; }
  [[ $(asked) != *Noto* ]]
  mkdir -p "$XDG_RUNTIME_DIR/nova"
  ln -s "${kept%/*}" "$XDG_RUNTIME_DIR/nova/look"
  [[ $(asked) == *'"Noto Sans Mono"'* ]]
}

@test "what the user's file held comes back" {
  mkdir -p "${config%/*}"
  echo theirs >"$config"
  nova-font-set 'Noto Sans Mono'
  nova-font-set 'Family 7'
  grep -Fq /nova/look/fonts.conf "$config"
  nova-home restore
  [ "$(<"$config")" = theirs ]
}

@test "without a way to give the user's file back, it is left alone" {
  rm "$SCRATCH/bin/nova-home"
  stub nova-home 'exit 1'
  run nova-font-set 'Noto Sans Mono'
  [ "$status" -eq 0 ]
  [[ $output == *"was left alone"* ]]
  [ ! -e "$config" ]
  [ "$(nova-font-key family)" = '"Noto Sans Mono"' ]
}

@test "a family fontconfig does not list is refused, and nothing is written" {
  run nova-font-set 'Noto Sans'
  [ "$status" -eq 1 ]
  [[ $output == *"no font family named 'Noto Sans'"* ]]
  [ ! -e "$kept" ] && [ ! -e "$HOME/.config" ]
}

@test "a family with &, <, > or quotes in its name is written as XML and TOML have it" {
  stub fc-list "echo 'Fira & <\"Mono\">'"
  nova-font-set 'Fira & <"Mono">'
  grep -Fq '<string>Fira &amp; &lt;"Mono"&gt;</string></edit>' "$kept"
  [ "$(toml)" = $'[font]\nfamily = "Fira & <\\"Mono\\">"' ]
  command -v xmllint >/dev/null || needs xmllint
  xmllint --nonet --noout "$kept" "$config"
}
