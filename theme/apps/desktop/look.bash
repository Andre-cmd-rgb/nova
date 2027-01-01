# shellcheck shell=bash disable=SC2034 # what is only set here, they use
# Shared by the scripts beside it, which run with the theme's folder as $1.
#
# What they make for other people's apps is in one folder laid out like /usr,
# which only Nova's session reads (apps.env puts etc on XDG_CONFIG_DIRS and
# share on XDG_DATA_DIRS), so KDE keeps its own look. An app that reads nothing
# but its own file in the home gets one line there that names a file under
# $XDG_RUNTIME_DIR/nova/look, a link to this folder that is there only while
# Nova's session runs (nova-look.service).

set -euo pipefail
shopt -s inherit_errexit

theme=${1:?the folder of the theme}
look=${XDG_STATE_HOME:-$HOME/.local/state}/nova/look
live=${XDG_RUNTIME_DIR:-/run/user/$UID}/nova/look
config=${XDG_CONFIG_HOME:-$HOME/.config}

declare -A color
while read -r line; do
  [[ ! $line =~ ^([a-z0-9_]+)\ *=\ *\"([^\"]+)\" ]] || color[${BASH_REMATCH[1]}]=${BASH_REMATCH[2]}
done <"$theme/colors.toml"
mode=${color[mode]:-dark}

# 1 where the desktop's text is at its usual size (Settings).
text_scale() {
  local scale
  scale=$(dconf read /org/gnome/desktop/interface/text-scaling-factor 2>/dev/null || true)
  if [[ $scale =~ ^[0-9]+(\.[0-9]+)?$ ]]; then echo "$scale"; else echo 1; fi
}

# A font size in points, at the desktop's text size, to half a point.
points() { awk -v size="$1" -v scale="$(text_scale)" 'BEGIN { print int(size * scale * 2 + 0.5) / 2 }'; }

# Standard input as <file>, all at once, and only where it says something new,
# as some apps read a file again whenever it is written.
put() { # file
  local new
  mkdir -p "${1%/*}"
  new=$(mktemp "${1%/*}/.new.XXXXXX")
  cat >"$new"
  if cmp -s "$new" "$1"; then rm "$new"; else chmod 644 "$new" && mv "$new" "$1"; fi
}

# <file>, a person's own, becomes standard input. Once: what somebody took out
# of it again stays out.
change() { # file
  command -v nova-home >/dev/null || return 0
  ! grep -qxF -e "changed $1" -e "added $1" < <(nova-home list) || return 0
  nova-home put "$1" || true
}

# <line> first in it, where whatever follows wins over it.
include() { # file line
  { printf '%s\n' "$2"; cat "$1" 2>/dev/null || true; } | change "$1"
}

# The colours of the windows <program> has open, as the sequences every
# terminal knows, written to the terminals of what runs in them.
paint() { # program
  local pid child tty i say
  nova-session-pgrep -x "$1" >/dev/null || return 0
  printf -v say '\e]%s;%s\a' 10 "${color[foreground]}" 11 "${color[background]}" 12 "${color[cursor]}" \
    17 "${color[selection_background]}" 19 "${color[selection_foreground]}"
  for i in {0..15}; do say+=$'\e]4;'"$i;${color[color$i]}"$'\a'; done
  for pid in $(nova-session-pgrep -x "$1" || true); do
    for child in $(pgrep -P "$pid" || true); do
      tty=$(readlink "/proc/$child/fd/0" || true)
      # Not waited for: a terminal held with Ctrl+S takes it when it goes on.
      [[ $tty != /dev/pts/* || ! -w $tty ]] || printf '%s' "$say" >"$tty" &
    done
  done
}

# The icon theme: Papirus, its folders in the accent. Made the first time an
# accent is seen; the name says which, so that open apps see a new theme. The
# one beside it, <name>-gtk, has Adwaita's thin symbolic icons in front, which
# only GTK gives the text's colour. Prints the name, or nothing without Papirus.
# The theme before it stays: open apps of KDE's look for it once more.
icon_theme() {
  local name=Nova-${color[accent]#\#}-$mode all=${NOVA_ICONS:-/usr/share/icons} icons=$look/share/icons
  local base=Papirus-${mode^} last new lock size dirs='' twice='' about=''
  [[ -d $all/Papirus && -d $all/$base ]] || return 0
  mkdir -p "$icons"
  exec {lock}>"$icons/.lock"
  flock "$lock"
  if [[ ! -d $icons/$name ]]; then
    last=$(sed -n 's/^Theme\[\$i\]=//p' "$look/etc/kdeglobals" 2>/dev/null || true)
    find "$icons" -mindepth 1 -maxdepth 1 ! -name .lock ! -name "${last:-.}*" -exec rm -rf {} +
    new=$(mktemp -d "$icons/.new.XXXXXX")
    (
      cd "$all/Papirus"
      set -- {22x22,24x24,32x32,48x48,64x64}/places/*
      # Each name of a folder whose picture is blue, however many links away.
      paste -d ' ' <(printf '%s\n' "$@") <(readlink -f "$@") |
        sed -nE 's#^([^ ]*/(folder|user-|inode-directory)[^ ]*) .*-blue(-[^/]*)?\.svg$#\1#p' | xargs cp -dt "$new" --parents
    )
    find "$new" -type f -exec sed -i --sandbox -f "$theme/icons.sed" {} +
    # The smallest are lines in the text's colour. No other names: an app of
    # KDE's that looks for network-wireless takes a folder called network.
    mkdir -p "$new/16x16/places"
    comm -12 <(ls "$new/22x22/places") <(ls "$all/$base/16x16/places") |
      sed "s|^|$all/$base/16x16/places/|" | xargs -r ln -st "$new/16x16/places"
    for size in 16 22 24 32 48 64; do
      ln -s "${size}x$size" "$new/${size}x$size@2x"
      dirs+=${size}x$size/places,
      twice+=${size}x$size@2x/places,
      about+="[${size}x$size/places]"$'\nContext=Places\nSize='"$size"$'\n'
      if ((size < 64)); then about+=$'Type=Fixed\n'; else about+=$'Type=Scalable\nMinSize=64\nMaxSize=512\n'; fi
      about+="[${size}x$size@2x/places]"$'\nContext=Places\nScale=2\nType=Fixed\nSize='"$size"$'\n'
    done
    printf '[Icon Theme]\nName=Nova\nInherits=%s,Papirus,hicolor\nFollowsColorScheme=true\nDirectories=%s\nScaledDirectories=%s\n%s' \
      "$base" "${dirs%,}" "${twice%,}" "$about" >"$new/index.theme"
    dirs='' about=''
    mkdir "$new/gtk"
    ln -s "$all/Adwaita/symbolic" "$new/gtk/symbolic"
    for size in "$all"/Adwaita/symbolic/*/; do
      size=symbolic/$(basename "$size")
      dirs+=$size,
      about+="[$size]"$'\nSize=16\nMinSize=8\nMaxSize=512\nType=Scalable\n'
    done
    printf '[Icon Theme]\nName=Nova\nInherits=%s,%s,Papirus,Adwaita,hicolor\nDirectories=%s\n%s' \
      "$name" "$base" "${dirs%,}" "$about" >"$new/gtk/index.theme"
    chmod 755 "$new"
    mv "$new/gtk" "$icons/$name-gtk"
    mv "$new" "$icons/$name"
  fi
  exec {lock}>&-
  echo "$name"
}
