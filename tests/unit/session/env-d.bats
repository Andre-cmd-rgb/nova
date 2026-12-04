#!/usr/bin/env bats

# The files Nova puts in uwsm's env.d, as `make install` lays them out
# (install_tree). uwsm's prepare-env.sh sources each with IFS=':'
# (in_each_config_dir_reversed), and one that fails there stops it before
# its mark: the session never starts. 10-nova did, for every account with a
# locale.conf, once it split a variable's list of names. Each file runs to
# its end under that IFS as under the default one, with the account's
# locale.conf and without, and leaves the same environment.

load ../test_helper

setup_file() {
  export ROOT=$BATS_FILE_TMPDIR/root
  install_tree "$ROOT"
}

setup() {
  setup_scratch
  export HOME=$SCRATCH/home
  mkdir -p "$HOME/.config" "$SCRATCH/bin" "$SCRATCH/share/uwsm/env.d" "$SCRATCH/xdg"
  # The locales made here, as `locale -a` lists them.
  printf '#!/bin/sh\nprintf "C\\nC.utf8\\nPOSIX\\nen_GB.utf8\\nit_IT.utf8\\n"\n' >"$SCRATCH/bin/locale"
  # uwsm asks systemd whether xdg-user-dirs runs; it does, so uwsm runs no
  # xdg-user-dirs-update of its own.
  printf '#!/bin/sh\nexit 0\n' >"$SCRATCH/bin/systemctl"
  chmod +x "$SCRATCH"/bin/*
  # Each file as installed, with the tree's programs for /usr/lib/nova's.
  local file
  for file in "$ROOT"/usr/share/uwsm/env.d/*; do
    sed "s|/usr/lib/nova/|$ROOT/usr/lib/nova/|g" "$file" >"$SCRATCH/share/uwsm/env.d/${file##*/}"
  done
}

teardown() { teardown_scratch; }

# <file> sourced by sh as a login has it, with IFS=<ifs> first ("default":
# as sh starts): the environment it leaves in <out>, sorted, and its errors
# in <out>.err. Fails where sh does not get past it.
sourced() { # ifs file out
  env -i HOME="$HOME" PATH="$SCRATCH/bin:/usr/bin" SHELL=/bin/bash LANG=en_US.UTF-8 XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
    sh -c '[ "$1" = default ] || IFS=$1; . "$2"; echo past >&2; env' _ "$1" "$2" >"$3.env" 2>"$3.err" || return 1
  grep -qx past "$3.err" || return 1
  LC_ALL=C sort "$3.env" >"$3"
}

@test "every file Nova puts in uwsm's env.d runs to its end with IFS=':', as uwsm sources it, and leaves what it leaves with the default IFS" {
  local file conf files=()
  for file in "$SCRATCH"/share/uwsm/env.d/*; do files+=("${file##*/}"); done
  [[ " ${files[*]} " == *" 10-nova "* ]]
  for conf in none fixture; do
    rm -f "$HOME/.config/locale.conf"
    [ "$conf" = none ] || cp "$BATS_TEST_DIRNAME/fixtures/locale.conf" "$HOME/.config/locale.conf"
    for file in "${files[@]}"; do
      sourced default "$SCRATCH/share/uwsm/env.d/$file" "$SCRATCH/default" || { cat "$SCRATCH/default.err"; false; }
      sourced : "$SCRATCH/share/uwsm/env.d/$file" "$SCRATCH/colon" || { echo "$file, $conf: sh stopped"; cat "$SCRATCH/colon.err"; false; }
      diff "$SCRATCH/default" "$SCRATCH/colon" || { echo "$file, $conf: not the same"; false; }
    done
  done
  # 10-nova with the file: its locale, under either. And without: the login's.
  cp "$BATS_TEST_DIRNAME/fixtures/locale.conf" "$HOME/.config/locale.conf"
  sourced : "$SCRATCH/share/uwsm/env.d/10-nova" "$SCRATCH/colon"
  grep -qx LANG=it_IT.UTF-8 "$SCRATCH/colon"
  grep -qx LC_TIME=en_GB.UTF-8 "$SCRATCH/colon"
  rm "$HOME/.config/locale.conf"
  sourced : "$SCRATCH/share/uwsm/env.d/10-nova" "$SCRATCH/colon"
  grep -qx LANG=en_US.UTF-8 "$SCRATCH/colon"
}

@test "uwsm's own prepare-env.sh reads Nova's env files to its mark, and the session gets the account's locale" {
  local prepare=/usr/lib/uwsm/prepare-env.sh plugin=/usr/share/uwsm/plugins/hyprland.sh vars plugins=()
  if [[ ! -f $prepare ]]; then
    # CI asks for every test (NOVA_STRICT_TESTS): there a skip would pass
    # what was never run, as it did before CI installed uwsm.
    [[ -z ${NOVA_STRICT_TESTS:-} ]] || { echo "uwsm is missing: $prepare" >&2; return 1; }
    skip "needs uwsm's prepare-env.sh"
  fi
  [[ ! -f $plugin ]] || plugins=("$plugin")
  cp "$BATS_TEST_DIRNAME/fixtures/locale.conf" "$HOME/.config/locale.conf"
  # The vars file as uwsm writes it (main.py's aux_vars, its __OIFS__ a
  # space, a tab and a newline); prepare-env.sh takes it away.
  vars=$SCRATCH/vars
  printf '%s\n' __SELF_NAME__=uwsm __WM_ID__=hyprland __WM_ID_UNIT_STRING__=hyprland __WM_BIN_ID__=hyprland \
    __WM_DESKTOP_NAMES__=Hyprland __WM_FIRST_DESKTOP_NAME__=Hyprland __WM_DESKTOP_NAMES_EXCLUSIVE__=false \
    __LOAD_PROFILE__=false >"$vars"
  printf '__OIFS__=" \t\n"\n__RANDOM_MARK__=nova0mark\nIN_UWSM_ENV_PRELOADER=true\n' >>"$vars"
  env -i HOME="$HOME" PATH="$SCRATCH/bin:/usr/bin" SHELL=/bin/bash LANG=en_US.UTF-8 XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
    XDG_CONFIG_HOME="$HOME/.config" XDG_CONFIG_DIRS="$SCRATCH/xdg" XDG_DATA_DIRS="$SCRATCH/share" \
    sh "$prepare" "$vars" "${plugins[@]}" >"$SCRATCH/out" 2>"$SCRATCH/err" || { cat "$SCRATCH/err"; false; }
  # What uwsm reads: the environment after the mark, a NUL after each.
  grep -q 'Sourcing environment file ".*/env.d/10-nova"' "$SCRATCH/out"
  grep -aq nova0mark "$SCRATCH/out" || { cat "$SCRATCH/out" "$SCRATCH/err"; false; }
  sed -z '1s/^.*nova0mark//' "$SCRATCH/out" | tr '\0' '\n' >"$SCRATCH/env"
  grep -qx LANG=it_IT.UTF-8 "$SCRATCH/env"
  grep -qx LC_TIME=en_GB.UTF-8 "$SCRATCH/env"
  grep -qx NOVA_PATH=/usr/share/nova "$SCRATCH/env"
}
