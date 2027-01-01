#!/usr/bin/env bats

# The contract's first three rules (ARCHITECTURE.md), read from the files
# Nova installs: nothing of it reaches another desktop or a system setting,
# and what it runs as root is safe to. The tree is laid out as `make
# install` does, the Rust programs as stand-ins.

load ../test_helper

setup_file() {
  export ROOT=$BATS_FILE_TMPDIR/root
  install_tree "$ROOT"
}

none() { # what, lines
  [[ -z $2 ]] || { printf '%s:\n%s\n' "$1" "$2"; return 1; }
}

# Every path Nova may install, as anchored patterns. Anything else is read by
# other desktops or by the system: it needs another way, or a line here that
# says why it reaches nobody else.
ALLOWED=(
  'usr/bin/nova'
  'usr/lib/nova/.*'
  'usr/share/nova/.*'
  'usr/share/uwsm/env-nova'
  'usr/share/wayland-sessions/nova\.desktop'
  'usr/share/xdg-desktop-portal/nova-portals\.conf'
  'usr/share/xdg-desktop-portal/portals/nova(-sharing)?\.portal'  # UseIn=Nova, checked below
  'usr/share/dbus-1/services/org\.freedesktop\.impl\.portal\.desktop\.nova(\.sharing)?\.service'
  'usr/share/applications/nova-[a-z-]+\.desktop'       # OnlyShowIn=Nova, checked below
  'usr/share/applications/nova-mimeapps\.list'         # read for XDG_CURRENT_DESKTOP Nova alone
  # Other desktops read these, and have by them the terminal they had before
  # Nova brought xdg-terminal-exec.
  'usr/share/xdg-terminal-exec/(kde|gnome|x-cinnamon|xfce|mate)-xdg-terminals\.list'
  'usr/share/glib-2\.0/schemas/90_nova\.gschema\.override' # sections :Nova, checked below
  'usr/share/polkit-1/actions/org\.nova\..*\.policy'
  'usr/lib/systemd/system/nova-.*'
  'usr/lib/systemd/user/nova-.*'
  'usr/lib/sysusers\.d/nova\.conf'
  'usr/lib/tmpfiles\.d/nova\.conf'
  'usr/share/libalpm/hooks/[0-9]+-nova-.*\.hook'
  'usr/share/icons/(Nova.*|hicolor/(scalable|symbolic)/apps/nova(-[a-z-]+)?\.svg)'
  'usr/share/fonts/nova/.*'
  'usr/share/licenses/nova/.*'
  'usr/share/(bash-completion/completions|fish/vendor_completions\.d|zsh/site-functions)/_?nova(\.fish)?'
  'usr/share/man/man[0-9]/nova.*'
  'etc/pam\.d/nova-.*'
)

@test "Nova installs only files of its own, which no other desktop reads" {
  local pattern
  pattern=$(IFS='|'; echo "${ALLOWED[*]}")
  none "another desktop or the system reads these" \
    "$(cd "$ROOT" && find . ! -type d -printf '%P\n' | sort | grep -vxE "$pattern" || true)"
}

@test "Nova changes no other package's unit and masks none" {
  none "drop-ins and masks" "$(cd "$ROOT" && find . \( -path '*/systemd/*.d/*' -o -lname /dev/null \) | sort)"
}

@test "every user unit hangs from nova-session.target alone" {
  none "started in other desktops too" \
    "$(cd "$ROOT/usr/lib/systemd/user" && grep -nE '^(WantedBy|RequiredBy|UpheldBy|PartOf|BindsTo)=' -r . |
      grep -E 'graphical-session(-pre)?\.target|default\.target|basic\.target|xdg-desktop-autostart' | grep -v nova-session.target: || true)"
  # A unit made wanted by a link in the tree is checked alike.
  none "wanted outside Nova's session" \
    "$(cd "$ROOT/usr/lib/systemd/user" && find . -type l -path '*.wants/*' ! -path './nova-*' || true)"
}

@test "Nova's apps show in Nova's menus alone" {
  local file wrong=()
  for file in "$ROOT"/usr/share/applications/*.desktop; do
    [[ -f $file ]] || continue
    grep -qxE 'OnlyShowIn=Nova;' "$file" || wrong+=("${file##*/}")
  done
  none "no OnlyShowIn=Nova;" "${wrong[*]}"
}

@test "GTK's defaults and the portal are for Nova alone" {
  local override=$ROOT/usr/share/glib-2.0/schemas/90_nova.gschema.override portal
  [[ ! -f $override ]] || none "sections without :Nova" "$(grep '^\[' "$override" | grep -v ':Nova\]$' || true)"
  for portal in "$ROOT"/usr/share/xdg-desktop-portal/portals/nova*.portal; do
    [[ ! -f $portal ]] || grep -qxE 'UseIn=Nova;?' "$portal"
  done
}

# Each action of the installed policies, a line each: its id, its three
# defaults (any, inactive, active) and the helper pkexec runs for it.
actions() {
  awk '
    /<action[[:space:]]/ { match($0, /id="[^"]*"/); id = substr($0, RSTART + 4, RLENGTH - 5); any = inactive = active = path = "" }
    /<allow_any>/ { any = $0; gsub(/.*<allow_any>|<\/allow_any>.*/, "", any) }
    /<allow_inactive>/ { inactive = $0; gsub(/.*<allow_inactive>|<\/allow_inactive>.*/, "", inactive) }
    /<allow_active>/ { active = $0; gsub(/.*<allow_active>|<\/allow_active>.*/, "", active) }
    /org\.freedesktop\.policykit\.exec\.path/ { path = $0; gsub(/.*exec\.path">|<\/annotate>.*/, "", path) }
    /<\/action>/ { print id, any, inactive, active, (path == "" ? "-" : path) }
  ' "$ROOT"/usr/share/polkit-1/actions/org.nova.*.policy
}

@test "every polkit action asks each time, and runs a helper that is installed" {
  local id any inactive active path wrong=()
  [ "$(actions | wc -l)" -ge "$(git -C "$REPO_ROOT" ls-files '*.policy' | wc -l)" ]
  while read -r id any inactive active path; do
    [[ " $any $inactive $active " != *_keep\ * ]] || wrong+=("$id keeps an authorization for the whole session")
    [[ $path == /usr/lib/nova/* && -f $ROOT$path && -x $ROOT$path ]] || wrong+=("$id runs $path, which is not there")
  done < <(actions)
  none "polkit" "$(printf '%s\n' "${wrong[@]}")"
}

# The programs the tree starts as root: a polkit action's helper, a system
# unit's command, a pacman hook's, and what the package's own install script
# and nova-login's greeter units run.
root_programs() {
  {
    actions | awk '{ print $5 }'
    sed -nE 's/^Exec[A-Za-z]*=[-@:+!]*([^ ]+).*/\1/p' "$ROOT"/usr/lib/systemd/system/*.service 2>/dev/null
    sed -nE 's/^Exec *= *([^ ]+).*/\1/p' "$ROOT"/usr/share/libalpm/hooks/*.hook 2>/dev/null
    grep -v '^[[:space:]]*#' "$REPO_ROOT"/packaging/nova/*.install 2>/dev/null | grep -oE '/usr/lib/nova/[A-Za-z0-9/_.-]+'
  } | sort -u
}

@test "every program run as root is there" {
  local path wrong=()
  while IFS= read -r path; do
    [[ $path != /usr/lib/nova/* || -x $ROOT$path ]] || wrong+=("$path")
  done < <(root_programs)
  none "not installed" "$(printf '%s\n' "${wrong[@]}")"
}

# sudo keeps the caller's PATH on Arch, and a root shell hands down all of its
# environment: a program the account put first would run as root. So a script
# run as root sets its PATH before anything else, and reads no NOVA_ variable
# (the tests' seams) as root.
@test "a script run as root sets its own PATH first and forgets the tests' variables" {
  local path file first wrong=()
  while IFS= read -r path; do
    file=$ROOT$path
    [[ -f $file ]] && head -n 1 "$file" | grep -q bash || continue
    first=$(sed -E 's/^[[:space:]]+//; /^(#|$)/d; /^set -/d' "$file" | head -n 1)
    [[ $first =~ ^(\(\(EUID\ !=\ 0\)\)\ \|\|\ )?export\ PATH=(/usr/lib/nova/bin:)?(/usr/local/sbin:/usr/local/bin:)?(/usr/sbin:)?/usr/bin$ ]] ||
      wrong+=("$path: its first command is not root's own PATH: $first")
    ! grep -qE '^[^#]*\$\{?NOVA_' "$file" || grep -qF "compgen -e -X '!NOVA_*'" "$file" ||
      wrong+=("$path: reads a NOVA_ variable, and never drops them as root")
  done < <(root_programs)
  none "unsafe as root" "$(printf '%s\n' "${wrong[@]}")"
}

# pkexec keeps the umask of whoever calls: with 0, what root writes would be
# anyone's to change.
@test "a script that pkexec runs sets its own umask" {
  local path file wrong=()
  while IFS= read -r path; do
    file=$ROOT$path
    [[ -f $file ]] && head -n 1 "$file" | grep -q bash || continue
    grep -qx 'umask 022' "$file" || wrong+=("$path")
  done < <(actions | awk '{ print $5 }'; echo /usr/lib/nova/bin/nova-login)
  none "no umask 022" "$(printf '%s\n' "${wrong[@]}")"
}

# systemd gives a oneshot unit no time limit: one that waits on something that
# never answers would hold its job until the next start.
@test "every oneshot unit has a start timeout" {
  local file wrong=()
  for file in "$ROOT"/usr/lib/systemd/{system,user}/*.service; do
    [[ -f $file ]] || continue
    ! grep -qx 'Type=oneshot' "$file" || grep -qE '^Timeout(Start)?Sec=' "$file" || wrong+=("${file##*/}")
  done
  none "no TimeoutStartSec" "${wrong[*]}"
}
