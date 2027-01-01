#!/usr/bin/env bats

# nova-home: whatever Nova changes in a home comes back as it was, and what
# the person changed is never lost.

load ../test_helper

setup() {
  setup_scratch
  export HOME="$SCRATCH/home"
  mkdir -p "$HOME/.config/app"
  file=$HOME/.config/app/app.conf
  store=$HOME/.local/state/nova/home
}

teardown() {
  chmod -R u+w "$SCRATCH" 2>/dev/null || true
  teardown_scratch
}

nova-home() { "$REPO_ROOT/src/install/bin/nova-home" "$@"; }

# The home as a list: kind, mode, path, and what is in it or where it points.
# Nova's own state is no part of it.
home_now() {
  (cd "$HOME" && find . -path ./.local -prune -o \( -type f -printf '%y %m %p ' -exec sh -c 'sha256sum <"$1"' _ {} \; \) \
    -o -printf '%y %m %p %l\n' | sort)
}

@test "a changed file comes back byte for byte, with its mode and time" {
  printf 'a\nb' >"$file"
  chmod 600 "$file"
  touch -d '2020-02-02 02:02:02' "$file"
  before=$(home_now) time=$(stat -c %Y "$file")
  nova-home adopt "$file"
  echo nova >"$file"
  nova-home wrote "$file"
  nova-home restore
  [ "$(home_now)" = "$before" ]
  [ "$(stat -c %Y "$file")" = "$time" ]
  [ ! -e "$store" ]
}

@test "a file that was not there goes again, with the folders made for it" {
  before=$(home_now)
  nova-home adopt "$HOME/.config/new/deep/x.conf"
  [ -d "$HOME/.config/new/deep" ]
  echo nova >"$HOME/.config/new/deep/x.conf"
  nova-home restore
  [ "$(home_now)" = "$before" ]
}

@test "a folder somebody else put something in stays" {
  echo one | nova-home put "$HOME/.config/new/x.conf"
  echo mine >"$HOME/.config/new/mine"
  nova-home restore
  [ ! -e "$HOME/.config/new/x.conf" ]
  [ "$(cat "$HOME/.config/new/mine")" = mine ]
}

@test "a folder Nova made whole goes whole" {
  before=$(home_now)
  nova-home adopt "$HOME/.local/share/icons/Nova"
  mkdir -p "$HOME/.local/share/icons/Nova/places"
  echo x >"$HOME/.local/share/icons/Nova/places/a.svg"
  nova-home wrote "$HOME/.local/share/icons/Nova"
  nova-home restore
  [ ! -e "$HOME/.local/share" ]
  [ "$(home_now)" = "$before" ]
}

@test "the original is kept once: a second adopt, after Nova's change, keeps nothing new" {
  echo original >"$file"
  nova-home adopt "$file"
  echo nova >"$file"
  nova-home adopt "$file"
  echo nova again >"$file"
  nova-home restore "$file"
  [ "$(cat "$file")" = original ]
}

@test "a link is put back as it was, and no write goes through it" {
  mkdir "$HOME/dotfiles"
  echo original >"$HOME/dotfiles/app.conf"
  chmod 400 "$HOME/dotfiles/app.conf"
  ln -s ../../dotfiles/app.conf "$file"
  before=$(home_now)
  nova-home adopt "$file"
  [ ! -L "$file" ]
  [ "$(cat "$file")" = original ]
  echo nova >>"$file"
  nova-home wrote "$file"
  [ "$(cat "$HOME/dotfiles/app.conf")" = original ]
  nova-home restore
  [ "$(home_now)" = "$before" ]
}

@test "a link to nothing comes back, and nothing was made where it points" {
  ln -s ../../dotfiles/app.conf "$file"
  before=$(home_now)
  echo nova | nova-home put "$file"
  [ ! -L "$file" ]
  [ ! -e "$HOME/dotfiles" ]
  nova-home restore
  [ "$(home_now)" = "$before" ]
}

@test "a link Nova puts in a file's place goes, and the file comes back" {
  echo original >"$file"
  echo theme >"$HOME/.config/app/nova.conf"
  before=$(home_now)
  nova-home adopt "$file"
  ln -sfn nova.conf "$file"
  nova-home wrote "$file"
  nova-home restore
  [ "$(home_now)" = "$before" ]
}

@test "lines the person added after Nova's stay, and Nova's go" {
  printf 'one\ntwo\nthree\n' >"$file"
  { cat "$file"; echo 'include nova.conf'; } | nova-home put "$file"
  sed -i 's/^one$/ONE/' "$file"
  echo four >>"$file"
  run nova-home restore
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$file")" = $'ONE\ntwo\nthree\nfour' ]
  [ ! -e "$file.before-nova" ]
}

@test "an include line on top goes, whatever was changed right under it" {
  printf 'one\ntwo\n' >"$file"
  { echo 'include nova.conf'; cat "$file"; } | nova-home put "$file"
  sed -i 's/^one$/ONE/' "$file"
  nova-home restore
  [ "$(cat "$file")" = $'ONE\ntwo' ]
}

@test "a change made between two of Nova's is kept too" {
  echo one >"$file"
  printf 'one\ncolor red\n' | nova-home put "$file"
  printf 'zero\none\ncolor red\n' >"$file"
  nova-home adopt "$file"
  printf 'zero\none\ncolor blue\n' >"$file"
  nova-home wrote "$file"
  nova-home restore
  [ "$(cat "$file")" = $'zero\none' ]
}

@test "where the two cannot be told apart the person's version stays, and it says so" {
  echo original >"$file"
  echo 'color red' | nova-home put "$file"
  echo 'color green' >"$file"
  run nova-home restore
  [ "$status" -eq 0 ]
  [[ $output == *"~/.config/app/app.conf: changed since"*"app.conf.before-nova"* ]]
  [ "$(cat "$file")" = 'color green' ]
  [ "$(cat "$file.before-nova")" = original ]
}

@test "a file Nova made and the person rewrote stays" {
  echo 'color red' | nova-home put "$file"
  echo 'color green' >"$file"
  run nova-home restore
  [ "$status" -eq 0 ]
  [[ $output == *"Nova made it and it was changed since, so it stays."* ]]
  [ "$(cat "$file")" = 'color green' ]
}

@test "a version of the person's that Nova writes over again comes back, and the one before Nova too" {
  echo original >"$file"
  echo 'color red' | nova-home put "$file"
  echo 'color green' >"$file"
  echo 'color blue' | nova-home put "$file"
  echo 'color white' | nova-home put "$file"
  run nova-home restore
  [ "$status" -eq 0 ]
  [[ $output == *"app.conf.before-nova."* ]]
  [ "$(cat "$file")" = 'color green' ]
  [ "$(cat "$file.before-nova")" = original ]
  [ ! -e "$store" ]
}

@test "a file Nova made, rewritten by the person and then by Nova, comes back as theirs" {
  echo 'color red' | nova-home put "$file"
  echo 'color green' >"$file"
  echo 'color blue' | nova-home put "$file"
  run nova-home restore
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$file")" = 'color green' ]
}

@test "a link the person put in the place of Nova's version is not written through, and comes back" {
  echo original >"$file"
  echo nova | nova-home put "$file"
  mkdir "$HOME/dotfiles"
  echo mine >"$HOME/dotfiles/app.conf"
  ln -sf ../../dotfiles/app.conf "$file"
  nova-home adopt "$file"
  echo nova >>"$file"
  nova-home wrote "$file"
  [ "$(cat "$HOME/dotfiles/app.conf")" = mine ]
  run nova-home restore
  [ "$status" -eq 0 ]
  [ "$(readlink "$file")" = ../../dotfiles/app.conf ]
  [ "$(cat "$file.before-nova")" = original ]
}

@test "what is beside a file already is not written over" {
  echo original >"$file"
  echo 'from last time' >"$file.before-nova"
  echo 'color red' | nova-home put "$file"
  echo 'color green' >"$file"
  run nova-home restore
  [[ $output == *"as app.conf.before-nova-2."* ]]
  [ "$(cat "$file.before-nova")" = 'from last time' ]
  [ "$(cat "$file.before-nova-2")" = original ]
}

@test "a change nothing came of is forgotten: a file made there later is the person's" {
  before=$(home_now)
  nova-home adopt "$HOME/.config/new/list"
  run nova-home wrote "$HOME/.config/new/list"
  [ "$status" -eq 0 ]
  [ "$(home_now)" = "$before" ]
  [ -z "$(nova-home list)" ]
  mkdir "$HOME/.config/new"
  echo mine >"$HOME/.config/new/list"
  nova-home restore
  [ "$(cat "$HOME/.config/new/list")" = mine ]
}

@test "a folder deleted since is made again for the next change" {
  echo original >"$file"
  echo nova | nova-home put "$file"
  rm -r "$HOME/.config/app"
  echo nova again | nova-home put "$file"
  nova-home restore
  [ "$(cat "$file")" = original ]
}

# No file can grow past nothing: what a full disk does to every write.
@test "on a full disk nothing that is kept is lost" {
  echo original >"$file"
  echo nova | nova-home put "$file"
  echo nova | nova-home put "$HOME/.config/app/new"
  : >"$HOME/.config/app/empty"
  echo nova | nova-home put "$HOME/.config/app/empty"
  run bash -c 'trap "" XFSZ; ulimit -f 0; exec "$1" restore' _ "$REPO_ROOT/src/install/bin/nova-home"
  [ "$status" -eq 1 ]
  nova-home restore
  [ "$(cat "$file")" = original ]
  [ ! -e "$HOME/.config/app/new" ]
  [ ! -s "$HOME/.config/app/empty" ]
}

@test "the originals are where nova remove looks, whatever XDG_STATE_HOME says" {
  echo original >"$file"
  echo nova | XDG_STATE_HOME=$SCRATCH/elsewhere nova-home put "$file"
  nova-home restore
  [ "$(cat "$file")" = original ]
}

@test "a file deleted since comes back, and one Nova made does not" {
  echo original >"$file"
  echo nova | nova-home put "$file"
  echo nova | nova-home put "$file.d/more"
  rm -r "$file" "$file.d"
  nova-home restore
  [ "$(cat "$file")" = original ]
  [ ! -e "$file.d" ]
}

@test "restoring twice changes nothing more" {
  echo original >"$file"
  echo nova | nova-home put "$file"
  nova-home restore
  echo later >"$file"
  nova-home restore
  nova-home restore "$file"
  [ "$(cat "$file")" = later ]
}

@test "one path is restored alone" {
  echo original >"$file"
  echo nova | nova-home put "$file"
  echo nova | nova-home put "$HOME/.config/other"
  nova-home restore "$file"
  [ "$(cat "$file")" = original ]
  [ "$(cat "$HOME/.config/other")" = nova ]
  [ "$(nova-home list)" = "added $HOME/.config/other" ]
}

@test "the list says what was changed and what was added" {
  echo original >"$file"
  echo nova | nova-home put "$file"
  echo nova | nova-home put "$HOME/.config/new dir/with space"
  [ "$(nova-home list)" = "changed $file
added $HOME/.config/new dir/with space" ]
}

@test "a folder that cannot be written is left alone, before and after" {
  echo original >"$file"
  chmod 500 "$HOME/.config/app"
  run nova-home adopt "$file"
  [ "$status" -eq 1 ]
  [[ $output == *"cannot write to"* ]]
  [ -z "$(nova-home list)" ]

  chmod 700 "$HOME/.config/app"
  echo nova | nova-home put "$file"
  chmod 500 "$HOME/.config/app"
  run nova-home restore
  [ "$status" -eq 1 ]
  [[ $output == *"still kept"* ]]
  chmod 700 "$HOME/.config/app"
  nova-home restore
  [ "$(cat "$file")" = original ]
}

@test "with nowhere to keep the original, adopt fails and nothing was touched" {
  ln -s /nonexistent/target "$file"
  mkdir -p "$HOME/.local/state"
  chmod 500 "$HOME/.local/state"
  run nova-home adopt "$file"
  [ "$status" -eq 1 ]
  [ "$(readlink "$file")" = /nonexistent/target ]
}

@test "a file or a home of somebody else's is left alone" {
  sudo -n true 2>/dev/null || needs "sudo"
  echo root | sudo tee "$file" >/dev/null
  run nova-home adopt "$file"
  [ "$status" -eq 1 ]
  [[ $output == *"belongs to root: left alone"* ]]
  run sudo env HOME="$HOME" "$REPO_ROOT/src/install/bin/nova-home" restore
  [ "$status" -eq 1 ]
  [[ $output == *"belongs to somebody else"* ]]
}

@test "only ordinary files in the home, and none of Nova's own" {
  for path in /etc/hostname "$HOME" "$HOME/../x" "$HOME/.config/app" "$HOME/.config/nova/shell.json" "$HOME/.local/state/nova/x"; do
    run nova-home adopt "$path"
    [ "$status" -eq 1 ] || { echo "adopted $path"; false; }
  done
  [ -z "$(nova-home list)" ]
}

@test "many at once lose nothing" {
  for i in {1..20}; do
    echo "original $i" >"$HOME/.config/app/$i"
    { echo "nova $i" | nova-home put "$HOME/.config/app/$i"; } 3>&- &
  done
  wait
  [ "$(nova-home list | wc -l)" -eq 20 ]
  nova-home restore
  for i in {1..20}; do [ "$(cat "$HOME/.config/app/$i")" = "original $i" ]; done
}
