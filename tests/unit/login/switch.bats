#!/usr/bin/env bats

# `nova login on` and `off`: whatever login screen a computer had, `off` gives it
# back link for link, and at no step is the computer left without one.

load ../test_helper

setup() {
  setup_scratch
  export NOVA_ROOT=$SCRATCH/root CALLS=$SCRATCH/calls
  etc=$NOVA_ROOT/etc/systemd/system lib=$NOVA_ROOT/usr/lib/systemd/system kept=$NOVA_ROOT/var/lib/nova/login
  mkdir -p "$SCRATCH/bin" "$etc" "$lib" "$NOVA_ROOT/usr/bin"
  PATH=$SCRATCH/bin:$PATH
  printf '#!/bin/sh\n' >"$NOVA_ROOT/usr/bin/greetd"
  chmod +x "$NOVA_ROOT/usr/bin/greetd"
  cp "$REPO_ROOT/src/login/nova-login.service" "$lib/"
  # systemctl: is-active answers by whether the test says the unit runs.
  cat >"$SCRATCH/bin/systemctl" <<'STUB'
#!/bin/bash
echo "$*" >>"$CALLS"
[[ $1 != is-active ]] || [[ -e $SCRATCH/running ]]
STUB
  cat >"$SCRATCH/bin/getent" <<'STUB'
#!/bin/sh
[ ! -e "$SCRATCH/silent" ] || [ "$1" != passwd ] || exec sleep 30
cat "$SCRATCH/$1"
STUB
  chmod +x "$SCRATCH"/bin/*
  printf '%s\n' 'root:!*:20000::::::' 'ada:$y$j9T$x:20000:0:99999:7:::' 'bob::20000:0:99999:7:::' >"$SCRATCH/shadow"
  printf '%s\n' 'root:x:0:0::/root:/bin/bash' 'greeter:x:963:963::/:/bin/bash' \
    'ada:x:1000:1000:Ada Lovelace,Room 1,,:/home/ada:/usr/bin/fish' 'bob:x:1001:1001::/home/bob:/bin/bash' \
    'mail:x:1002:1002::/home/mail:/usr/bin/nologin' 'nobody:x:65534:65534::/:/usr/bin/nologin' >"$SCRATCH/passwd"
}

teardown() { teardown_scratch; }

login() { "$REPO_ROOT/src/cli/bin/nova-login" "$@"; }

# A login screen named <name>, installed, and on with these links to it.
other() { # name link...
  local name=$1 link
  shift
  printf '[Service]\nExecStart=/usr/bin/%s\n[Install]\nAlias=display-manager.service\n' "$name" >"$lib/$name.service"
  for link; do
    mkdir -p "$(dirname "$etc/$link")"
    ln -s "/usr/lib/systemd/system/$name.service" "$etc/$link"
  done
}

links() { find "$etc" -type l -printf '%P -> %l\n' | sort; }

@test "off gives back exactly the links there were before on" {
  other plasmalogin display-manager.service graphical.target.wants/plasmalogin.service
  ln -s /usr/lib/systemd/system/NetworkManager.service "$etc/dbus-org.freedesktop.nm-dispatcher.service"
  before=$(links)
  run login
  [ "$output" = "off (plasmalogin)" ]
  run login on
  [ "$status" -eq 0 ]
  [[ $output == *"from the next start of this computer"*"goes back to plasmalogin." ]]
  [ "$(readlink "$etc/display-manager.service")" = /usr/lib/systemd/system/nova-login.service ]
  [ ! -e "$etc/graphical.target.wants/plasmalogin.service" ]
  [ ! -L "$etc/graphical.target.wants/plasmalogin.service" ]
  run login status
  [ "$output" = "on (before: plasmalogin)" ]
  # Twice is once: the one before stays the one before.
  login on
  run login off
  [ "$status" -eq 0 ]
  [ "$output" = "off (plasmalogin)" ]
  [ "$(links)" = "$before" ]
  [ ! -e "$NOVA_ROOT/var/lib/nova" ]
}

@test "nothing running is stopped, started or restarted by either" {
  other sddm display-manager.service
  touch "$SCRATCH/running"
  login on
  login off
  run grep -vE '^(daemon-reload|is-active --quiet nova-login.service)$' "$CALLS"
  [ "$output" = "" ]
}

@test "whatever the umask it was asked with, root alone writes what it goes by" {
  other sddm display-manager.service
  touch "$SCRATCH/running"
  (umask 0 && login on)
  [ "$(stat -c %a "$kept/before")" = 644 ]
  (umask 0 && login off)
  [ "$(stat -c %a "$NOVA_ROOT/run/systemd/system/nova-login.service")" = 644 ]
}

# Ly enables itself as a unit of a console's, with no display-manager.service.
@test "Ly makes room too, and comes back" {
  printf '[Service]\nExecStart=/usr/bin/ly-dm\n' >"$lib/ly@.service"
  mkdir -p "$etc/multi-user.target.wants"
  ln -s /usr/lib/systemd/system/ly@.service "$etc/multi-user.target.wants/ly@tty2.service"
  before=$(links)
  run login status
  [ "$output" = "off (ly)" ]
  run login on
  [[ $output == *"goes back to ly." ]]
  [ "$(links)" = "display-manager.service -> /usr/lib/systemd/system/nova-login.service" ]
  run login status
  [ "$output" = "on (before: ly)" ]
  touch "$SCRATCH/running"
  run login off
  [ "$output" = "off (ly)" ]
  [ "$(links)" = "$before" ]
  grep -qx 'OnFailure=ly@tty2.service' "$NOVA_ROOT/run/systemd/system/nova-login.service"
}

@test "a computer that stopped at a text login goes back to one" {
  ln -s /usr/lib/systemd/system/multi-user.target "$etc/default.target"
  before=$(links)
  run login on
  [[ $output == *"goes back to the text login." ]]
  [ "$(readlink "$etc/default.target")" = /usr/lib/systemd/system/graphical.target ]
  run login off
  [ "$output" = "off (the text login)" ]
  [ "$(links)" = "$before" ]
}

@test "the one before uninstalled meanwhile: another that is installed takes its place" {
  other ly display-manager.service
  login on
  rm "$lib/ly.service"
  other gdm
  run login off
  [ "$output" = "off (gdm)" ]
  [ "$(readlink "$etc/display-manager.service")" = /usr/lib/systemd/system/gdm.service ]
}

@test "the one before uninstalled and no other: the text login, and no link to nothing" {
  other ly display-manager.service
  login on
  rm "$lib/ly.service"
  run login off
  [ "$status" -eq 0 ]
  [ "$output" = "off (the text login)" ]
  [ "$(links)" = "" ]
}

@test "another login screen chosen by hand since is left as it is" {
  other ly display-manager.service
  login on
  other gdm
  ln -sfn /usr/lib/systemd/system/gdm.service "$etc/display-manager.service"
  run login off
  [ "$output" = "off (gdm)" ]
}

@test "without greetd, or with a unit of the computer's own, on changes nothing" {
  other ly display-manager.service
  before=$(links)
  rm "$NOVA_ROOT/usr/bin/greetd"
  run login on
  [ "$status" -ne 0 ]
  [[ $output == *"greetd is missing, so nothing was changed"* ]]
  [ "$(links)" = "$before" ]
  printf '#!/bin/sh\n' >"$NOVA_ROOT/usr/bin/greetd"
  chmod +x "$NOVA_ROOT/usr/bin/greetd"
  rm "$etc/display-manager.service"
  echo '[Service]' >"$etc/display-manager.service"
  run login on
  [ "$status" -ne 0 ]
  [[ $output == *"nothing was changed"* ]]
  [ "$(cat "$etc/display-manager.service")" = '[Service]' ]
}

# The <n>th step of <verb> that changes something never comes: the power went.
cut_off() { # n verb
  mkdir -p "$SCRATCH/knife"
  cat >"$SCRATCH/knife/ln" <<'STUB'
#!/bin/bash
echo >>"$SCRATCH/steps"
if (($(wc -l <"$SCRATCH/steps") == CUT)); then kill -KILL $PPID; exit 1; fi
exec /usr/bin/"${0##*/}" "$@"
STUB
  chmod +x "$SCRATCH/knife/ln"
  local name
  for name in mv rm install find; do cp "$SCRATCH/knife/ln" "$SCRATCH/knife/$name"; done
  rm -f "$SCRATCH/steps"
  CUT=$1 PATH=$SCRATCH/knife:$PATH login "$2" >/dev/null 2>&1 || true
}

# A link that starts a login screen, and the unit it names is there.
some_login() {
  local link
  for link in "$etc/display-manager.service" "$etc/multi-user.target.wants/ly@tty2.service"; do
    [[ ! -L $link || ! -f $NOVA_ROOT$(readlink "$link") ]] || return 0
  done
  return 1
}

@test "cut off at any step, there is still a login screen, and off still gives back what there was" {
  other plasmalogin display-manager.service graphical.target.wants/plasmalogin.service
  printf '[Service]\nExecStart=/usr/bin/ly-dm\n' >"$lib/ly@.service"
  ln -s /usr/lib/systemd/system/multi-user.target "$etc/default.target"
  for kind in plasmalogin ly; do
    if [[ $kind == ly ]]; then
      rm -r "$etc/display-manager.service" "$etc/graphical.target.wants"
      mkdir -p "$etc/multi-user.target.wants"
      ln -s /usr/lib/systemd/system/ly@.service "$etc/multi-user.target.wants/ly@tty2.service"
    fi
    before=$(links)
    for ((n = 1; n <= 14; n++)); do
      echo "$kind, step $n of on"
      cut_off "$n" on
      some_login
      login off >/dev/null
      [ "$(links)" = "$before" ]
      # Seen through by another on, it is as if nothing had been.
      cut_off "$n" on
      login on >/dev/null
      [ "$(links)" = "default.target -> /usr/lib/systemd/system/graphical.target
display-manager.service -> /usr/lib/systemd/system/nova-login.service" ]
      echo "$kind, step $n of off"
      cut_off "$n" off
      some_login
      login off >/dev/null
      [ "$(links)" = "$before" ]
    done
  done
}

@test "greetd, which came with Nova, is not taken for the login screen there was" {
  other ly display-manager.service
  login on
  rm "$lib/ly.service"
  other greetd
  run login off
  [ "$output" = "off (the text login)" ]
}

# A person who logged in on Nova's login screen may turn it off, and remove Nova,
# before they log out: the login screen they come back to is the other one.
@test "off in a session of Nova's login screen leaves it a unit that makes room for the other one" {
  other plasmalogin display-manager.service
  login on
  touch "$SCRATCH/running"
  login off
  unit=$NOVA_ROOT/run/systemd/system/nova-login.service
  grep -qx 'OnFailure=display-manager.service' "$unit"
  grep -q '^ExecStart=/usr/bin/greetd' "$unit"
  fails grep -qE '^(Restart|ExecStartPre)' "$unit"
  # On again before that: as it was.
  login on
  [ ! -e "$unit" ]
  rm "$SCRATCH/running"
  login off
  [ ! -e "$unit" ]
}

@test "people are those with an account of their own, by the name they gave" {
  run login people
  [ "$output" = "ada:1000:Ada Lovelace
bob:1001:bob" ]
}

@test "accounts from elsewhere: systemd-homed's count, and where nobody answers there are this computer's own" {
  echo 'ivy:x:60201:60201:Ivy:/home/ivy:/bin/bash' >>"$SCRATCH/passwd"
  run login people
  [[ $output == *"ivy:60201:Ivy" ]]
  login prepare
  mkdir -p "$NOVA_ROOT/etc"
  head -n 4 "$SCRATCH/passwd" >"$NOVA_ROOT/etc/passwd"
  touch "$SCRATCH/silent"
  SECONDS=0
  run login people
  ((SECONDS < 5))
  [ "$output" = "ada:1000:Ada Lovelace
bob:1001:bob" ]
  # Who did not answer is not gone.
  login prepare
  [ -d "$kept/people/ivy" ]
}

@test "each person has a folder for their look that others cannot read, gone with their account" {
  login prepare
  [ "$(stat -c %a "$kept/people/ada")" = 2750 ]
  [ "$(stat -c %a "$kept/greeter")" = 700 ]
  # Who logs in with Return alone is the login screen's to know, and no one else's.
  [ "$(cat "$kept/blank")" = bob ]
  [ "$(stat -c %a "$kept/blank")" = 640 ]
  touch "$kept/people/ada/colors.toml" "$kept/people/bob/colors.toml"
  sed -i /^bob:/d "$SCRATCH/passwd"
  login prepare
  [ -e "$kept/people/ada/colors.toml" ]
  [ ! -e "$kept/people/bob" ]
  [ ! -e "$kept/people/mail" ]
}

@test "on a full disk the list of who has no password stays, and so do the people" {
  login prepare
  rmdir "$kept/people/ada"
  # An empty file is made, and nothing goes into it.
  printf '#!/bin/bash\n[[ $* != *blank* ]] || { : >"${!#}"; exit 1; }\nexec /usr/bin/install "$@"\n' >"$SCRATCH/bin/install"
  chmod +x "$SCRATCH/bin/install"
  login prepare
  [ "$(cat "$kept/blank")" = bob ]
  [ -d "$kept/people/ada" ]
  [ ! -e "$kept/blank.new" ]
}

@test "the unit is a login screen's, and a broken greetd ends at a text login" {
  unit=$REPO_ROOT/src/login/nova-login.service
  grep -qx 'Alias=display-manager.service' "$unit"
  grep -qx 'OnFailure=getty@tty1.service' "$unit"
  grep -qx 'StartLimitBurst=3' "$unit"
  grep -qx 'RestartMode=direct' "$unit"
  grep -qx 'Conflicts=getty@tty1.service kmsconvt@tty1.service' "$unit"
}

@test "without root it asks for the password, and does nothing where none is given" {
  ((EUID != 0)) || needs "an account other than root"
  printf '#!/bin/sh\necho "as root: $*"\nexit 126\n' >"$SCRATCH/bin/nova-as-root"
  chmod +x "$SCRATCH/bin/nova-as-root"
  run env -u NOVA_ROOT "$REPO_ROOT/src/cli/bin/nova-login" off
  [ "$status" -eq 1 ]
  [ "$output" = "as root: /usr/lib/nova/bin/nova-login off" ]
}
