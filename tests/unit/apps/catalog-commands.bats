#!/usr/bin/env bats

# nova-apps-installed, nova apps list and nova apps search, which the
# catalog's Rust answers (nova-apps-catalog --installed, --list-installed,
# --search), against their jq versions (fixtures/jq, as they were before):
# the same answers, in the same order, byte for byte, on the same catalog and
# what stubbed flatpak, pacman and busctl say is installed. Then what each
# says, in words.

load ../test_helper

BIN=$REPO_ROOT/src/apps/bin
JQ=$FIXTURES/jq

# nova-apps-catalog is built once for these (src/apps).
setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-apps)
  else
    # Without cargo, a nova-apps-catalog left in target/ would be of other code.
    export NOVA_APPS_UNBUILT=1
  fi
}

setup() {
  [[ -z ${NOVA_APPS_UNBUILT:-} ]] || needs "cargo, to build nova-apps-catalog"
  setup_scratch
  mkdir -p "$SCRATCH/bin" "$SCRATCH/home"
  ln -s "${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-apps-catalog" "$SCRATCH/bin/nova-apps-catalog"
  # A computer of the test's own, with no catalog to make the catalog from:
  # nova-apps-catalog makes an empty one and its stamp, and the test puts the
  # fixture's apps in place of it, which it serves while nothing changes.
  export HOME=$SCRATCH/home NOVA_APPS_DIR=$SCRATCH/apps NOVA_PATH=$SCRATCH/share
  export NOVA_APPS_SWCATALOG=$SCRATCH/none NOVA_APPS_SYNC=$SCRATCH/none
  export FLATPAK_USER_DIR=$SCRATCH/flatpak FLATPAK_SYSTEM_DIR=$SCRATCH/no-flatpak
  export NOVA_BROWSER_PENDING=$SCRATCH/browser-pending NOVA_BROWSER_FAILED=$SCRATCH/browser-failed
  "$SCRATCH/bin/nova-apps-catalog" --force >/dev/null
  catalog "$FIXTURES/catalog.json"
  # What is installed: each answer from a file, none failing unless a test
  # says.
  stub flatpak 'case "$1 $2" in
    "list --app") /usr/bin/cat "$SCRATCH/flatpak-apps" ;;
    "list --runtime") /usr/bin/cat "$SCRATCH/flatpak-runtimes" ;;
  esac
  exit "$(/usr/bin/cat "$SCRATCH/flatpak-status" 2>/dev/null || echo 0)"'
  stub pacman 'case "$*" in
    -Q) /usr/bin/cat "$SCRATCH/pacman-q" ;;
    -Qqe) /usr/bin/cat "$SCRATCH/pacman-qqe" ;;
    "-Qi nova") /usr/bin/cat "$SCRATCH/pacman-qi" || exit 1 ;;
  esac'
  stub busctl 'case $6 in
    State) echo "u $(/usr/bin/cat "$SCRATCH/state" 2>/dev/null || echo 70)" ;;
    Metered) echo "u $(/usr/bin/cat "$SCRATCH/metered" 2>/dev/null || echo 4)" ;;
  esac'
  : >"$SCRATCH/flatpak-apps"
  : >"$SCRATCH/flatpak-runtimes"
  : >"$SCRATCH/pacman-q"
  : >"$SCRATCH/pacman-qqe"
}

teardown() { teardown_scratch; }

stub() { # name body
  printf '#!/bin/bash\n%s\n' "$2" >"$SCRATCH/bin/$1"
  chmod +x "$SCRATCH/bin/$1"
}

# The catalog's apps: <file>'s, in catalog.json, and in list.json in brief,
# as nova-apps-catalog writes them (catalog.rs, write_brief).
catalog() { # file
  cp "$1" "$NOVA_APPS_DIR/catalog.json"
  jq -c '{format, built, flathub, arch, pages: "pages", apps: [.apps[]
    | {id, name, summary, category, icon, iconName, desktop, keywords,
       sources: [.sources[] | if .kind == "flathub" then {kind, app}
         elif .kind == "nova" then {kind, package} else {kind, package, desktop, with} end
         | with_entries(select(.value != null))],
       featured, position, popular, rank, page: (.id + ".json")}
    | with_entries(select(.value != null))]}' "$1" >"$NOVA_APPS_DIR/list.json"
}

# What the jq version said and what the Rust says, each with its status.
old() { PATH="$JQ:$SCRATCH/bin:$PATH" "$@" 2>&1; echo "status $?"; }
new() { PATH="$BIN:$SCRATCH/bin:$PATH" "$@" 2>&1; echo "status $?"; }

same() { # command...
  local a b
  a=$(old "$@")
  b=$(new "$@")
  if [[ $a != "$b" ]]; then
    echo "$* differs:"
    diff <(echo "$a") <(echo "$b") || true
    return 1
  fi
}

# Apps that sort and score alike but for case, accents and the catalog's
# order (B tool before a tool, which matches as well), beside the
# fixture's.
more_apps() {
  jq '.apps += [
    {id: "b.tool", name: "B tool", summary: "Paint, \"quoted\" \\ and tabbed", category: "work", keywords: "Image  draw", sources: [{kind: "arch", package: "btool"}], rank: 0},
    {id: "a.tool", name: "a tool", category: "work", sources: [{kind: "arch", package: "atool"}], rank: 3},
    {id: "A.Tool", name: "A tool", category: "work", sources: [{kind: "flathub", app: "A.Tool"}], rank: 3},
    {id: "e.clair", name: "Éclair", summary: "Éditer des images", category: "work", sources: [{kind: "nova", package: "eclair"}, {kind: "flathub", app: "e.clair"}], rank: 7},
    {id: "z.paint", name: "zPaint", category: "create", sources: [{kind: "flathub", app: "z.paint"}]}]' \
    "$FIXTURES/catalog.json" >"$SCRATCH/more.json"
  catalog "$SCRATCH/more.json"
}

installed_state() {
  printf 'org.gimp.GIMP\tuser\t3.0.4\ncom.github.PintaProject.Pinta\tsystem\t\nA.Tool\tuser\t1 "x"\\y\ne.clair\tsystem\t2\ne.clair\tuser\t2\nbroken\n' >"$SCRATCH/flatpak-apps"
  printf 'runtime/org.gnome.Platform/x86_64/48\n\nruntime/org.kde.Platform/x86_64/6.9\n' >"$SCRATCH/flatpak-runtimes"
  printf 'atool 1-1\nbtool 2-1\neclair 3-1\nfirefox 145.0-1\ntuxpaint 0.9-1\nodd line here\n' >"$SCRATCH/pacman-q"
  printf 'firefox\natool\n' >"$SCRATCH/pacman-qqe"
  printf 'Name            : nova\nDepends On      : bash  eclair>=3  tuxpaint=0.9\n                  hyprland<1  None\nOptional Deps   : foo: why\n                  bar\n' >"$SCRATCH/pacman-qi"
}

@test "installed: the Rust answers as the jq did, byte for byte, in every state" {
  same nova-apps-installed
  installed_state
  same nova-apps-installed
  # Chrome to come, in each of NetworkManager's states, or given up on.
  touch "$NOVA_BROWSER_FAILED"
  same nova-apps-installed
  touch "$NOVA_BROWSER_PENDING"
  same nova-apps-installed
  echo 3 >"$SCRATCH/metered"
  same nova-apps-installed
  echo 20 >"$SCRATCH/state"
  same nova-apps-installed
  stub busctl 'exit 1'
  same nova-apps-installed
  # Chrome installed; flatpak failing; nova not installed.
  printf 'google-chrome 142.0-1\n' >>"$SCRATCH/pacman-q"
  echo 1 >"$SCRATCH/flatpak-status"
  rm "$SCRATCH/pacman-qi"
  same nova-apps-installed
  # No flatpak at all, and pacman failing.
  rm "$SCRATCH/bin/flatpak"
  stub pacman 'exit 1'
  same nova-apps-installed
}

@test "list: the Rust lists as the jq did, sorted and laid out alike, in a UTF-8 locale and in C" {
  more_apps
  LC_ALL=C.UTF-8 same nova-apps-list
  installed_state
  LC_ALL=C.UTF-8 same nova-apps-list
  LC_ALL=C same nova-apps-list
  # Nothing installed of the catalog's.
  printf 'other 1\n' >"$SCRATCH/pacman-q"
  : >"$SCRATCH/flatpak-apps"
  same nova-apps-list
  same nova-apps-list extra
}

@test "search: the Rust finds and orders as the jq did, word for word" {
  more_apps
  installed_state
  local q
  for q in paint Paint PAINT "image photographs" "photo edit" chrome "google chrome" browser \
    tool "a tool" "  tool  " t o e g é éclair Éclair draw image "image draw" quoted '\' '"' \
    org com. .desktop tux 'tux paint' nothing-like-it "paint nothing-like-it" firefox web "web browser" z; do
    # shellcheck disable=SC2086 # the words, as a shell passes them
    same nova-apps-search $q
    same nova-apps-search "$q"
  done
  same nova-apps-search
}

@test "search: every word must match, the front page's first" {
  run new nova-apps-search paint
  [ "${lines[0]}" = "Pinta  com.github.PintaProject.Pinta  (Flathub)" ]
  [ "${lines[2]}" = "Tux Paint  tuxpaint.desktop  (Arch Linux)" ]
  [ "${lines[-1]}" = "status 0" ]
  run new nova-apps-search image photographs
  [ "${lines[0]}" = "GNU Image Manipulation Program  org.gimp.GIMP  (Arch Linux, Flathub)" ]
  [ "${lines[1]}" = "    Create images and edit photographs" ]
}

@test "search: what is installed says so, and nothing found says that" {
  printf 'firefox 145.0-1\n' >"$SCRATCH/pacman-q"
  run new nova-apps-search firefox
  [ "${lines[0]}" = "Firefox  org.mozilla.firefox  (Arch Linux, Flathub)  installed" ]
  run new nova-apps-search nothing-like-it
  [ "$output" = $'Nothing found for: nothing-like-it\nstatus 1' ]
}

@test "list: the installed apps, where from, and Nova's own said" {
  printf 'org.gimp.GIMP\tuser\t3.0.4\n' >"$SCRATCH/flatpak-apps"
  printf 'firefox 145.0-1\ntuxpaint 1\n' >"$SCRATCH/pacman-q"
  printf 'Depends On      : tuxpaint\n' >"$SCRATCH/pacman-qi"
  run new nova-apps-list
  [ "${#lines[@]}" -eq 4 ]
  [[ ${lines[0]} == "Firefox "*"Arch Linux "*"org.mozilla.firefox" ]]
  [[ ${lines[1]} == "GNU Image Manipulation Program "*"Flathub "*"org.gimp.GIMP" ]]
  [[ ${lines[2]} == "Tux Paint "*"Arch Linux, part of Nova "*"tuxpaint.desktop" ]]
  [ "${lines[3]}" = "status 0" ]
}

@test "installed: Chrome to come, as the browser service waits for it, or given up on, from its marks" {
  browser() { new nova-apps-installed | /usr/bin/head -1 | jq -r .browser; }
  [ "$(browser)" = "" ]
  touch "$NOVA_BROWSER_FAILED"
  [ "$(browser)" = failed ]
  # To come: online, the service tries on its own; Get tries now.
  touch "$NOVA_BROWSER_PENDING"
  [ "$(browser)" = later ]
  echo 3 >"$SCRATCH/metered"
  [ "$(browser)" = metered ]
  echo 20 >"$SCRATCH/state"
  [ "$(browser)" = offline ]
  # No NetworkManager to ask: as the service, which then tries the AUR.
  stub busctl 'exit 1'
  [ "$(browser)" = later ]
  # Installed, however it came: no mark is said.
  printf 'google-chrome 142.0-1\n' >"$SCRATCH/pacman-q"
  [ "$(browser)" = "" ]
}

@test "the commands say when there is no catalog" {
  # Its folder a file: nothing can be made.
  rm -r "$NOVA_APPS_DIR"
  : >"$NOVA_APPS_DIR"
  run new nova-apps-search paint
  [[ $output == *"nova-apps-search: the App Center's catalog could not be made"*"status 1" ]]
  run new nova-apps-list
  [[ $output == *"nova-apps-list: the App Center's catalog could not be made"*"status 1" ]]
}
