#!/usr/bin/env bats

# What the nova package puts on a computer (ARCHITECTURE.md, rules 1 and 2):
# its own files, and nothing that changes another desktop or the system.

load ../test_helper

setup_file() {
  export ROOT=$BATS_FILE_TMPDIR/root
  install_tree "$ROOT"
  (cd "$ROOT" && find . ! -type d | sed 's|^\./||' | sort) >"$BATS_FILE_TMPDIR/files"
}

# Still there, each until its area takes it out.
LEAVING='
etc/UPower/UPower.conf.d/10-nova.conf
etc/chromium/policies/managed/nova-first-run.json
etc/opt/chrome/policies/managed/nova-first-run.json
etc/mpv/mpv.conf
etc/pinentry/preexec
usr/share/applications/mimeapps.list
usr/share/glib-2.0/schemas/90_nova.gschema.override
usr/share/dbus-1/services/org.gnome.NautilusPreviewer.service
'

files() { grep -vxF "$LEAVING" "$BATS_FILE_TMPDIR/files"; }

none() { # what it says, a pattern
  local found
  found=$(files | grep -E "$2" || true)
  [[ -z $found ]] || { printf '%s:\n%s\n' "$1" "$found"; return 1; }
}

@test "every file is below /usr, or Nova's own in /etc" {
  found=$(files | grep -vE '^usr/(bin|lib|share)/|^etc/([^/]+/)*nova[^/]*$' || true)
  [ -z "$found" ] || { echo "$found"; false; }
}

@test "no command of Nova's but nova" {
  [ "$(files | grep '^usr/bin/')" = usr/bin/nova ]
}

@test "nothing that other desktops or the system read" {
  none "changes another package's unit" '^usr/lib/systemd/(system|user)/[^/]*\.d/'
  none 'starts with every desktop' '^usr/lib/systemd/user/(graphical-session|default|basic|sockets|timers)\.target\.wants/|/autostart/'
  none 'sets the environment of every session' '/environment\.d/|^etc/profile\.d/'
  none 'changes the system' '/(sysctl|modprobe|modules-load|binfmt|zram|logind|sleep|system|user)[a-z-]*\.(conf\.)?d/|^(usr/lib|etc)/(NetworkManager|mkinitcpio|initcpio|dracut|kernel|limine)'
  none 'goes into new homes' '^etc/skel/'
}

@test "the package's recipe can be read, and the apps install.sh adds are its optional ones" {
  run bash -c 'source "$0" && printf "%s\n" "${optdepends[@]%%:*}"' "$REPO_ROOT/packaging/nova/PKGBUILD"
  [ "$status" -eq 0 ]
  for app in $(sed -nE 's/^.*extra\+=\(([^)]+)\).*/\1/p' "$REPO_ROOT/install.sh"); do
    grep -qxF "$app" <<<"$output" || { echo "$app is no optdepends"; false; }
  done
}
