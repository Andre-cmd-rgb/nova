#!/usr/bin/env bats

# The welcome's command, and that the docs and the website say what is so.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home" CALLS="$SCRATCH/calls" NOVA_SESSIONS="$SCRATCH/share"
  unset XDG_STATE_HOME XDG_CONFIG_HOME
  mkdir -p "$HOME" "$SCRATCH/bin"
  printf '#!/bin/bash\necho "$*" >>"$CALLS"\necho "${SHELL_ANSWER:-ok}"\n' >"$SCRATCH/bin/nova-shell"
  printf '#!/bin/bash\n' >"$SCRATCH/bin/sleep"
  printf '#!/bin/bash\necho "${WAYLAND_DISPLAY-none} ${DISPLAY-none}" >>"$SCRATCH/bookmarks"; exit 1\n' >"$SCRATCH/bin/xdg-user-dirs-gtk-update"
  chmod +x "$SCRATCH"/bin/*
  export PATH="$SCRATCH/bin:$PATH"
}

teardown() { teardown_scratch; }

welcome() { "$REPO_ROOT/src/cli/bin/nova-welcome" "$@"; }

@test "the first login opens the welcome, and no login after it" {
  run welcome first
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = 'shell summon nova.welcome {}' ]
  run welcome first
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$CALLS")" -eq 1 ]
  # Asked for, it opens all the same.
  run welcome
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$CALLS")" -eq 2 ]
}

# Without a display, or it would ask about folders in another language.
@test "the first login gives Files its folders at the side, and no login after it does" {
  export WAYLAND_DISPLAY=wayland-1 DISPLAY=:1
  welcome first
  welcome first
  welcome
  [ "$(cat "$SCRATCH/bookmarks")" = "none none" ]
}

@test "a welcome that could not be shown is shown at the next login" {
  SHELL_ANSWER=unknown run welcome first
  [ "$status" -eq 1 ]
  [ "$output" = "nova-welcome: could not open the welcome; run nova restart shell, and try again" ]
  : >"$CALLS"
  run welcome first
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$CALLS")" -eq 1 ]
}

@test "the first login's welcome waits for a shell that is still starting" {
  cat >"$SCRATCH/bin/nova-shell" <<'EOF'
#!/bin/bash
echo "$*" >>"$CALLS"
if (($(wc -l <"$CALLS") < 4)); then
  echo "nova-shell: the shell is not running" >&2
  exit 1
fi
echo ok
EOF
  run welcome first
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  [ "$(wc -l <"$CALLS")" -eq 4 ]
  [ -e "$HOME/.local/state/nova/welcomed" ]
}

@test "the computer's other desktops are named as people know them, Nova and its Hyprland left out" {
  run welcome others
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  mkdir -p "$NOVA_SESSIONS"/{wayland-sessions,xsessions}
  for entry in "wayland-sessions/nova|Nova" "wayland-sessions/hyprland|Hyprland" "wayland-sessions/hyprland-uwsm|Hyprland (uwsm-managed)" \
    "wayland-sessions/plasma|Plasma (Wayland)" "xsessions/plasmax11|Plasma (X11)" "wayland-sessions/cosmic|COSMIC"; do
    printf '[Desktop Entry]\nName=%s\nName[it]=Altro\nExec=true\n' "${entry#*|}" >"$NOVA_SESSIONS/${entry%|*}.desktop"
  done
  run welcome others
  [ "$output" = $'COSMIC\nKDE Plasma' ]
  # Somebody's own Hyprland, which has settings.
  mkdir -p "$HOME/.config/hypr"
  run welcome others
  [ "$output" = $'COSMIC\nHyprland\nKDE Plasma' ]
}

@test "docs/keys.md lists the keys Nova binds" {
  "$REPO_ROOT/docs/keys.sh" >"$SCRATCH/keys.md"
  [ "$(grep -c '^| ' "$SCRATCH/keys.md")" -gt 40 ]
  diff "$REPO_ROOT/docs/keys.md" "$SCRATCH/keys.md" || {
    echo "Run docs/keys.sh --write, or take the lines above."
    return 1
  }
}

# Super+Shift+B, whichever way round.
sorted_keys() {
  local keys
  while read -r keys; do tr + '\n' <<<"$keys" | sort | paste -sd+; done
}

@test "every key the docs and the website name is one that Nova binds" {
  "$REPO_ROOT/docs/keys.sh" --list | sorted_keys | sort -u >"$SCRATCH/bound"
  {
    cat "$REPO_ROOT"/README.md "$REPO_ROOT"/docs/{using,themes,apps,faq}.md
    sed '/^<!-- keys -->$/q' "$REPO_ROOT/docs/keys.md"
    sed 's|</kbd> *<kbd>|+|g' "$REPO_ROOT/site/index.html"
  } | grep -oE '\b(Super(\+[A-Za-z0-9]+)+|Alt\+Print)\b' | sort -u |
    sed 's/comma$/,/; s/arrows$/←/' | sorted_keys | sort -u >"$SCRATCH/named"
  [ "$(wc -l <"$SCRATCH/named")" -gt 20 ]
  run comm -13 "$SCRATCH/bound" "$SCRATCH/named"
  [ "$output" = "" ] || { echo "no key of Nova's: $output"; return 1; }
}

@test "every nova command the docs and the website name is one that Nova has" {
  {
    git -C "$REPO_ROOT" ls-files 'src/*/nova-*' | sed 's|.*/||'
    sed -n 's/^name = "\(nova-.*\)"/\1/p' "$REPO_ROOT"/src/*/Cargo.toml "$REPO_ROOT"/src/*/*/Cargo.toml
  } | sort -u >"$SCRATCH/helpers"
  cat "$REPO_ROOT"/README.md "$REPO_ROOT"/docs/*.md "$REPO_ROOT/site/index.html" |
    grep -oP '(^|`|<code>)nova \K[a-z]+( [a-z]+){0,2}' | sort -u >"$SCRATCH/named"
  [ "$(wc -l <"$SCRATCH/named")" -gt 12 ]
  # As src/cli/nova does: the longest helper its words spell.
  local words name missing=''
  while read -r words; do
    name=nova-${words// /-}
    until grep -qxF -- "$name" "$SCRATCH/helpers"; do
      name=${name%-*}
      [[ $name != nova ]] || { missing+="nova $words"$'\n'; break; }
    done
  done <"$SCRATCH/named"
  [ "$missing" = "" ] || { echo "no command of Nova's: $missing"; return 1; }
}

@test "the links and pictures of the docs and the website lead somewhere" {
  local file link bad=0
  "$REPO_ROOT/site/build" "$SCRATCH/site"
  while IFS=$'\t' read -r file link; do
    [[ -e $(dirname "$file")/${link%%#*} ]] || { echo "${file#"$REPO_ROOT/"}: $link"; bad=1; }
  done < <(
    for file in "$REPO_ROOT"/README.md "$REPO_ROOT"/docs/*.md "$SCRATCH/site/index.html"; do
      grep -oP '(\]\(|(src|href)=")\K[^)"#][^)"]*' "$file" | grep -v '^https:' | sed "s|^|$file\t|"
    done
  )
  # Those to the repository's own files. install.sh comes with the installer.
  while IFS= read -r link; do
    [[ -e $REPO_ROOT/$link || $link == install.sh ]] || { echo "site/index.html: $link"; bad=1; }
  done < <(grep -oP 'nova/blob/main/\K[^"#]+' "$REPO_ROOT/site/index.html")
  [ "$bad" -eq 0 ]
}

@test "the website loads nothing from elsewhere, and has the README's command and every theme" {
  LC_ALL=C "$REPO_ROOT/site/build" "$SCRATCH/site"
  run grep -nE '<(script|link|img|iframe|source)[^>]*(src|href)="(https?:)?//|@import|url\(' "$SCRATCH"/site/{index.html,style.css}
  [ "$status" -eq 1 ]
  local command
  command=$(grep '^curl ' "$REPO_ROOT/README.md")
  [ "$(grep -cF "<code>$command</code>" "$SCRATCH/site/index.html")" -eq 2 ]
  local palettes
  mapfile -t palettes < <(find "$REPO_ROOT/theme/palettes" -mindepth 1 -maxdepth 1 ! -name 'adaptive*')
  [ "$(grep -c 'data-mode=' "$SCRATCH/site/index.html")" -eq $((${#palettes[@]} + 1)) ] # and Adaptive
  grep -q '>Rosé Pine<' "$SCRATCH/site/index.html"
  ! grep -q 'its-[a-z]*:[;"]' "$SCRATCH/site/index.html"
}
