#!/usr/bin/env bats

# tools/lint-cache: Nova's code reaches the user's cache, which any Flatpak
# given xdg-cache can write to, only on the lines it lists, each with why:
# root's scripts and daemons and the readers that trust what they read alike,
# in every kind of file Nova ships but pictures, fonts, keys and Markdown
# (Bash, Rust, the shell's QML and JavaScript, Hyprland's Lua, awk, systemd's
# units and drop-ins, udev's and polkit's rules, the theme's templates,
# packaging's PKGBUILDs, install scripts, hooks and .desktop files, the
# session's environment, foot's settings). The tree passes; each spelling of
# the cache fails; a comment does not; and the list itself is kept short: a
# line on it that is no longer in its file, or a line there more times than
# listed, or a file gone, fails the whole tree's check.

load ../test_helper

setup() {
  setup_scratch
  LINT=$REPO_ROOT/tools/lint-cache
}

teardown() { teardown_scratch; }

# The lint finds <line>, and only it, in a new file <name> that starts with
# <head>.
finds() { # name head line
  local file=$SCRATCH/$1 n
  printf '%s%s\n' "$2" "$3" >"$file"
  n=$(wc -l <"$file")
  run "$LINT" "$file"
  if [[ $status -ne 1 || ${#lines[@]} -ne 1 || ${lines[0]} != "$file:$n:$3 (the cache"* ]]; then
    printf 'not found in %s: %s\n%s\n' "$1" "$3" "$output" >&2
    return 1
  fi
}

@test "the tree uses the cache only on the lines the lint lists" {
  run "$LINT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "each spelling of the cache in Bash fails" {
  local use
  for use in 'dir=${XDG_CACHE_HOME:-$HOME/.cache}/nova' 'dir=~/.cache/nova' 'dir="${HOME}/.cache"' \
    'mkdir -p "$HOME/.cache"' 'a=$HOME/.cache;' 'b=$(ls ~/.cache)' 'files=(~/.cache)' 'd="$HOME"/.cache&& echo' \
    "e='/home/a/.cache'" "f='.cache/nova'" 'c=$(systemd-path user-cache)/nova' 'g=$CACHE_DIRECTORY/x' \
    'cd "$HOME" && cd .cache/nova' 'd=.cache' 'x=(.cache)' 'y: .cache' '.cache/nova/x' \
    'mkdir -p "$HOME"/{.cache,.config}/nova' 'rm -rf ~/{.config,.cache}'; do
    finds new-script $'#!/bin/bash\nset -euo pipefail\n' "$use"
  done
}

@test "each spelling of the cache in Rust fails" {
  local use
  for use in '    let dir = home.join(".cache");' '    let dir = std::env::var_os("XDG_CACHE_HOME");' \
    '    let dir = format!("{home}/.cache/nova");' '    let dir = dirs::cache_dir();' '    let dir = glib::user_cache_dir();' \
    '    let dir = std::env::var_os("CACHE_DIRECTORY");' '    *dir = home.join(".cache");' \
    '    let dir = paths.cache.join("thumbnails");' '    /* old */ let dir = home.join(".cache");' \
    '    */ let dir = home.join(".cache");' '    * a block */ let dir = home.join(".cache");' \
    '    let dir = opt.or_else(dirs::cache_dir);' '    let dir = xdg::BaseDirectories::new()?.get_cache_home();' \
    '    let file = base.place_cache_file("nova/x")?;' '    let file = base.find_cache_file("nova/x");'; do
    finds new.rs $'fn main() {\n' "$use"
  done
}

@test "each spelling of the cache in the shell's QML and JavaScript fails" {
  local use
  for use in '  property string a: Quickshell.env("HOME") + "/.cache/nova"' \
    '  property string b: StandardPaths.writableLocation(StandardPaths.CacheLocation)' \
    '  property url c: StandardPaths.writableLocation(StandardPaths.GenericCacheLocation) + "/nova"' \
    '  property string d: Quickshell.cacheDir' '  property string e: Quickshell.cachePath("nova")' \
    '  property string f: `${home}/.cache`' '  property string g: `.cache/${name}`'; do
    finds New.qml $'import QtCore\nItem {\n' "$use"
  done
  finds new.js $'function dir(home) {\n' '  return home + "/.cache/nova"'
  finds new2.js $'function dir(home) {\n' '  return `${home}/.cache/nova`'
}

@test "each spelling of the cache in Python, Lua, units, drop-ins, rules, templates, awk and packaging's files fails" {
  finds new.py $'import platformdirs\n' 'dir = platformdirs.user_cache_path("nova")'
  finds new2.py $'import platformdirs\n' 'dir = platformdirs.user_cache_dir("nova")'
  finds new3.py $'import os\n' 'from xdg_base_dirs import xdg_cache_home'
  finds new.lua '' 'local dir = os.getenv("XDG_CACHE_HOME")'
  # systemd's %C, a user unit's cache, and its CacheDirectory.
  finds nova-x.service $'[Service]\n' 'ExecStart=/usr/bin/nova-x %C/nova/x'
  finds nova-y.service $'[Service]\n' 'CacheDirectory=nova'
  finds nova-z.service $'[Service]\n' 'ExecStart=/usr/bin/nova-x ${CACHE_DIRECTORY}/x'
  finds nova-x.timer $'[Timer]\n' 'Unit=%C.service'
  finds override.conf $'[Service]\n' 'Environment=DIR=%C/nova'
  finds new.awk $'BEGIN {\n' '  dir = ENVIRON["HOME"] "/.cache/nova"'
  finds nova.install $'post_upgrade() {\n' '  rm -rf /home/*/.cache/nova'
  finds nova.hook $'[Action]\n' 'Exec = /usr/bin/sh -c "rm -f ~/.cache/nova/x"'
  finds nova-x.desktop $'[Desktop Entry]\n' 'Exec=sh -c "cat ~/.cache/nova/x"'
  finds nova-x.mount $'[Mount]\n' 'What=%C/nova'
  finds nova-x.target $'[Unit]\n' 'RequiresMountsFor=%C/nova'
  # udev's rules, and polkit's, which are JavaScript.
  finds 70-nova.rules $'# udev\n' 'ACTION=="add", RUN+="/bin/rm /home/a/.cache/nova/x"'
  finds 50-nova.rules $'// polkit\n' 'var dir = "/home/a/.cache/nova";'
  # A template, read as what it makes.
  finds hyprland.lua.tpl $'-- {{ accent }}\n' 'local dir = os.getenv("HOME") .. "/.cache/nova"'
  finds foot.ini.tpl $'# {{ accent }}\n' 'include=~/.cache/nova/foot.ini'
  finds PKGBUILD $'pkgname=nova-x\n' '  cd "$srcdir/.cache"'
}

@test "the cache in a comment fails nowhere" {
  printf '#!/bin/bash\n# kept in ~/.cache/nova, $XDG_CACHE_HOME\n  # indented too: ~/.cache\nstate=$HOME/.local/state\n' >"$SCRATCH/commented"
  printf '//! in ~/.cache\n/// XDG_CACHE_HOME\n    // ".cache"\n/* ~/.cache */\n/** paths.cache\n * ~/.cache, */\n */\nfn cached() {}\n' >"$SCRATCH/commented.rs"
  printf 'Item {\n  // kept in ~/.cache\n  /* or $XDG_CACHE_HOME\n   * or ~/.cache, CacheLocation */\n}\n' >"$SCRATCH/Commented.qml"
  printf -- '-- kept in ~/.cache\n  -- XDG_CACHE_HOME\nlocal dir = "x"\n' >"$SCRATCH/commented.lua"
  printf '# %%C\n; %%C CacheDirectory=x\n[Service]\nExecStart=/usr/bin/nova-x %%t/nova\n' >"$SCRATCH/commented.service"
  printf '# ~/.cache\n[Action]\nExec = /usr/bin/true\n' >"$SCRATCH/commented.hook"
  printf '# ~/.cache\n// ~/.cache\nACTION=="add"\n' >"$SCRATCH/commented.rules"
  # Nor does a word that only has "cache" in it.
  printf '#!/bin/bash\nset -euo pipefail\nmy_cache=1 x=a.cache cached=$HOME/.cached pacman_cache=/var/cache/pacman get_cache_size=1 a,b.cached=1\n' >"$SCRATCH/words"
  run "$LINT" "$SCRATCH/commented" "$SCRATCH/commented.rs" "$SCRATCH/Commented.qml" "$SCRATCH/commented.lua" \
    "$SCRATCH/commented.service" "$SCRATCH/commented.hook" "$SCRATCH/commented.rules" "$SCRATCH/words"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run "$LINT" --verbose
  [ "$status" -eq 2 ]
}
