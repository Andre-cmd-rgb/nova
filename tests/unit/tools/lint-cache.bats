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

# A tree of its own with the lint in it, from which it reads its list.
lint_tree() {
  tree=$SCRATCH/tree
  mkdir -p "$tree/tools" "$tree/src/cli/bin" "$tree/src/apps/bin" "$tree/installer"
  cp "$REPO_ROOT/tools/lint-cache" "$REPO_ROOT/tools/lint-patterns" "$tree/tools/"
}

@test "a listed file may use the cache on its listed line alone, wherever the lint is run from" {
  lint_tree
  printf '#!/bin/bash\nset -euo pipefail\n  cache=${XDG_CACHE_HOME:-$HOME/.cache}\nmore=$HOME/.cache/more\n' >"$tree/tools/latency-check"
  run bash -c 'cd / && "$1" "$2"' _ "$tree/tools/lint-cache" "$tree/tools/latency-check"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ ${lines[0]} == "$tree/tools/latency-check:4:more=\$HOME/.cache/more (the cache, "* ]]
  # A second copy of the listed line is one more use, and a finding.
  printf '#!/bin/bash\nset -euo pipefail\ncache=${XDG_CACHE_HOME:-$HOME/.cache}\ncache=${XDG_CACHE_HOME:-$HOME/.cache}\n' >"$tree/tools/latency-check"
  run "$tree/tools/lint-cache" "$tree/tools/latency-check"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ ${lines[0]} == "$tree/tools/latency-check:4:cache=\${XDG_CACHE_HOME:-\$HOME/.cache} (the cache, "* ]]
  # The same line in a file not listed is a finding.
  cp "$tree/tools/latency-check" "$tree/tools/latency-other"
  run "$tree/tools/lint-cache" "$tree/tools/latency-other"
  [ "${#lines[@]}" -eq 2 ]
  # And the real tree's own listed file passes.
  run "$LINT" "$REPO_ROOT/installer/nova-usb"
  [ "$status" -eq 0 ]
}

@test "a line on the list that is no longer in its file, or a file gone, fails the whole tree's check" {
  lint_tree
  # One listed whose line is still there, one whose line is gone, and a
  # new use, not listed.
  printf '#!/bin/bash\nset -euo pipefail\n  CACHE_ROOT=${XDG_CACHE_HOME:-$USB_HOME/.cache} CACHE_BELOW=nova/usb\n' >"$tree/installer/nova-usb"
  printf '#!/bin/bash\nset -euo pipefail\ncache=$XDG_STATE_HOME/nova\n' >"$tree/tools/latency-check"
  printf '#!/bin/bash\nset -euo pipefail\ndir=$HOME/.cache/new\n' >"$tree/src/apps/bin/nova-apps-new"
  # The shell's, the units' and packaging's are checked too; a tracked
  # link, which may lead nowhere here, is not.
  mkdir -p "$tree/src/shell" "$tree/data/systemd/user" "$tree/packaging/nova"
  printf 'Item {\n  property string dir: "/home/a/.cache/new"\n}\n' >"$tree/src/shell/New.qml"
  printf '[Service]\nExecStart=/usr/bin/nova-new %%C/new\n' >"$tree/data/systemd/user/nova-new.service"
  printf 'post_upgrade() {\n  rm -f /home/*/.cache/nova/new\n}\n' >"$tree/packaging/nova/nova.install"
  printf 'pkgname=nova\nbuild() {\n  cd "$srcdir/.cache"\n}\n' >"$tree/packaging/nova/PKGBUILD"
  mkdir -p "$tree/data/udev" "$tree/theme/templates" "$tree/src/apps/tests"
  printf 'ACTION=="add", RUN+="/bin/rm /home/a/.cache/new"\n' >"$tree/data/udev/70-nova-new.rules"
  printf '[Mount]\nWhat=%%C/new\n' >"$tree/data/systemd/user/new.mount"
  printf '[Unit]\nRequiresMountsFor=%%C/new\n' >"$tree/data/systemd/user/new.target"
  printf '# {{ accent }}\ninclude=~/.cache/new\n' >"$tree/theme/templates/new.ini.tpl"
  # A line listed twice, and there once.
  printf 'fn t() {\n    ("XDG_CACHE_HOME", cache.as_path()),\n}\n' >"$tree/src/apps/tests/catalog.rs"
  # Any other kind is read, # its comment: the session's environment and
  # foot's settings; pictures, fonts, keys, Markdown and binary files are
  # not.
  mkdir -p "$tree/data/session/uwsm" "$tree/data/skel/.config/foot" "$tree/theme/icons"
  printf '# ~/.cache\nexport MESA_SHADER_CACHE_DIR=$HOME/.cache/mesa\n' >"$tree/data/session/uwsm/10-nova"
  printf '[main]\n; ~/.cache\ninclude=~/.cache/nova/foot.ini\n' >"$tree/data/skel/.config/foot/foot.ini"
  printf '<svg><text>~/.cache</text></svg>\n' >"$tree/theme/icons/new.svg"
  printf 'Kept in ~/.cache.\n' >"$tree/theme/README.md"
  printf '\0~/.cache\n' >"$tree/theme/icons/new.bin"
  ln -s /usr/lib/systemd/system/gone.service "$tree/data/systemd/user/gone.service"
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null git -C "$tree" init -q
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null git -C "$tree" add -A
  run env GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null "$tree/tools/lint-cache"
  [ "$status" -eq 1 ]
  [[ $output == *'src/apps/bin/nova-apps-new:3:dir=$HOME/.cache/new (the cache, '* ]]
  [[ $output == *'src/shell/New.qml:2:  property string dir: "/home/a/.cache/new" (the cache, '* ]]
  [[ $output == *'data/systemd/user/nova-new.service:2:ExecStart=/usr/bin/nova-new %C/new (the cache, '* ]]
  [[ $output == *'packaging/nova/nova.install:2:  rm -f /home/*/.cache/nova/new (the cache, '* ]]
  [[ $output == *'packaging/nova/PKGBUILD:3:  cd "$srcdir/.cache" (the cache, '* ]]
  [[ $output == *'theme/templates/new.ini.tpl:2:include=~/.cache/new (the cache, '* ]]
  [[ $output == *'data/udev/70-nova-new.rules:1:ACTION=="add", RUN+="/bin/rm /home/a/.cache/new" (the cache, '* ]]
  [[ $output == *'data/systemd/user/new.mount:2:What=%C/new (the cache, '* ]]
  [[ $output == *'data/systemd/user/new.target:2:RequiresMountsFor=%C/new (the cache, '* ]]
  [[ $output == *'data/session/uwsm/10-nova:2:export MESA_SHADER_CACHE_DIR=$HOME/.cache/mesa (the cache, '* ]]
  [[ $output == *'data/skel/.config/foot/foot.ini:3:include=~/.cache/nova/foot.ini (the cache, '* ]]
  [[ $output != *new.svg* && $output != *README.md* && $output != *new.bin* && $output != *':1:# ~/.cache'* && $output != *'; ~/.cache'* ]]
  [[ $output == *'src/apps/tests/catalog.rs: listed in tools/lint-cache 2 times with a line it has 1 times: ("XDG_CACHE_HOME", cache.as_path()),: take the others off the list'* ]]
  [[ $output != *gone.service* ]]
  [[ $output == *'tools/latency-check: listed in tools/lint-cache with a line it no longer has, or no longer uses the cache on: cache=${XDG_CACHE_HOME:-$HOME/.cache}: take it off the list'* ]]
  [[ $output == *"src/theme/src/paths.rs: listed in tools/lint-cache, and gone: take it off the list"* ]]
  [[ $output != *"installer/nova-usb"* ]]
}
