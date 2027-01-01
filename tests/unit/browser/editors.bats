#!/usr/bin/env bats

# VS Code and its kin, Zed, T3 Code and Claude Code in the theme's colours
# (theme/apps/web): what each finds in its folders during Nova's session, and
# after it.

load ../test_helper
load helper

setup() {
  web_setup
  use_theme tokyo-night
  EXT=$HOME/.vscode/extensions
  OURS=$EXT/nova.nova-theme-1.0.0
  T3=$HOME/.t3/userdata
}

teardown() { teardown_scratch; }

vscode_home() {
  mkdir -p "$EXT" "$XDG_CONFIG_HOME/Code/User"
  printf '[{"identifier":{"id":"a.b"},"version":"1.2.3","relativeLocation":"a.b-1.2.3"}]\n' >"$EXT/extensions.json"
  printf '{\n  // mine\n  "editor.fontSize": 14\n}\n' >"$XDG_CONFIG_HOME/Code/User/settings.json"
}

@test "where no app is installed, nothing is made" {
  for app in "$APPS"/*; do "$app" "$THEME"; "$app"; done
  [ -z "$(ls -A "$HOME" | grep -vxE '\.config|\.local')" ]
  [ -z "$(ls -A "$XDG_CONFIG_HOME")" ]
}

@test "in another desktop, nothing is made" {
  vscode_home
  mkdir -p "$XDG_CONFIG_HOME/zed" "$T3"
  before=$(find "$EXT" "$XDG_CONFIG_HOME" "$T3" | sort)
  for app in vscode zed t3code; do XDG_CURRENT_DESKTOP=KDE "$APPS/$app" "$THEME"; done
  [ "$(find "$EXT" "$XDG_CONFIG_HOME" "$T3" | sort)" = "$before" ]
}

@test "every palette fills every template, and each is JSON where its app reads JSON" {
  for palette in "$REPO_ROOT"/theme/palettes/*/; do
    use_theme "$(basename "$palette")"
    fails grep -n '{{' "$THEME"/*.{css,json}
    for file in "$THEME"/*.json; do jq -e . "$file" >/dev/null; done
    # Whole colours, where a key with no value would leave a hole.
    fails grep -nE '"#[0-9a-f]*[^0-9a-fA-F"][^"]*"|: *"" *[,}]' "$THEME/zed.json" "$THEME/t3code.json"
  done
}

@test "VS Code gets the theme as its default, and the person's settings are not touched" {
  vscode_home
  settings=$(cat "$XDG_CONFIG_HOME/Code/User/settings.json")
  "$APPS/vscode" "$THEME"
  cmp "$OURS/theme.json" "$THEME/vscode-theme.json"
  [ "$(jq -r '[.contributes.themes[] | .label, .uiTheme, ._watch] | map(tostring) | join(" ")' "$OURS/package.json")" = \
    'Nova Dark vs-dark true Nova Light vs true' ]
  [ "$(jq -r '.contributes.configurationDefaults["window.autoDetectColorScheme"]' "$OURS/package.json")" = true ]
  [ "$(jq -r 'map(.identifier.id) | join(" ")' "$EXT/extensions.json")" = 'a.b nova.nova-theme' ]
  [ "$(jq -r '.[1].location.path' "$EXT/extensions.json")" = "$OURS" ]
  [ "$(cat "$XDG_CONFIG_HOME/Code/User/settings.json")" = "$settings" ]

  # Another theme changes the one file that an open window watches.
  touch -d '2020-01-01' "$EXT/extensions.json" "$OURS"/*.json
  use_theme gruvbox
  "$APPS/vscode" "$THEME"
  cmp "$OURS/theme.json" "$THEME/vscode-theme.json"
  [ "$(stat -c %Y "$EXT/extensions.json" "$OURS/package.json" | sort -u)" = "$(date -d '2020-01-01' +%s)" ]
}

@test "a theme named in VS Code's settings wins" {
  vscode_home
  "$APPS/vscode" "$THEME"
  printf '{\n  "workbench.colorTheme": "Monokai"\n}\n' >"$XDG_CONFIG_HOME/Code/User/settings.json"
  touch -d '2020-01-01' "$EXT/extensions.json"
  "$APPS/vscode" "$THEME"
  [ "$(jq '.contributes.configurationDefaults' "$OURS/package.json")" = null ]
  # Newer, or VS Code would go by the package.json it remembers.
  [ "$(stat -c %Y "$EXT/extensions.json")" -gt "$(date -d '2020-01-02' +%s)" ]

  # Also on one line, after a path; but not where it is switched off.
  printf '{"files.exclude": {"**/build": true}, "workbench.colorTheme": "Monokai"}' >"$XDG_CONFIG_HOME/Code/User/settings.json"
  "$APPS/vscode" "$THEME"
  [ "$(jq '.contributes.configurationDefaults' "$OURS/package.json")" = null ]
  printf '{\n  // "workbench.colorTheme": "Monokai"\n}\n' >"$XDG_CONFIG_HOME/Code/User/settings.json"
  "$APPS/vscode" "$THEME"
  [ "$(jq '.contributes.configurationDefaults' "$OURS/package.json")" != null ]
}

# What the App Center installs: it keeps its extensions and settings in
# ~/.var/app, and had VS Code's own blue there.
@test "VS Code and VSCodium from Flathub get the theme too, and go by their own settings" {
  code=$HOME/.var/app/com.visualstudio.code codium=$HOME/.var/app/com.vscodium.codium
  mkdir -p "$code"/{data/vscode/extensions,config/Code/User} "$codium"/{data/codium/extensions,config/VSCodium/User}
  echo '[]' | tee "$code/data/vscode/extensions/extensions.json" >"$codium/data/codium/extensions/extensions.json"
  echo '{ "workbench.colorTheme": "Monokai" }' >"$codium/config/VSCodium/User/settings.json"
  "$APPS/vscode" "$THEME"
  ours=$code/data/vscode/extensions/nova.nova-theme-1.0.0
  cmp "$ours/theme.json" "$THEME/vscode-theme.json"
  [ "$(jq -r '.[0].location.path' "$code/data/vscode/extensions/extensions.json")" = "$ours" ]
  [ "$(jq '.contributes.configurationDefaults' "$ours/package.json")" != null ]
  [ "$(jq '.contributes.configurationDefaults' "$codium/data/codium/extensions/nova.nova-theme-1.0.0/package.json")" = null ]
  "$APPS/vscode"
  [ "$(cat "$code/data/vscode/extensions/extensions.json")" = '[]' ]
  [ ! -e "$ours" ]
}

# nova-web-new.path starts the theme as an editor is opened for the first time.
@test "every folder of an editor is watched for its first extension" {
  while IFS='|' read -r folder _; do
    grep -qxF "PathChanged=%h/$folder/extensions/extensions.json" "$REPO_ROOT/data/browser/nova-web-new.path"
  done < <(sed -n "/^done <<'EOF'\$/,/^EOF\$/{/|/p}" "$APPS/vscode")
}

@test "VS Code's list keeps its mode, and stays a link where it is one" {
  vscode_home
  mkdir "$HOME/dotfiles"
  mv "$EXT/extensions.json" "$HOME/dotfiles/code.json"
  chmod 640 "$HOME/dotfiles/code.json"
  ln -s "$HOME/dotfiles/code.json" "$EXT/extensions.json"
  before=$(cat "$HOME/dotfiles/code.json")
  "$APPS/vscode" "$THEME"
  [ "$(jq length "$HOME/dotfiles/code.json")" -eq 2 ]
  "$APPS/vscode"
  [ "$(readlink "$EXT/extensions.json")" = "$HOME/dotfiles/code.json" ]
  [ "$(cat "$HOME/dotfiles/code.json")" = "$before" ]
  [ "$(stat -c %a "$HOME/dotfiles/code.json")" = 640 ]
}

@test "uninstalled in VS Code, the theme stays out, until nova-home takes its folder away" {
  vscode_home
  list=$(cat "$EXT/extensions.json")
  "$APPS/vscode" "$THEME"
  printf '%s\n' "$list" >"$EXT/extensions.json" # as VS Code does it
  "$APPS/vscode" "$THEME"
  "$APPS/vscode"
  use_theme gruvbox
  "$APPS/vscode" "$THEME"
  [ "$(cat "$EXT/extensions.json")" = "$list" ]
  nova-home restore
  [ ! -e "$OURS" ]

  # The list comes with the person's first extension: that is no refusal.
  rm "$EXT/extensions.json"
  "$APPS/vscode" "$THEME"
  printf '%s\n' "$list" >"$EXT/extensions.json"
  "$APPS/vscode" "$THEME"
  [ "$(jq length "$EXT/extensions.json")" -eq 2 ]
}

@test "extensions that may not be changed do not keep the other editors from the theme" {
  vscode_home
  mkdir -p "$HOME/.vscode-oss/extensions"
  chmod 500 "$EXT"
  "$APPS/vscode" "$THEME"
  chmod 700 "$EXT"
  [ ! -e "$OURS" ]
  [ -s "$HOME/.vscode-oss/extensions/nova.nova-theme-1.0.0/theme.json" ]
}

@test "VS Code's list of extensions is left alone where it does not parse, and is as it was after the session" {
  vscode_home
  list=$(cat "$EXT/extensions.json")
  "$APPS/vscode" "$THEME"
  "$APPS/vscode"
  [ "$(cat "$EXT/extensions.json")" = "$list" ]
  [ "$(ls -A "$EXT")" = extensions.json ]
  # And back at the next login.
  "$APPS/vscode" "$THEME"
  [ "$(jq length "$EXT/extensions.json")" -eq 2 ]
  "$APPS/vscode"

  printf '[{"broken"' >"$EXT/extensions.json"
  "$APPS/vscode" "$THEME"
  "$APPS/vscode"
  [ "$(cat "$EXT/extensions.json")" = '[{"broken"' ]
}

@test "Zed gets the theme, chosen below the person's own settings, for the session" {
  mkdir -p "$XDG_CONFIG_HOME/zed"
  echo '{ "vim_mode": true }' >"$XDG_CONFIG_HOME/zed/settings.json"
  "$APPS/zed" "$THEME"
  cmp "$XDG_CONFIG_HOME/zed/themes/nova.json" "$THEME/zed.json"
  [ "$(jq -r .theme "$XDG_CONFIG_HOME/zed/global_settings.json")" = "$(jq -r '.themes[0].name' "$THEME/zed.json")" ]
  "$APPS/zed"
  [ "$(find "$XDG_CONFIG_HOME/zed" -type f)" = "$XDG_CONFIG_HOME/zed/settings.json" ]

  # Settings another tool put there stay.
  echo '{ "theme": "One Dark" }' >"$XDG_CONFIG_HOME/zed/global_settings.json"
  "$APPS/zed" "$THEME"
  "$APPS/zed"
  [ "$(cat "$XDG_CONFIG_HOME/zed/global_settings.json")" = '{ "theme": "One Dark" }' ]
}

@test "T3 Code gets the theme for light and for dark, chosen once, for the session" {
  mkdir -p "$T3"
  printf '{\n  "other": 1\n}\n' >"$T3/settings.json"
  "$APPS/t3code" "$THEME"
  [ "$(jq -r .appearance "$T3/themes/nova.json")" = dark ]
  [ "$(jq -c .variants.light "$T3/themes/nova.json")" = "$(jq -c .colors "$THEME/t3code.json")" ]
  [ ! -L "$T3/themes/nova.json" ]
  [ "$(jq -r '[.other, .defaultTheme, .defaultAppearance] | join(" ")' "$T3/settings.json")" = '1 nova system' ]
  [[ $(jq -r .defaultThemeSetAt "$T3/settings.json") == 20*Z ]]

  # T3 Code's own theme, chosen there: an empty name, and when.
  printf '{\n  "defaultTheme": "",\n  "defaultThemeSetAt": "2027-01-01T00:00:00.000Z"\n}\n' >"$T3/settings.json"
  before=$(cat "$T3/settings.json")
  "$APPS/t3code" "$THEME"
  [ "$(cat "$T3/settings.json")" = "$before" ]
  "$APPS/t3code"
  [ -z "$(ls -A "$T3/themes")" ]
}

@test "T3 Code's settings that do not parse are left alone" {
  mkdir -p "$T3"
  printf '{ "defaultTheme": ' >"$T3/settings.json"
  "$APPS/t3code" "$THEME"
  [ "$(cat "$T3/settings.json")" = '{ "defaultTheme": ' ]
  [ -s "$T3/themes/nova.json" ]
}

@test "the editors' text reads on what it is drawn on, in every palette" {
  for palette in "$REPO_ROOT"/theme/palettes/*/; do
    use_theme "$(basename "$palette")"
    run python3 "$BATS_TEST_DIRNAME/contrast.py" "$THEME"
    echo "$palette: $output"
    [ "$status" -eq 0 ]
  done
}

@test "Claude Code is offered the theme" {
  mkdir -p "$HOME/.claude"
  "$APPS/claude" "$THEME"
  cmp "$HOME/.claude/themes/nova.json" "$THEME/claude.json"
}

@test "a theme of the person's own called nova.json stays theirs, in the session and after it" {
  for dir in "$XDG_CONFIG_HOME/zed" "$T3" "$HOME/.claude"; do write_file "$dir/themes/nova.json" '{ "mine": true }'; done
  for app in zed t3code claude; do "$APPS/$app" "$THEME"; "$APPS/$app"; done
  for dir in "$XDG_CONFIG_HOME/zed" "$T3" "$HOME/.claude"; do [ "$(cat "$dir/themes/nova.json")" = '{ "mine": true }' ]; done
  [ ! -e "$XDG_CONFIG_HOME/zed/global_settings.json" ]
}

@test "Zed, T3 Code and Claude Code follow the next theme, wherever their folders are said to be" {
  export XDG_CONFIG_HOME=$HOME/.config/ T3CODE_HOME=$HOME/.t3/ CLAUDE_CONFIG_DIR=$HOME/.claude/
  mkdir -p "$HOME/.config/zed" "$T3" "$HOME/.claude"
  for app in zed t3code claude; do "$APPS/$app" "$THEME"; done
  use_theme gruvbox
  for app in zed t3code claude; do "$APPS/$app" "$THEME"; done
  cmp "$HOME/.config/zed/themes/nova.json" "$THEME/zed.json"
  cmp "$HOME/.claude/themes/nova.json" "$THEME/claude.json"
  [ "$(jq -c .colors "$T3/themes/nova.json")" = "$(jq -c .colors "$THEME/t3code.json")" ]
}

@test "nova-home takes it all out again" {
  vscode_home
  mkdir -p "$XDG_CONFIG_HOME/zed" "$T3" "$HOME/.claude"
  printf '{\n  "other": 1\n}\n' >"$T3/settings.json"
  tree() { (cd "$HOME" && find .vscode .config .t3 .claude -type f -exec md5sum {} + -o -type d -print | sort -k2); }
  before=$(tree)
  for app in vscode zed t3code claude; do "$APPS/$app" "$THEME"; done
  for app in vscode zed t3code claude; do "$APPS/$app"; done
  nova-home restore
  [ "$(tree)" = "$before" ]
}

@test "nova remove stops what would put the look back, and starts it again where Nova stays" {
  stub() { printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1" && chmod +x "$SCRATCH/bin/$1"; }
  stub systemctl "echo \"\$*\" >>'$SCRATCH/calls'"
  stub sudo "echo sudo >>'$SCRATCH/calls'; exit 1"
  stub pacman 'case $1 in -Qi) printf "Name : nova\nURL : https://github.com/Andre-cmd-rgb/nova\nDepends On : None\n" ;; -Rsu) echo nova ;; esac'
  run "$REPO_ROOT/src/cli/bin/nova-remove" --yes
  [ "$status" -eq 1 ]
  [[ $output == *"Nothing was changed"* ]]
  [ "$(cat "$SCRATCH/calls")" = '--user stop nova-web-new.path nova-web-new.service
sudo
--user start nova-web-new.path' ]
}
