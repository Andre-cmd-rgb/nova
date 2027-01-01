# A home with a theme in use, for the tests of theme/apps/web. Load after
# test_helper.

APPS=$REPO_ROOT/theme/apps/web

web_setup() {
  setup_scratch
  export HOME=$SCRATCH/home XDG_CONFIG_HOME=$SCRATCH/home/.config XDG_STATE_HOME=$SCRATCH/home/.local/state
  export XDG_CURRENT_DESKTOP=Nova:Hyprland
  unset T3CODE_HOME CLAUDE_CONFIG_DIR
  THEME=$XDG_STATE_HOME/nova/current/theme
  mkdir -p "$THEME" "$XDG_CONFIG_HOME" "$SCRATCH/bin"
  ln -s "$REPO_ROOT/src/install/bin/nova-home" "$SCRATCH/bin/nova-home"
  export PATH=$SCRATCH/bin:$PATH
}

# The theme in use becomes one of Nova's, rendered as nova-theme does.
use_theme() { # name
  local engine=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/release/nova-theme
  [[ -x $engine ]] || needs nova-theme
  rm -f "$THEME"/* # a file that is there is the theme's own, and stays
  cp "$REPO_ROOT/theme/palettes/$1/colors.toml" "$THEME/colors.toml"
  "$engine" render "$THEME" "$REPO_ROOT"/theme/templates/{firefox-chrome.css,firefox-content.css,vscode-theme.json,zed.json,t3code.json,claude.json}.tpl
  # The palette as nova-theme leaves it there, every colour resolved.
  "$engine" color --file "$THEME/colors.toml" --all | sed -E 's/^([^\t]+)\t(.*)$/\1 = "\2"/' >"$SCRATCH/colors.toml"
  mv "$SCRATCH/colors.toml" "$THEME/colors.toml"
}
