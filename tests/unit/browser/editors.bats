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

@test "T3 Code's text reads on what it is drawn on, in every palette" {
  for palette in "$REPO_ROOT"/theme/palettes/*/; do
    use_theme "$(basename "$palette")"
    run python3 - "$THEME/t3code.json" <<'PY'
import json, sys
colors = json.load(open(sys.argv[1]))["colors"]
pairs = """text canvas 4.5|text surfaceRaised 4.5|text secondary 4.5|textMuted canvas 4.5|textMuted surfaceRaised 4.5
toolbarForeground toolbar 4.5|mutedForeground muted 4.5|placeholder surfaceRaised 4.5|iconMuted canvas 3|focus canvas 3
accentForeground accent 4.5|messageForeground messageSurface 4.5|messageActionForeground messageAction 4.5
errorForeground errorSurface 4.5|warningForeground warningSurface 4.5|updateForeground updateSurface 4.5
codeForeground codeBackground 4.5|searchMatchActiveForeground searchMatchActiveBackground 4.5
sidebarForeground sidebar 4.5|sidebarForeground sidebarRowSelected 4.5|sidebarMutedForeground sidebar 4.5
terminalForeground terminalBackground 4.5|terminalCursor terminalBackground 3"""
def light(name):
    part = [int(colors[name][i:i + 2], 16) / 255 for i in (1, 3, 5)]
    part = [c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4 for c in part]
    return 0.2126 * part[0] + 0.7152 * part[1] + 0.0722 * part[2]
bad = 0
for pair in pairs.replace("\n", "|").split("|"):
    text, ground, floor = pair.split()
    a, b = sorted((light(text), light(ground)))
    if (b + 0.05) / (a + 0.05) < float(floor) - 0.05:
        bad = 1
        print(f"{text} on {ground}: {(b + 0.05) / (a + 0.05):.2f}")
sys.exit(bad)
PY
    echo "$palette: $output"
    [ "$status" -eq 0 ]
  done
}

@test "Claude Code is offered the theme" {
  mkdir -p "$HOME/.claude"
  "$APPS/claude" "$THEME"
  cmp "$HOME/.claude/themes/nova.json" "$THEME/claude.json"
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
