#!/usr/bin/env bats

# The App Center's helpers against a catalog of six apps (fixtures) and
# stubbed flatpak, pkexec, systemd-run and pacman: searching, an app's
# facts, installing and removing from each place it comes from, in a
# terminal and as the App Center follows it, and what each says when it
# cannot.

load ../test_helper

BIN=$REPO_ROOT/src/apps/bin

setup() {
  setup_scratch
  export CALLS="$SCRATCH/calls" HAVE="$SCRATCH/installed.json"
  export XDG_CACHE_HOME="$SCRATCH/cache"
  export NOVA_PATH="$SCRATCH/share" NOVA_APPS_APPLY="$SCRATCH/apply"
  # A computer of the test's own, not a portable Nova unless a test says so.
  export NOVA_PORTABLE_MARKER="$SCRATCH/portable"
  mkdir -p "$SCRATCH/bin" "$NOVA_PATH/apps"
  : >"$CALLS"
  cp "$FIXTURES/catalog.json" "$SCRATCH/catalog.json"
  have '[]' '{}'
  stub nova-apps-catalog 'echo "$SCRATCH/catalog.json"'
  stub nova-apps-installed 'cat "$HAVE"'
  # An install, an uninstall or an update prints what the test wrote for it
  # and ends as it says; adding Flathub always works.
  stub flatpak 'echo "flatpak $*" >>"$CALLS"
    [[ $1 == install || $1 == uninstall || $1 == update ]] || exit 0
    [[ ! -e $SCRATCH/flatpak-out ]] || cat "$SCRATCH/flatpak-out"
    exit "$(cat "$SCRATCH/flatpak-status" 2>/dev/null || echo 0)"'
  stub pkexec 'echo "pkexec $*" >>"$CALLS"; [[ ! -e $SCRATCH/apply-out ]] || cat "$SCRATCH/apply-out"; exit "$(cat "$SCRATCH/pkexec-status" 2>/dev/null || echo 0)"'
  export PATH="$SCRATCH/bin:$BIN:$PATH"
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

# What nova-apps-installed says: the Flathub apps installed (a JSON list of
# {app, installation, version}) and the packages ({name: version}).
have() { # flatpak pacman [explicit] [nova]
  printf '{"flatpak":%s,"runtimes":[],"pacman":%s,"explicit":%s,"nova":%s}\n' "$1" "$2" "${3:-[]}" "${4:-[]}" >"$HAVE"
}

status_of() { # id field
  jq -r --arg id "$1" ".[\$id].$2" "$XDG_RUNTIME_DIR/nova/apps/status.json"
}

# --- search and info -------------------------------------------------------------

@test "search: every word must match, the front page's first" {
  run nova-apps-search paint
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Pinta  com.github.PintaProject.Pinta  (Flathub)" ]
  [ "${lines[2]}" = "Tux Paint  tuxpaint.desktop  (Arch Linux)" ]
  run nova-apps-search image photographs
  [ "${lines[0]}" = "GNU Image Manipulation Program  org.gimp.GIMP  (Arch Linux, Flathub)" ]
  [ "${lines[1]}" = "    Create images and edit photographs" ]
}

@test "search: what is installed says so, and nothing found says that" {
  have '[]' '{"firefox":"145.0-1"}'
  run nova-apps-search firefox
  [ "${lines[0]}" = "Firefox  org.mozilla.firefox  (Arch Linux, Flathub)  installed" ]
  run nova-apps-search nothing-like-it
  [ "$status" -eq 1 ]
  [ "$output" = "Nothing found for: nothing-like-it" ]
}

@test "info: where it comes from, by ID, package or name; one word for one app" {
  have '[{"app":"org.gimp.GIMP","installation":"user","version":"3.0.4"}]' '{}'
  run nova-apps-info gimp
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "GNU Image Manipulation Program" ]
  [[ $output == *"From        Arch Linux 3.0.4-1; or Flathub 3.0.4"* ]]
  [[ $output == *"Installed   Flathub 3.0.4 (user)"* ]]
  run nova-apps-info chrome
  [ "${lines[0]}" = "Google Chrome" ]
  [[ $output == *"From        Nova, built here from the maker's release"* ]]
  run nova-apps-info nothing
  [ "$status" -eq 1 ]
  [[ $output == *"no app called 'nothing'; nova apps search nothing looks for it"* ]]
}

@test "list: the installed apps, where from, and Nova's own said" {
  have '[{"app":"org.gimp.GIMP","installation":"user","version":"3.0.4"}]' '{"firefox":"145.0-1","tuxpaint":"1"}' '["firefox"]' '["tuxpaint"]'
  run nova-apps-list
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 3 ]
  [[ ${lines[0]} == "Firefox "*"Arch Linux "*"org.mozilla.firefox" ]]
  [[ ${lines[1]} == "GNU Image Manipulation Program "*"Flathub "*"org.gimp.GIMP" ]]
  [[ ${lines[2]} == "Tux Paint "*"Arch Linux, part of Nova "*"tuxpaint.desktop" ]]
}

# --- installing ------------------------------------------------------------------

@test "install: from Arch, the first place, through pkexec and nova-apps-apply" {
  run nova-apps-job install gimp
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "pkexec $SCRATCH/apply install gimp" ]
}

@test "install --from flathub: into the user's own installation, Flathub added from Nova's file" {
  run nova-apps-job install org.gimp.GIMP --from flathub
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$CALLS")" = "flatpak remote-add --user --if-not-exists flathub $NOVA_PATH/apps/flathub.flatpakrepo" ]
  [ "$(sed -n 2p "$CALLS")" = "flatpak install --user -y flathub app/org.gimp.GIMP/x86_64/stable" ]
}

@test "install: an app installed already, and a place it does not come from" {
  have '[]' '{"firefox":"145.0-1"}'
  run nova-apps-job install firefox --from flathub
  [ "$status" -eq 0 ]
  [ "$output" = "Firefox is installed already." ]
  [ ! -s "$CALLS" ]
  run nova-apps-job install pinta --from arch
  [ "$status" -eq 1 ]
  [[ $output == *"Pinta does not come from Arch Linux"* ]]
}

@test "install --status: how far, in status.json under the app's ID, and the log beside it" {
  printf 'Installing 1/2… ████ 50%%\nInstalling 2/2… ████ 100%%\n' >"$SCRATCH/flatpak-out"
  run nova-apps-job install Pinta --status
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(status_of com.github.PintaProject.Pinta state)" = done ]
  [ "$(status_of com.github.PintaProject.Pinta progress)" = 100 ]
  [ "$(status_of com.github.PintaProject.Pinta source)" = flathub ]
  grep -q 'Installing 2/2' "$XDG_RUNTIME_DIR/nova/apps/com.github.PintaProject.Pinta.log"
}

@test "install --status: a failure in words, and the next one keeps the last's entry" {
  printf 'error: Unable to load summary from remote flathub: Could not resolve hostname\n' >"$SCRATCH/flatpak-out"
  echo 1 >"$SCRATCH/flatpak-status"
  run nova-apps-job install pinta --status
  [ "$status" -eq 1 ]
  [ "$(status_of com.github.PintaProject.Pinta state)" = failed ]
  [ "$(status_of com.github.PintaProject.Pinta error)" = "could not download it; check the connection and try again" ]
  rm "$SCRATCH/flatpak-out" "$SCRATCH/flatpak-status"
  run nova-apps-job install gimp --status
  [ "$(status_of org.gimp.GIMP state)" = done ]
  [ "$(status_of com.github.PintaProject.Pinta state)" = failed ]
}

@test "install --status: pacman's progress through nova-apps-apply" {
  printf 'Packages (3) gegl-0.4 babl-0.1 gimp-3.0.4-1\n gimp-3.0.4-1 downloading...\n(1/3) installing babl...\n(3/3) installing gimp...\n:: Running post-transaction hooks...\n' >"$SCRATCH/apply-out"
  run nova-apps-job install gimp --status
  [ "$status" -eq 0 ]
  [ "$(status_of org.gimp.GIMP state)" = done ]
  [ "$(status_of org.gimp.GIMP source)" = arch ]
}

@test "install: the password not given cancels; refused, said so" {
  echo 126 >"$SCRATCH/pkexec-status"
  run nova-apps-job install gimp --status
  [ "$status" -eq 2 ]
  [ "$(status_of org.gimp.GIMP state)" = cancelled ]
  echo 75 >"$SCRATCH/pkexec-status"
  run nova-apps-job install gimp --status
  [ "$status" -eq 1 ]
  [ "$(status_of org.gimp.GIMP error)" = "Nova is installing an update or another app; try again once it is done" ]
  echo 3 >"$SCRATCH/pkexec-status"
  printf "nova-apps-apply: this computer's packages are older than its package lists (glibc): update Nova first, in Settings → Software Update\n" >"$SCRATCH/apply-out"
  run nova-apps-job install gimp --status
  [ "$(status_of org.gimp.GIMP error)" = "this computer's packages are older than its package lists (glibc): update Nova first, in Settings → Software Update" ]
}

@test "install --status: stopped from outside, it says so rather than staying under way" {
  # As systemd stops a service: every process of it told to end.
  stub flatpak '[[ $1 != install ]] || { echo $$ >"$SCRATCH/flatpak-pid"; exec sleep 30; }'
  nova-apps-job install pinta --status &
  job=$!
  for _ in $(seq 100); do
    [[ -s $SCRATCH/flatpak-pid ]] && break
    sleep 0.1
  done
  kill -TERM "$job" "$(cat "$SCRATCH/flatpak-pid")"
  wait "$job" || true
  [ "$(status_of com.github.PintaProject.Pinta state)" = failed ]
  [ "$(status_of com.github.PintaProject.Pinta error)" = "it stopped before it was done (status 143)" ]
}

@test "install: Chrome is built by nova apps install, then installed as an update installs it" {
  stub nova-apps-install 'echo "nova-apps-install $*" >>"$CALLS"
    if [[ $1 == --build ]]; then echo "built google-chrome abc123 $2/google-chrome.pkg.tar.zst" >"$2/result"; fi'
  run nova-apps-job install chrome
  [ "$status" -eq 0 ]
  [[ $(sed -n 1p "$CALLS") == "nova-apps-install --build "*" --only google-chrome" ]]
  # Built in a folder of this account's own in /tmp, the one place root
  # takes a package from, never in ~/.cache; gone once it is in.
  [[ $(sed -n 2p "$CALLS") =~ ^pkexec\ $SCRATCH/apply\ built\ (/tmp/nova-apps-build\.[A-Za-z0-9]+)/google-chrome\.pkg\.tar\.zst$ ]]
  [ ! -e "${BASH_REMATCH[1]}" ]
  [ "$(sed -n 3p "$CALLS")" = "nova-apps-install --record google-chrome abc123" ]
}

@test "install: Chrome's package refused by nova-update-apply says why, not who" {
  stub nova-apps-install 'if [[ $1 == --build ]]; then echo "built google-chrome abc123 $2/google-chrome.pkg.tar.zst" >"$2/result"; fi'
  echo 1 >"$SCRATCH/pkexec-status"
  printf 'nova update: pacman failed; check its output above.\n' >"$SCRATCH/apply-out"
  run nova-apps-job install chrome --status
  [ "$status" -eq 1 ]
  [ "$(status_of com.google.Chrome error)" = "pacman failed; check its output above." ]
  # In a terminal it said so itself, and the App Center's job says what failed.
  run nova-apps-job install chrome
  [ "$status" -eq 1 ]
  [ "${lines[0]}" = "nova update: pacman failed; check its output above." ]
  [ "${lines[1]}" = "nova-apps-job: pacman could not install it" ]
  # A later release's root step says it under its own name.
  printf 'nova-update-apply: pacman failed; check its output above.\n' >"$SCRATCH/apply-out"
  run nova-apps-job install chrome --status
  [ "$(status_of com.google.Chrome error)" = "pacman failed; check its output above." ]
}

# A pacman hook that warns under its own name as pacman fails is not why it
# failed: the App Center says what failed.
@test "install: another program's warning in the log is not the reason" {
  echo 1 >"$SCRATCH/pkexec-status"
  printf ':: Running post-transaction hooks...\nnova-hw-apply: could not read the GPU list; leaving it as it was\n' >"$SCRATCH/apply-out"
  run nova-apps-job install gimp --status
  [ "$status" -eq 1 ]
  [ "$(status_of org.gimp.GIMP error)" = "pacman could not install it" ]
}

@test "install: a recipe that changed is held, and said so" {
  stub nova-apps-install 'if [[ $1 == --build ]]; then echo "held google-chrome" >"$2/result"; fi'
  run nova-apps-job install chrome
  [ "$status" -eq 1 ]
  [[ $output == *"its recipe changed since Nova last built it"* ]]
}

# --- removing --------------------------------------------------------------------

@test "remove: from where it is, Flathub's with the runtimes no app uses" {
  have '[{"app":"org.gimp.GIMP","installation":"user","version":"3.0.4"}]' '{}'
  run nova-apps-remove gimp
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$CALLS")" = "flatpak uninstall --user -y --noninteractive --delete-data org.gimp.GIMP" ]
  [ "$(sed -n 2p "$CALLS")" = "flatpak uninstall --user -y --noninteractive --unused" ]
  have '[]' '{"gimp":"3.0.4-1"}'
  : >"$CALLS"
  run nova-apps-remove gimp
  [ "$(cat "$CALLS")" = "pkexec $SCRATCH/apply remove gimp" ]
}

@test "remove: one not installed has nothing to do" {
  run nova-apps-remove gimp
  [ "$status" -eq 0 ]
  [ "$output" = "GNU Image Manipulation Program is not installed." ]
  [ ! -s "$CALLS" ]
}

# --- nova apps install, the App Center's way ---------------------------------------

@test "nova apps install <app> is the App Center's install" {
  stub nova-apps-job 'echo "nova-apps-job $*" >>"$CALLS"'
  run "$REPO_ROOT/src/cli/bin/nova-apps-install" org.gimp.GIMP --from flathub
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "nova-apps-job install org.gimp.GIMP --from flathub" ]
}

# --- the App Center's own -------------------------------------------------------------

@test "run: a user service per app, which the window can close on" {
  stub systemctl 'exit 3'
  stub systemd-run 'echo "systemd-run $*" >>"$CALLS"'
  run nova-apps-run install org.gimp.GIMP --from flathub
  [ "$status" -eq 0 ]
  [[ $(cat "$CALLS") == "systemd-run --user --quiet --collect --unit=nova-apps-org.gimp.GIMP --service-type=exec --setenv=PATH="*" -- $BIN/nova-apps-job install org.gimp.GIMP --from flathub --status" ]]
  run nova-apps-run install 'org.gimp.GIMP; rm -rf ~'
  [ "$status" -eq 2 ]
  run nova-apps-run install org.gimp.GIMP --force
  [ "$status" -eq 2 ]
}

@test "run: one for the app under way already, nothing more" {
  stub systemctl 'exit 0'
  stub systemd-run 'echo "systemd-run $*" >>"$CALLS"'
  run nova-apps-run remove org.gimp.GIMP
  [ "$status" -eq 0 ]
  [ ! -s "$CALLS" ]
}

@test "refresh: Flathub's catalog once a day, into the user's installation" {
  export FLATPAK_USER_DIR="$SCRATCH/flatpak"
  stamp=$FLATPAK_USER_DIR/appstream/flathub/$(uname -m)/.timestamp
  mkdir -p "$(dirname "$stamp")"
  touch "$stamp"
  run nova-apps-refresh
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$CALLS" ]
  touch -d '2 days ago' "$stamp"
  run nova-apps-refresh
  [ "$status" -eq 0 ]
  [ "$output" = updated ]
  [ "$(sed -n 2p "$CALLS")" = "flatpak update --user --appstream flathub" ]
  echo 1 >"$SCRATCH/flatpak-status"
  run nova-apps-refresh --force
  [ "$status" -eq 1 ]
  [[ $output == *"could not reach Flathub"* ]]
}

@test "size: the package and what it needs that is not installed, in bytes" {
  stub pacman 'case $1 in
    -Sp) printf "gimp\ngegl\n" ;;
    -Si) printf "Name : gimp\nDownload Size : 20.00 MiB\nInstalled Size : 100.00 MiB\nName : gegl\nDownload Size : 512.00 KiB\nInstalled Size : 2.00 MiB\n" ;;
  esac'
  run nova-apps-size gimp
  [ "$status" -eq 0 ]
  [ "$output" = "21495808 106954752" ]
  run nova-apps-size -- '--rf'
  [ "$status" -eq 2 ]
  run nova-apps-size gimp '-dd'
  [ "$status" -eq 2 ]
}

@test "size: with what its recipe installs with it, and this computer's graphics drivers where pacman would pick NVIDIA's" {
  # pacman picks NVIDIA's 32-bit driver unless given one.
  stub pacman 'echo "pacman $*" >>"$CALLS"
    case $1 in
    -Sp) shift 4
      printf "%s\n" "$@"
      [[ " $* " == *" lib32-vulkan-intel "* ]] || echo lib32-nvidia-utils ;;
    -Si) for p in "${@:3}"; do printf "Name : %s\nDownload Size : 1.00 MiB\nInstalled Size : 2.00 MiB\n" "$p"; done ;;
    esac'
  stub hw '[[ $1 == --needed-by ]] || exit 2; grep -q "^lib32-" && printf "%s\n" mesa vulkan-intel lib32-mesa lib32-vulkan-intel'
  NOVA_HW_PACKAGES=$SCRATCH/bin/hw run nova-apps-size steam umu-launcher
  [ "$status" -eq 0 ]
  grep -qx 'pacman -Sp --print-format %n -- steam umu-launcher mesa vulkan-intel lib32-mesa lib32-vulkan-intel' "$CALLS"
  # Six packages of a MiB each, none of them NVIDIA's.
  [ "$output" = "6291456 12582912" ]
  fails grep -q -- '-Si.*nvidia' "$CALLS"
  # An app that needs no driver is sized as it is.
  stub hw 'cat >/dev/null'
  : >"$CALLS"
  NOVA_HW_PACKAGES=$SCRATCH/bin/hw run nova-apps-size gimp
  [ "$(grep -c -- -Sp "$CALLS")" -eq 1 ]
}

@test "size: a portable Nova's drivers are a portable one's, as nova-apps-apply installs them" {
  stub pacman 'case $1 in
    -Sp) shift 4; printf "%s\n" "$@" ;;
    -Si) for p in "${@:3}"; do printf "Name : %s\nDownload Size : 1.00 MiB\nInstalled Size : 2.00 MiB\n" "$p"; done ;;
    esac'
  stub hw 'echo "hw $*" >>"$CALLS"; cat >/dev/null'
  touch "$SCRATCH/portable"
  NOVA_HW_PACKAGES=$SCRATCH/bin/hw run nova-apps-size steam
  [ "$status" -eq 0 ]
  grep -qx 'hw --portable --needed-by' "$CALLS"
}

@test "size: an extra the release's repositories lack is left out, as nova-apps-apply leaves it out" {
  # pacman -Sp fails whole on one name it does not know.
  stub pacman 'echo "pacman $*" >>"$CALLS"
    case $1 in
    -Sp) shift 4
      [[ " $* " != *" gone-plugin "* ]] || exit 1
      printf "%s\n" "$@" ;;
    -Si) [[ $# -gt 3 || $3 != gone-plugin ]] || exit 1
      for p in "${@:3}"; do printf "Name : %s\nDownload Size : 1.00 MiB\nInstalled Size : 2.00 MiB\n" "$p"; done ;;
    esac'
  stub hw 'cat >/dev/null'
  NOVA_HW_PACKAGES=$SCRATCH/bin/hw run nova-apps-size vlc vlc-plugins-all gone-plugin
  [ "$status" -eq 0 ]
  [ "$output" = "2097152 4194304" ]
  grep -qx 'pacman -Sp --print-format %n -- vlc vlc-plugins-all' "$CALLS"
}

@test "store: the window on an app's page, an appstream:// link's, a search, or its Updates" {
  stub nova-shell 'echo "nova-shell $*" >>"$CALLS"'
  nova-apps-store appstream://org.gimp.GIMP
  nova-apps-store --search image editor
  nova-apps-store
  nova-apps-store --updates
  [ "$(sed -n 1p "$CALLS")" = 'nova-shell shell summon nova.store {"app":"org.gimp.GIMP"}' ]
  [ "$(sed -n 2p "$CALLS")" = 'nova-shell shell summon nova.store {"search":"image editor"}' ]
  [ "$(sed -n 3p "$CALLS")" = 'nova-shell shell summon nova.store {}' ]
  [ "$(sed -n 4p "$CALLS")" = 'nova-shell shell summon nova.store {"page":"updates"}' ]
  run nova-apps-store --updates now
  [ "$status" -eq 2 ]
}

@test "behind: Chrome and VS Code against the AUR, Flathub's in each installation, both versions" {
  stub nova-apps-install '[[ $1 == --behind ]] && echo "google-chrome 141.0-1 142.0-1"'
  stub flatpak 'case "$1 $2" in
    "list --user") printf "org.gimp.GIMP\t3.0.4\tGIMP\norg.kde.krita\t5.2\tKrita\norg.example.Bare\t\tBare\n" ;;
    "list --system") printf "com.valvesoftware.Steam\t1.0\tSteam\n" ;;
    "remote-ls --user") printf "org.gimp.GIMP\t3.0.6\ncom.valvesoftware.Steam\t1.1\norg.example.Bare\t\n" ;;
    "remote-ls --system") printf "com.valvesoftware.Steam\t1.1\n" ;;
  esac'
  run nova-apps-behind
  [ "$status" -eq 0 ]
  [ "$(jq -c .unreachable <<<"$output")" = '[]' ]
  [ "$(jq -c '.apps[0]' <<<"$output")" = '{"kind":"nova","package":"google-chrome","version":"141.0-1","newer":"142.0-1"}' ]
  # Steam's update is the system's alone: listed under the user's, it is not
  # theirs. An app with no version keeps its name.
  [ "$(jq -c '[.apps[1:][] | [.app, .name, .installation, .version, .newer]]' <<<"$output")" = \
    '[["org.gimp.GIMP","GIMP","user","3.0.4","3.0.6"],["org.example.Bare","Bare","user","",""],["com.valvesoftware.Steam","Steam","system","1.0","1.1"]]' ]
}

@test "behind: the AUR or Flathub out of reach is said, and the other still answers" {
  stub nova-apps-install 'exit 1'
  stub flatpak 'case "$1 $2" in
    "list --user") printf "org.gimp.GIMP\t3.0.4\n" ;;
    "list --system") ;;
    remote-ls*) echo "error: Unable to load summary from remote flathub" >&2; exit 1 ;;
  esac'
  run nova-apps-behind
  [ "$status" -eq 0 ]
  [ "$output" = '{"apps":[],"unreachable":["aur","flathub"]}' ]
  # No Flathub app installed: Flathub is not asked.
  stub flatpak 'case $1 in list) ;; *) echo "flatpak $*" >>"$CALLS"; exit 1 ;; esac'
  stub nova-apps-install '[[ $1 == --behind ]]'
  run nova-apps-behind
  [ "$output" = '{"apps":[],"unreachable":[]}' ]
  fails grep -q remote-ls "$CALLS"
}

@test "shots: kept beside the catalog in the state, never the cache's, and one not shown for 30 days goes" {
  export XDG_STATE_HOME="$SCRATCH/state"
  stub curl 'while (($#)); do [[ $1 == -o ]] && out=$2; shift; done; echo curl >>"$CALLS"; printf picture >"$out"'
  local url=https://dl.flathub.org/media/a.png hash shots=$SCRATCH/state/nova/apps/shots
  hash=$(printf '%s' "$url" | sha256sum | cut -c1-32)
  # What an older Nova kept in the cache, or another program put there: not
  # read.
  mkdir -p "$XDG_CACHE_HOME/nova/apps/shots"
  printf planted >"$XDG_CACHE_HOME/nova/apps/shots/$hash.png"
  run nova-apps-shots "$url"
  [ "$status" -eq 0 ]
  [ "$output" = "$url	$shots/$hash.png" ]
  [ "$(cat "$shots/$hash.png")" = picture ]
  # Shown again: the file kept, and kept 30 days more; one not shown for
  # longer goes.
  touch -d '20 days ago' "$shots/$hash.png"
  printf old >"$shots/old.png"
  touch -d '40 days ago' "$shots/old.png"
  run nova-apps-shots "$url"
  [ "$output" = "$url	$shots/$hash.png" ]
  [ "$(grep -c curl "$CALLS")" -eq 1 ]
  [ ! -e "$shots/old.png" ]
  [ "$(($(date +%s) - $(stat -c %Y "$shots/$hash.png")))" -lt 60 ]
}

@test "behind: Flathub's answer is never written through a link put where it is kept" {
  stub nova-apps-install 'true'
  stub flatpak 'case "$1 $2" in
    "list --user") printf "org.gimp.GIMP\t3.0.4\tGIMP\taaa\n" ;;
    "list --system") ;;
    "remote-ls --user") printf "org.gimp.GIMP\t3.0.6\n" ;;
  esac'
  printf 'mine\n' >"$SCRATCH/bashrc"
  mkdir -p "$XDG_RUNTIME_DIR/nova" "$SCRATCH/victim"
  # In place of the file, and of the part it was once written to first.
  ln -s "$SCRATCH/bashrc" "$XDG_RUNTIME_DIR/nova/flathub-updates-user"
  ln -s "$SCRATCH/bashrc" "$XDG_RUNTIME_DIR/nova/flathub-updates-user.part"
  run nova-apps-behind
  [ "$(jq -c '[.apps[] | .newer]' <<<"$output")" = '["3.0.6"]' ]
  [ "$(cat "$SCRATCH/bashrc")" = mine ]
  [ ! -L "$XDG_RUNTIME_DIR/nova/flathub-updates-user" ]
  rm -r "$XDG_RUNTIME_DIR/nova"
  ln -s "$SCRATCH/victim" "$XDG_RUNTIME_DIR/nova"
  run nova-apps-behind
  [ "$(jq -c '[.apps[] | .newer]' <<<"$output")" = '["3.0.6"]' ]
  [ -z "$(ls -A "$SCRATCH/victim")" ]
}

@test "behind: Flathub's answer is kept in the runtime folder: one an app put in the cache is never read" {
  stub nova-apps-install 'true'
  stub flatpak 'case "$1 $2" in
    "list --user") printf "org.gimp.GIMP\t3.0.4\tGIMP\taaa\n" ;;
    "list --system") ;;
    "remote-ls --user") printf "org.gimp.GIMP\t3.0.6\n" ;;
  esac'
  # A Flatpak app given xdg-cache keeps an answer there, for the apps
  # installed now, that has no update, and so hides GIMP's.
  local key
  key=$(printf 'org.gimp.GIMP\t3.0.4\tGIMP\taaa\n' | md5sum)
  mkdir -p "$XDG_CACHE_HOME/nova"
  printf '%s\n%s\n' "$(date +%s)" "${key%% *}" >"$XDG_CACHE_HOME/nova/flathub-updates-user"
  run nova-apps-behind
  [ "$(jq -c '[.apps[] | .newer]' <<<"$output")" = '["3.0.6"]' ]
  [ "$(sed -n 3p "$XDG_RUNTIME_DIR/nova/flathub-updates-user")" = "org.gimp.GIMP	3.0.6" ]
}

@test "behind: Flathub's answer is kept half an hour, while its apps are the same; --refresh asks anew" {
  stub nova-apps-install 'echo "nova-apps-install $*" >>"$CALLS"'
  printf 'org.gimp.GIMP\t3.0.4\tGIMP\taaa\n' >"$SCRATCH/have"
  stub flatpak 'case "$1 $2" in
    "list --user") cat "$SCRATCH/have" ;;
    "list --system") ;;
    "remote-ls --user") echo remote-ls >>"$CALLS"; printf "org.gimp.GIMP\t3.0.6\n" ;;
  esac'
  run nova-apps-behind
  [ "$(jq -c '[.apps[] | .newer]' <<<"$output")" = '["3.0.6"]' ]
  run nova-apps-behind
  [ "$(jq -c '[.apps[] | .newer]' <<<"$output")" = '["3.0.6"]' ]
  [ "$(grep -c remote-ls "$CALLS")" -eq 1 ]
  [ "$(grep -c '^nova-apps-install --behind$' "$CALLS")" -eq 2 ]
  # Updated: its commit moved, and Flathub is asked again.
  printf 'org.gimp.GIMP\t3.0.6\tGIMP\tbbb\n' >"$SCRATCH/have"
  run nova-apps-behind
  [ "$(grep -c remote-ls "$CALLS")" -eq 2 ]
  # Asked to: both anew, the AUR too.
  run nova-apps-behind --refresh
  [ "$status" -eq 0 ]
  [ "$(grep -c remote-ls "$CALLS")" -eq 3 ]
  grep -qx 'nova-apps-install --behind --fresh' "$CALLS"
  # Old: asked again.
  NOVA_UPDATE_CHECK_TTL=0 run nova-apps-behind
  [ "$(grep -c remote-ls "$CALLS")" -eq 4 ]
  # Kept with a time ahead of now, which would keep it for good: asked again.
  sed -i "1s/.*/$(($(date +%s) + 86400))/" "$XDG_RUNTIME_DIR/nova/flathub-updates-user"
  run nova-apps-behind
  [ "$(grep -c remote-ls "$CALLS")" -eq 5 ]
  run nova-apps-behind --now
  [ "$status" -eq 2 ]
  [[ $output == "Usage: nova-apps-behind [--refresh]" ]]
}

@test "installed: Chrome to come, as the browser service waits for it, or given up on, from its marks" {
  export NOVA_BROWSER_PENDING=$SCRATCH/browser-pending NOVA_BROWSER_FAILED=$SCRATCH/browser-failed
  stub pacman 'exit 0'
  # NetworkManager's answers, from files: online and not metered by default.
  stub busctl 'case $6 in State) echo "u $(cat "$SCRATCH/state" 2>/dev/null || echo 70)" ;; Metered) echo "u $(cat "$SCRATCH/metered" 2>/dev/null || echo 4)" ;; esac'
  run "$BIN/nova-apps-installed"
  [ "$(jq -r .browser <<<"$output")" = "" ]
  touch "$NOVA_BROWSER_FAILED"
  run "$BIN/nova-apps-installed"
  [ "$(jq -r .browser <<<"$output")" = failed ]
  # To come: online, the service tries on its own; Get tries now.
  touch "$NOVA_BROWSER_PENDING"
  run "$BIN/nova-apps-installed"
  [ "$(jq -r .browser <<<"$output")" = later ]
  echo 3 >"$SCRATCH/metered"
  run "$BIN/nova-apps-installed"
  [ "$(jq -r .browser <<<"$output")" = metered ]
  echo 20 >"$SCRATCH/state"
  run "$BIN/nova-apps-installed"
  [ "$(jq -r .browser <<<"$output")" = offline ]
  # No NetworkManager to ask: as the service, which then tries the AUR.
  stub busctl 'exit 1'
  run "$BIN/nova-apps-installed"
  [ "$(jq -r .browser <<<"$output")" = later ]
  # Installed, however it came: no mark is said.
  stub pacman '[[ $1 == -Q && -z ${2:-} ]] && echo "google-chrome 142.0-1"; exit 0'
  run "$BIN/nova-apps-installed"
  [ "$(jq -r .browser <<<"$output")" = "" ]
}

@test "Chrome given up on after setup is no longer, once it is installed: a pacman hook clears the mark" {
  local hook=$REPO_ROOT/src/apps/hooks/50-nova-browser-installed.hook
  [ "$(sed -n 's/^Target = //p' "$hook")" = google-chrome ]
  [ "$(sed -n 's/^Operation = //p' "$hook" | paste -sd,)" = Install,Upgrade ]
  [ "$(sed -n 's/^Exec = //p' "$hook")" = "/usr/bin/rm -f /var/lib/nova/browser-failed" ]
  grep -qx 'BROWSER_FAILED=${NOVA_BROWSER_FAILED:-/var/lib/nova/browser-failed}' "$BIN/nova-apps-installed"
}

# --- the front page's file -----------------------------------------------------------

@test "featured: Popular and the kinds; an app is in one kind, and Popular once" {
  file=$BATS_TEST_DIRNAME/../../../src/apps/data/featured
  run awk '!/^#/ && NF { print $1 }' "$file"
  [ "$status" -eq 0 ]
  keys=$(sort -u <<<"$output" | tr '\n' ' ')
  [ "$keys" = "create develop internet learn media play popular utilities work " ]
  [ "$(awk '$1 == "popular"' "$file" | wc -l)" -ge 10 ]
  run awk '!/^#/ && NF && $1 != "popular" { print $2 }' "$file"
  [ -z "$(sort <<<"$output" | uniq -d)" ]
  run awk '$1 == "popular" { print $2 }' "$file"
  [ -z "$(sort <<<"$output" | uniq -d)" ]
}
