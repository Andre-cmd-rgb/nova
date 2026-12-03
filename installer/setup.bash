# shellcheck shell=bash
# installer/setup.bash: what setting up a Nova system asks and does: the
# questions nova-install asks, on the screens of installer/ui.bash, and the
# account it makes from the answers. Sourced, never run.
#
# The script sourcing this defines screen (the header of each screen),
# default_hostname (the computer's name offered, printed), say, info, warn
# and die, and sets TARGET (the root of the system being set up) and LOG; it
# sources src/cli/bin/nova-zones too, for the time zones (zone_names,
# valid_zone), with ZONEINFO set.

KBD_MODEL_MAP=${NOVA_KBD_MODEL_MAP:-/usr/share/systemd/kbd-model-map}
# Files to remove however the script ends, for its EXIT trap: it has one of
# its own, for the console's colours.
CLEANUP=()
# Unless the disk is encrypted, this password is all that stands between the
# computer and anyone at its lock screen or its sudo.
MIN_PASSWORD=8

# ------------------------------------------------------------- the questions

# Never root, the greeter or another system account, nor a system group's name
# (audio, video, wheel...): those exist in the new system too, and useradd,
# which makes the account a group of its own name, would fail there after the
# disk is already erased. An ordinary account or group of that name on the live
# system (the fingerprint stand-in of an earlier attempt) is fine.
valid_username() {
  [[ $1 =~ ^[a-z_][a-z0-9_-]{0,31}$ && $1 != root && $1 != greeter ]] || return 1
  local entry id
  if entry=$(getent group "$1"); then
    IFS=: read -r _ _ id _ <<<"$entry"
    ((id >= 1000 && id != 65534)) || return 1
  fi
  entry=$(getent passwd "$1") || return 0
  IFS=: read -r _ _ id _ <<<"$entry"
  ((id >= 1000 && id != 65534))
}

# What useradd takes as the comment: no : (the passwd file's separator), and
# nothing that is not text.
valid_fullname() {
  [[ ! $1 =~ [[:cntrl:]:] ]]
}

valid_hostname() {
  [[ $1 =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]]
}

valid_keymap() {
  [[ $1 =~ ^[a-z][a-z0-9_-]*$ ]] && localectl list-keymaps 2>/dev/null | grep -x -- "$1" >/dev/null
}

suggested_username() { # full name
  tr '[:upper:]' '[:lower:]' <<<"${1%% *}" | tr -cd 'a-z0-9_-'
}

# ------------------------------------------------------------- the screens
#
# One question a screen under the wordmark: Esc goes back a step, Ctrl+C stops.
# Each step_ function returns 1 for Esc, and keeps its answers in KEYMAP,
# FULLNAME, ACCOUNT, PASSWORD, COMPUTER and TIMEZONE.

# Keyboard layouts by name. Any other console keymap can be typed in.
keymap_names() {
  cat <<'EOF'
English (US)	us
English (UK)	uk
English (US international)	us-acentos
Spanish	es
Latin American	la-latin1
Italian	it
German	de
French	fr
Portuguese	pt-latin1
Brazilian	br-abnt2
Swiss German	de_CH-latin1
Swiss French	fr_CH-latin1
Belgian	be-latin1
Dutch	nl
Danish	dk-latin1
Norwegian	no-latin1
Swedish	sv-latin1
Finnish	fi
Polish	pl
Czech	cz
Hungarian	hu
Greek	gr
Turkish	trq
Russian	ru
Ukrainian	ua
Japanese	jp106
Dvorak	dvorak
Colemak	colemak
EOF
}

# The keyboard layout, picked by name with the default on top; prints its
# keymap. Asked first, before any password is typed: nova-install-start asks it
# with nova-install --keymap.
choose_keymap() { # default
  local default=$1 line keymap problem=''
  while :; do
    screen
    [[ -z $problem ]] || ui_warn "$problem"
    line=$({
      keymap_names | awk -F'\t' -v d="$default" '$2 == d { print $1 " (" $2 ")"; found = 1 }
        END { if (!found && d != "") print d " (" d ")" }'
      keymap_names | awk -F'\t' -v d="$default" '$2 != d { print $1 " (" $2 ")" }'
      echo "Other..."
    } | ui_filter "Keyboard layout" "Type to search") || return
    if [[ $line == "Other..." ]]; then
      keymap=$(ui_input "Keymap name" "" "for example de-latin1") ||
        { (($? == 130)) && return 130; continue; }
    else
      keymap=${line##*(}
      keymap=${keymap%)}
    fi
    if valid_keymap "$keymap"; then
      echo "$keymap"
      return 0
    fi
    problem="There's no layout called '$keymap'."
  done
}

step_you() {
  screen
  while :; do
    ui_ask ui_input "Your name" "$FULLNAME" || return 1
    valid_fullname "$REPLY" && break
    ui_warn "A name can't contain a colon (:)."
  done
  FULLNAME=$REPLY
  ui_answered Name "$FULLNAME"
  while :; do
    ui_ask ui_input "Username" "$ACCOUNT" "$(suggested_username "$FULLNAME")" || return 1
    REPLY=${REPLY:-$(suggested_username "$FULLNAME")}
    valid_username "$REPLY" && break
    ui_warn "Use lowercase letters, digits, - and _, and start with a letter."
  done
  ACCOUNT=$REPLY
  ui_answered Username "$ACCOUNT"
  ui_ask ui_password "Password" "$MIN_PASSWORD" || return 1
  # shellcheck disable=SC2034 # for the script sourcing this, to create the account with
  PASSWORD=$REPLY
}

step_computer() {
  screen
  while :; do
    ui_ask ui_input "Computer name" "${COMPUTER:-$(default_hostname)}" nova || return 1
    REPLY=${REPLY:-nova}
    valid_hostname "$REPLY" && break
    ui_warn "Use letters, digits and -, up to 63 characters."
  done
  COMPUTER=$REPLY
  ui_answered Name "$COMPUTER"
  while :; do
    ui_ask choose_timezone "$TIMEZONE" || return 1
    valid_zone "$REPLY" && break
    ui_warn "Pick one from the list."
  done
  TIMEZONE=$REPLY
}

# The zones nova time offers (src/cli/bin/nova-zones, which nova-install
# sources), not timedatectl's list, which needs the system bus. The default
# may be the whole list (UTC alone, where the zoneinfo folder has no tzdata
# lists), when the rest is none: no failure under pipefail, which would take
# the question for Esc.
choose_timezone() { # default
  { echo "${1:-UTC}"; zone_names | grep -vxF -- "${1:-UTC}" || true; } |
    ui_filter "Time zone" "Type a city"
}

# ------------------------------------------------------------- the system

logged() { # log the command, then run it with its output in the log
  printf '+ %s\n' "$*" >>"$LOG"
  "$@" >>"$LOG" 2>&1
}

# A command in the system being set up under $TARGET, from the installer's
# live system.
in_target() {
  logged arch-chroot "$TARGET" "$@"
}

# A command as the new account, inside the new system, with an environment of
# its own: the live system's root session would lend it XDG_RUNTIME_DIR=/run/user/0
# and the like, which the account cannot write to. Its output goes to the
# log, not a terminal, which TERM says (tput, in packages' install scripts,
# complained of a terminal it did not know).
as_user() { # user command...
  local user=$1
  shift
  in_target runuser -u "$user" -- env -i HOME="/home/$user" USER="$user" LOGNAME="$user" \
    LANG=C.UTF-8 TERM=dumb PATH=/usr/lib/nova/bin:/usr/bin "$@"
}

# The XKB layout and variant for a console keymap, tab-separated, from the table
# localectl converts with (sv-latin1 is se, sg is ch with de_nodeadkeys). A
# keymap the table lacks is taken to be the layout's own name, less a -latin1
# style suffix.
xkb_layout() { # keymap
  local keymap=$1 layout='' variant=''
  if [[ -r $KBD_MODEL_MAP ]]; then
    read -r layout variant < <(awk -v k="$keymap" \
      '$1 == k { print $2, ($4 == "-" ? "" : $4); found = 1; exit } END { if (!found) print "" }' "$KBD_MODEL_MAP")
  fi
  if [[ -z $layout ]]; then
    case $keymap in
      *-latin1 | *-latin9 | *-nodeadkeys) layout=${keymap%%-*} ;;
      *) layout=$keymap ;;
    esac
  fi
  printf '%s\t%s\n' "$layout" "$variant"
}

# The session and the greeter read the keyboard layout from here
# (default/hypr/keyboard.lua), so the console, the greeter, the lock screen
# and the desktop all agree.
write_keyboard() { # keymap
  local layout variant
  IFS=$'\t' read -r layout variant < <(xkb_layout "$1")
  {
    printf 'KEYMAP=%s\nXKBLAYOUT=%s\n' "$1" "$layout"
    [[ -z $variant ]] || printf 'XKBVARIANT=%s\n' "$variant"
  } >"$TARGET/etc/vconsole.conf"
}

write_names() { # hostname timezone
  echo "$1" >"$TARGET/etc/hostname"
  printf '127.0.0.1 localhost\n::1 localhost\n127.0.1.1 %s.localdomain %s\n' "$1" "$1" >"$TARGET/etc/hosts"
  ln -sf "/usr/share/zoneinfo/$2" "$TARGET/etc/localtime"
  # The Wi-Fi channels the time zone's country allows, from the next start.
  in_target /usr/lib/nova/bin/nova-wireless-regdom || warn "Could not set the Wi-Fi country; Wi-Fi keeps to the channels every country allows."
  # Some machines and VMs have no clock this can set; timesyncd sets it later.
  in_target hwclock --systohc || warn "Could not set the hardware clock; it is set once the system is online."
}

create_user() {
  local user=$1 fullname=$2 password=$3
  say "Creating your account"
  in_target useradd -m -k /usr/share/nova/skel -G wheel -c "$fullname" -s /bin/bash "$user"
  # On stdin, never a command line, which any process can read; the log
  # gets only the command.
  printf '%s:%s\n' "$user" "$password" | in_target chpasswd ||
    die "could not set the password"
  in_target passwd -l root
  install -m 440 /dev/stdin "$TARGET/etc/sudoers.d/10-nova-wheel" <<<'%wheel ALL=(ALL:ALL) ALL'
  in_target visudo -cf /etc/sudoers.d/10-nova-wheel

  # Autologin goes to this account, and the greeter greets it after a logout;
  # other accounts log in on a text console (Ctrl+Alt+F2).
  sed "s/@NOVA_USER@/$user/" "$TARGET/usr/share/nova/session/greetd.toml" >"$TARGET/etc/greetd/config.toml"
  # The greeter shows the user's theme without root: the theme engine mirrors
  # it here, and the directory is the user's.
  install -d -m 755 "$TARGET/var/lib/nova/greeter"
  in_target chown "$user:$user" /var/lib/nova/greeter
  # The lock screen runs PAM as the user, so pam_faillock can count its wrong
  # passwords only in a tally file that already exists: /run/faillock is
  # root's. The boot autologin never runs root's PAM to create one.
  install -Dm644 /dev/stdin "$TARGET/etc/tmpfiles.d/nova-faillock.conf" <<<"f /run/faillock/$user 0660 $user root -"
  # Without a theme the desktop still starts, in the default colors, and
  # Settings sets one: not worth stopping a setup for.
  as_user "$user" nova-theme set catppuccin ||
    warn "The theme did not apply; choose one in Settings, Appearance."
}

# Chrome, the default browser, which Nova's skel names already (its
# mimeapps.list): built from its AUR recipe, since it may not be passed on,
# so online only. Never fatal: the system is complete without it, and where
# it could not be built here, the new system builds it by itself once online
# (browser_later).
install_apps() { # user
  local user=$1 rule=$TARGET/etc/sudoers.d/90-nova-install-apps
  if ! curl -fsI --max-time 10 -o /dev/null https://aur.archlinux.org/; then
    info "No internet: Chrome installs by itself once the computer is online."
    browser_later "$user"
    return 0
  fi
  say "Installing Chrome"
  # What nova apps install builds goes in through sudo nova-update-apply
  # --packages-only, and the account has no password prompt to answer here,
  # so that alone is allowed for the length of this step. The rule is a file
  # of the live system's, in memory, mounted over an empty one of the new
  # system's: should the power go now, the disk holds no such rule.
  local held=/run/nova-install-apps.sudoers
  install -m 440 /dev/stdin "$held" <<<"$user ALL=(root) NOPASSWD: /usr/lib/nova/bin/nova-update-apply --packages-only *"
  install -m 440 /dev/null "$rule"
  CLEANUP+=("$rule")
  local built=0
  if mount --bind "$held" "$rule"; then
    ! as_user "$user" nova-apps-install --noconfirm --only google-chrome || built=1
    umount -- "$rule" || true
  fi
  rm -f -- "$rule" "$held"
  if ((!built)); then
    warn "Chrome did not install here; it installs by itself once the computer is online."
    browser_later "$user"
  fi
}

# Chrome left for the new system: nova-browser-install.timer, on in every
# Nova and inert without this file, builds and installs it once the computer
# is online, for the account the file names, then removes the file. The last
# screen says so (CHROME_LATER).
CHROME_LATER=0
browser_later() { # user
  install -Dm644 /dev/stdin "$TARGET/var/lib/nova/browser-pending" <<<"$1"
  # shellcheck disable=SC2034 # nova-install's, for its last screen
  CHROME_LATER=1
}
