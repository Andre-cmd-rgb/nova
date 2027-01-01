# shellcheck shell=bash disable=SC2034 # the tests use what is only set here
# A home with Nova's look in it, as the scripts of theme/apps/desktop leave it,
# for the tests beside this folder. Loaded after test_helper.

desktop=$REPO_ROOT/theme/apps/desktop

# The home, its folders and the session's environment. The system's themes and
# icons are the real ones, where they are installed.
look_home() {
  export HOME=$SCRATCH/home XDG_STATE_HOME=$SCRATCH/home/.local/state XDG_CONFIG_HOME=$SCRATCH/home/.config
  export XDG_CONFIG_DIRS=/etc/xdg XDG_DATA_DIRS=/usr/local/share:/usr/share
  state=$XDG_STATE_HOME/nova look=$XDG_STATE_HOME/nova/look theme=$XDG_STATE_HOME/nova/current/theme
  live=$XDG_RUNTIME_DIR/nova/look
  mkdir -p "$theme" "$look" "$XDG_CONFIG_HOME" "$XDG_RUNTIME_DIR/nova" "$SCRATCH/bin"
  ln -sfn "$look" "$live"
  export PATH=$SCRATCH/bin:$REPO_ROOT/src/cli/bin:$PATH
  export PATH=$PATH:$REPO_ROOT/src/install/bin
  command -v nova-home >/dev/null || home_keeper
}

# What nova-home does for this (src/install/bin/nova-home), where it is not built yet.
home_keeper() {
  cat >"$SCRATCH/bin/nova-home" <<'NOVA_HOME'
#!/bin/bash
list=$XDG_STATE_HOME/nova/home.list
case $1 in
  list) cat "$list" 2>/dev/null || true ;;
  adopt | put)
    [[ -e $2 ]] && echo "changed $2" >>"$list" || echo "added $2" >>"$list"
    mkdir -p "${2%/*}"
    [[ $1 == adopt ]] || { cat >"$2.new" && mv "$2.new" "$2"; }
    ;;
esac
NOVA_HOME
  chmod +x "$SCRATCH/bin/nova-home"
}

# The theme's folder, rendered by Nova's engine.
render() { # palette
  local engine=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/release/nova-theme
  [[ -x $engine ]] || needs "nova-theme, built"
  rm -rf "${theme:?}"
  mkdir -p "$theme"
  cp "$REPO_ROOT/theme/palettes/$1/colors.toml" "$theme"
  "$engine" render "$theme" "$REPO_ROOT"/theme/templates/*.tpl
  "$engine" color --all | sed -E 's/^([^\t]+)\t(.*)$/\1 = "\2"/' >"$SCRATCH/colors.toml"
  mv "$SCRATCH/colors.toml" "$theme/colors.toml"
}

# GTK's settings as the session has them, but for where the defaults are.
settings_profile() {
  mkdir -p "$SCRATCH/nova/dconf"
  dconf compile "$SCRATCH/nova/dconf/defaults" "$desktop/dconf.d"
  sed "s|/usr/share/nova|$SCRATCH/nova|" "$desktop/dconf.profile" >"$SCRATCH/nova/dconf/profile"
  export DCONF_PROFILE=$SCRATCH/nova/dconf/profile
}

apply() { # [script...]: every app's, or these
  local script
  (($#)) || set -- gtk qt terminals
  for script; do "$desktop/$script" "$theme"; done
}
