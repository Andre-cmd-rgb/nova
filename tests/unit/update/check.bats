#!/usr/bin/env bats

# nova update check: what an upgrade would install, asked of the real pacman
# and repositories of the test's own (computer.bash).

load ../test_helper
load computer

setup_file() { make_computer; }

setup() {
  setup_scratch
  take_computer
  OUT=$HOME/.local/state/nova/updates.json
}

teardown() { teardown_scratch; }

check() { "$REPO_ROOT/src/update/nova-update-check" "$@"; }

# The names of a kind, in the answer's order.
names() { jq -r --arg kind "$1" '[.updates[] | select(.kind == $kind) | .name] | join(" ")' "$OUT"; }

ago() { # seconds: the last answer is that old
  jq --argjson t "$1" '.checked -= $t' "$OUT" >"$OUT.new"
  mv "$OUT.new" "$OUT"
  touch -d "@$((EPOCHSECONDS - $1))" "$OUT"
  # Nothing was installed since.
  touch -d "@$((EPOCHSECONDS - $1 - 60))" "$COMPUTER/db/local"
}

@test "everything an upgrade would install, by kind, Nova first" {
  check --json >"$SCRATCH/said"
  cmp "$SCRATCH/said" "$OUT"
  [ "$(names nova)" = nova ]
  [ "$(names app)" = painter ]
  [ "$(names system)" = "brushes daemon linux-test settled" ]
  [ "$(jq -r '.updates[0].name' "$OUT")" = nova ]
  [ "$(jq -c '.updates[] | select(.name == "painter") | del(.size)' "$OUT")" = \
    '{"name":"painter","old":"1:1.0-1","new":"1:1.1-2","repo":"cachyos","kind":"app"}' ]
  # New with this upgrade, so there is no old one.
  [ "$(jq -r '.updates[] | select(.name == "brushes") | .old' "$OUT")" = "" ]
  jq -e '(.updates[] | select(.name == "painter") | .size) > 2900000 and .download > 2900000
    and .download == ([.updates[].size] | add) and .error == null and .restart == false and .news == []' "$OUT"
  (($(jq .checked "$OUT") > EPOCHSECONDS - 60))
}

@test "an app that hides itself from the menus is no app" {
  rm "$COMPUTER/root/usr/share/applications/daemon.desktop"
  printf '[Desktop Entry]\nName=Daemon\n' >"$COMPUTER/root/usr/share/applications/daemon.desktop"
  check
  [ "$(names app)" = "daemon painter" ]
}

@test "the computer's own package lists stay as they are" {
  check
  [ ! -e "$COMPUTER/db/sync" ] || [ -z "$(ls "$COMPUTER/db/sync")" ]
  [ "$(installed nova)" = 2.0.0-1 ]
  [ ! -e "$COMPUTER/db/db.lck" ]
}

@test "an answer holds for an hour, and --refresh asks anew" {
  check
  rm -r "$COMPUTER/repos"
  ago 3000
  check --json >"$SCRATCH/said"
  jq -e '.error == null and (.updates | length) == 6' "$SCRATCH/said"
  check --json --refresh >"$SCRATCH/said"
  jq -e '.error != null' "$SCRATCH/said"
}

@test "servers that do not answer: an error, with the updates known before and their time" {
  check
  ago 4000
  before=$(jq .checked "$OUT")
  mv "$COMPUTER/repos" "$SCRATCH/away"
  check
  [ "$(jq -r .error "$OUT")" = "The package servers did not answer." ]
  [ "$(jq .checked "$OUT")" = "$before" ]
  [ "$(names app)" = painter ]
  # Not asked again at once, but after a minute.
  mv "$SCRATCH/away" "$COMPUTER/repos"
  check
  jq -e '.error != null' "$OUT"
  touch -d '2 minutes ago' "$OUT"
  check
  jq -e '.error == null' "$OUT"
}

@test "without a way out no server is waited for, and the answer says so" {
  check
  ago 4000
  before=$(jq .checked "$OUT")
  stub ip ''
  for name in curl flatpak paru; do stub "$name" "[[ \$* == *--cached* ]] || touch '$SCRATCH/asked'"; done
  mv "$BIN/pacman" "$BIN/pacman.real"
  stub pacman "[[ \$1 != -Sy ]] || touch '$SCRATCH/asked'; exec $BIN/pacman.real \"\$@\""
  run check --refresh
  [ "${lines[0]}" = "There is no network. Connect, then look again." ]
  [ ! -e "$SCRATCH/asked" ]
  [ "$(jq .checked "$OUT")" = "$before" ]
  [ "$(names app)" = painter ]
  # Nor where nothing was looked for yet.
  rm -r "${OUT%/*}"
  run check
  [ "$output" = "There is no network. Connect, then look again." ]
}

@test "once packages changed they are counted again, without the network" {
  check
  ago 600
  before=$(jq .checked "$OUT")
  pacman -U --noconfirm "$COMPUTER"/repos/nova/*.pkg.tar.gz >/dev/null
  rm -r "$COMPUTER/repos"
  check
  [ "$(names nova)" = "" ]
  [ "$(names app)" = painter ]
  jq -e --argjson t "$before" '.error == null and .checked == $t' "$OUT"
}

@test "--offline with no answer yet does nothing" {
  check --offline
  [ ! -e "$OUT" ]
}

@test "--offline after servers that never answered leaves the reason there, and the next look asks them" {
  mv "$COMPUTER/repos" "$SCRATCH/away"
  check
  [ -d "$HOME/.local/state/nova/pacman/sync" ]
  touch -d '+1 minute' "$COMPUTER/db/local"
  check --offline
  [ "$(jq -r .error "$OUT")" = "The package servers did not answer." ]
  mv "$SCRATCH/away" "$COMPUTER/repos"
  check
  jq -e '.error == null and .checked > 0' "$OUT"
}

@test "everything up to date" {
  pacman -Syu --noconfirm >/dev/null
  run check
  [ "$status" -eq 0 ]
  [ "$output" = "Everything is up to date." ]
  jq -e '.updates == [] and .download == 0' "$OUT"
}

@test "packages that do not fit together are named, and the rest is still listed" {
  package "$COMPUTER/repos/cachyos" painter 1:1.2-1 'depend = brushes>=4'
  repo-add -q "$COMPUTER/repos/cachyos/cachyos.db.tar.gz" "$COMPUTER/repos/cachyos/painter-1:1.2-1-any.pkg.tar.gz" >/dev/null
  check
  [[ $(jq -r .error "$OUT") == "These updates do not fit together yet: "*brushes* ]]
  [[ $(names system) == *linux-test* ]]
}

# What the servers have from now on. pacman fetches a list again only when it
# is newer by a second.
offer() { # name version
  package "$COMPUTER/repos/cachyos" "$@"
  repo-add -q "$COMPUTER/repos/cachyos/cachyos.db.tar.gz" "$COMPUTER/repos/cachyos/$1-$2-any.pkg.tar.gz" >/dev/null
  touch -d "@$((EPOCHSECONDS + ++offers))" "$COMPUTER/repos/cachyos/cachyos.db.tar.gz"
}

@test "a Qt the servers have before the Quickshell for it holds the updates back; a patch release does not" {
  # Arch's news are asked with it too.
  stub curl '[[ ${*: -1} != file://* ]] || exec /usr/bin/curl "$@"; exit 1'
  write_file "$FILES/quickshell/.BUILDINFO" $'format = 2\ninstalled = qt6-base-6.12.0-2-x86_64\ninstalled = sway-1.11-1-x86_64\n'
  offer quickshell 0.3.2-1.1
  offer qt6-base 6.12.0-2
  pacman -Sy --noconfirm quickshell qt6-base >/dev/null
  offer qt6-base 6.12.1-1.1
  check
  jq -e '.held == false and .error == null and any(.updates[]; .name == "qt6-base")' "$OUT"
  offer qt6-base 6.13.0-1.1
  check --refresh
  jq -e .held "$OUT"
  [ "$(jq -r .error "$OUT")" = "These updates do not fit together yet: Quickshell, which draws Nova's bar and menus, is built for Qt 6.12, and Qt is 6.13. Look again in a day or two." ]
  [[ $(names system) == *linux-test*qt6-base* ]]
  # Counted again without the network, they still wait.
  stub curl 'exit 1'
  check --offline
  jq -e '.held and (.error | test("Qt is 6.13"))' "$OUT"
  stub curl '[[ ${*: -1} != file://* ]] || exec /usr/bin/curl "$@"; exit 1'
  write_file "$FILES/quickshell/.BUILDINFO" $'installed = qt6-base-6.13.0-1-x86_64\n'
  offer quickshell 0.3.2-2.1
  check --refresh
  jq -e '.held == false and .error == null' "$OUT"
}

@test "a package of the person's own that holds the updates back is named" {
  package "$SCRATCH/own" hobby 1-1 'depend = settled=1.0'
  pacman -U --noconfirm "$SCRATCH"/own/*.pkg.tar.gz >/dev/null
  check
  [ "$(jq -r .error "$OUT")" = "hobby, which is not from the package servers, does not fit the new packages. Update or remove it." ]
  [[ $(names system) == *linux-test* ]]
}

@test "what an update that was cut off began with waits to be installed again" {
  cut_off
  check
  [ "$(jq -c '[.updates[] | [.name, .old, .new]]' "$OUT")" = '[["painter","1:1.1-2","1:1.1-2"],["settled","1.1-1","1.1-1"]]' ]
  jq -e '.error == null' "$OUT"
}

@test "and without a network too, as it is finished from what was downloaded" {
  check
  cut_off
  rm -r "$COMPUTER"/repos/*
  check --refresh
  [ "$(jq -c '[.updates[].name]' "$OUT")" = '["painter","settled"]' ]
  jq -e '.error == null' "$OUT"
  stub ip ''
  check --refresh
  [ "$(jq -c '[.updates[].name]' "$OUT")" = '["painter","settled"]' ]
  jq -e '.error == null' "$OUT"
}

@test "and a package that another program's installation left half there" {
  cut_off
  rm "$NOVA_UPDATE_UNFINISHED"
  check
  [ "$(jq -c '[.updates[] | [.name, .old, .new]]' "$OUT")" = '[["painter","1:1.1-2","1:1.1-2"]]' ]
  jq -e '.error == null' "$OUT"
}

@test "a package list that the power cut short is not counted from, and fetched anew" {
  check
  local size list=$HOME/.local/state/nova/pacman/sync/cachyos.db
  for size in 0 200 -40; do
    truncate -s "$size" "$list"
    check --offline
    [ ! -e "$list" ]
    [ "$(names app)" = painter ]
    check --refresh
    truncate -s "$size" "$list"
    # Packages changed, for which the lists that are here would do.
    touch "$COMPUTER/db/local"
    check
    jq -e '.error == null' "$OUT"
    [ "$(names app)" = painter ]
  done
}

@test "a package list spoiled on the way is fetched anew at the next look" {
  check
  echo '<html>Please sign in</html>' >"$HOME/.local/state/nova/pacman/sync/cachyos.db"
  check --refresh
  check --refresh
  jq -e '.error == null' "$OUT"
  [ "$(names app)" = painter ]
}

@test "a look that waits for the network holds up nobody" {
  check
  ago 50000
  stub systemd-ac-power 'exit 0'
  stub nm-online 'touch "$SCRATCH/waiting"; sleep 20; exit 1'
  check --background 3>&- &
  timeout 5 bash -c 'until [[ -e $SCRATCH/waiting ]]; do sleep 0.05; done'
  timeout 10 "$REPO_ROOT/src/update/nova-update-check" --json >/dev/null
  pkill -P "$!" || true
}

@test "Flatpak's updates, with their names and sizes" {
  stub flatpak 'case "$*" in
    "remote-ls --updates"*) printf "org.example.Draw\tDraw\t2.0\t12.5\u00a0MB\norg.example.Runtime\t\t\t800\u00a0kB\n" ;;
    list*) printf "org.example.Draw\t1.9\norg.example.Runtime\t\n" ;;
  esac'
  check
  [ "$(jq -c '[.updates[] | select(.kind == "flatpak")]' "$OUT")" = \
    '[{"name":"Draw","old":"1.9","new":"2.0","size":12500000,"repo":"flathub","kind":"flatpak","app":"org.example.Draw"},{"name":"org.example.Runtime","old":"","new":"","size":800000,"repo":"flathub","kind":"flatpak","app":"org.example.Runtime"}]' ]
}

@test "the AUR's updates are asked of its helper, and go when they are installed" {
  stub paru '[[ $1 == -Qua ]] && printf "steady 1.0-1 -> 2.0-1\nheld 1-1 -> 2-1 [ignored]\nnova 2.0.0-1 -> 3.13.1-1\n"'
  check
  [ "$(jq -c '.updates[] | select(.kind == "aur")' "$OUT")" = \
    '{"name":"steady","old":"1.0-1","new":"2.0-1","size":0,"repo":"aur","kind":"aur"}' ]
  stub paru 'exit 1'
  check --offline
  [ "$(names aur)" = steady ]
  package "$SCRATCH/aur" steady 2.0-1
  pacman -U --noconfirm "$SCRATCH"/aur/*.pkg.tar.gz >/dev/null
  check --offline
  [ "$(names aur)" = "" ]
}

@test "a new kernel or NVIDIA driver needs a restart" {
  write_file "$NOVA_MODULES_DIR/$(uname -r)/pkgbase" $'linux-test\n'
  check
  jq -e .restart "$OUT"
  echo another >"$NOVA_MODULES_DIR/$(uname -r)/pkgbase"
  check --refresh
  jq -e '.restart == false' "$OUT"
  # An older card's driver, whose package has another name.
  package "$SCRATCH/own" nvidia-580xx-utils 580.1-1 'provides = nvidia-utils=580.1'
  pacman -U --noconfirm "$SCRATCH"/own/*.pkg.tar.gz >/dev/null
  package "$COMPUTER/repos/cachyos" nvidia-580xx-utils 580.2-1 'provides = nvidia-utils=580.2'
  repo-add -q "$COMPUTER/repos/cachyos/cachyos.db.tar.gz" "$COMPUTER/repos/cachyos"/nvidia-*.pkg.tar.gz >/dev/null
  touch -d '+1 minute' "$COMPUTER/repos/cachyos/cachyos.db.tar.gz" # newer, though made in the same second
  echo 580.1 >"$NOVA_NVIDIA_VERSION_FILE"
  check --refresh
  jq -e .restart "$OUT"
  rm "$NOVA_NVIDIA_VERSION_FILE"
  # Installed before, and not running yet.
  stub nova-update-restart-needed 'echo "The kernel was updated"'
  check --offline
  jq -e .restart "$OUT"
}

@test "what Arch announced since the last full upgrade" {
  # The last that went in: one that failed after it read nobody the news.
  printf '%s\n' "[2026-12-20T10:00:00+0100] [PACMAN] Running 'pacman -Syu'" '[2026-12-20T10:00:00+0100] [PACMAN] starting full system upgrade' \
    '[2026-12-20T10:01:00+0100] [ALPM] transaction started' '[2026-12-20T10:02:00+0100] [ALPM] transaction completed' \
    "[2026-12-23T10:00:00+0100] [PACMAN] Running 'pacman -Syu'" '[2026-12-23T10:00:00+0100] [PACMAN] starting full system upgrade' \
    "[2026-12-24T10:00:00+0100] [PACMAN] Running 'pacman -S painter'" '[2026-12-24T10:01:00+0100] [ALPM] transaction started' \
    '[2026-12-24T10:02:00+0100] [ALPM] transaction completed' >"$NOVA_PACMAN_LOG"
  stub curl 'cat <<XML
<rss><channel><title>Arch Linux: Recent news updates</title><link>https://archlinux.org/news/</link>
<item><title>Move &amp; merge: &lt;one&gt; step by hand</title><link>https://archlinux.org/news/move/</link><description>x</description><pubDate>Tue, 22 Dec 2026 08:00:00 +0000</pubDate></item>
<item><title>Long ago</title><link>https://archlinux.org/news/old/</link><pubDate>Tue, 01 Dec 2026 08:00:00 +0000</pubDate></item>
</channel></rss>
XML'
  run check
  [ "$(jq -c .news "$OUT")" = '[{"title":"Move & merge: <one> step by hand","url":"https://archlinux.org/news/move/","date":"2026-12-22"}]' ]
  [[ $output == *"News     Move & merge: <one> step by hand"* ]]
}

@test "in the background: not on a metered connection, nor on a low battery, nor twice in eleven hours" {

  stub systemd-ac-power 'exit 1'
  stub nm-online 'exit 0'
  stub busctl 'echo "u 1"'
  check --background
  [ ! -e "$OUT" ]
  stub busctl 'echo "u 4"'
  write_file "$NOVA_SYS/class/power_supply/BAT0/capacity" 29
  check --background
  [ ! -e "$OUT" ]
  echo 30 >"$NOVA_SYS/class/power_supply/BAT0/capacity"
  run check --background
  [ -z "$output" ]
  [ "$(names app)" = painter ]
  rm -r "$COMPUTER/repos"
  ago 36000
  check --background
  jq -e '.error == null' "$OUT"
  ago 4000
  check --background
  jq -e '.error != null' "$OUT"
}

@test "for a person: how many, how much, and which" {
  run check
  [ "$status" -eq 0 ]
  [[ ${lines[0]} =~ ^"6 updates, 3 MB to download"$ ]]
  [ "${lines[1]}" = "  Nova     nova 2.0.0-1 → 2.1.0-1" ]
  [ "${lines[2]}" = "  Apps     painter 1:1.0-1 → 1:1.1-2" ]
  [ "${lines[3]}" = "  System   brushes, daemon, linux-test, settled" ]
  run check --everything
  [ "$status" -eq 2 ]
}
