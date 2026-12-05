#!/usr/bin/env bats

# tools/lint-cache: Nova's code reaches the user's cache, which any Flatpak
# given xdg-cache can write to, only in the files it lists, each with why:
# root's scripts and daemons and the readers that trust what they read alike
# (Bash, Rust, the shell's QML and JavaScript, Hyprland's Lua, systemd's
# units). The tree passes; a new use fails; a comment does not; and the list
# itself is kept short: a file on it that is gone, or no longer uses the
# cache, fails the whole tree's check.

load ../test_helper

setup() {
  setup_scratch
  LINT=$REPO_ROOT/tools/lint-cache
}

teardown() { teardown_scratch; }

@test "the tree uses the cache only in the files the lint lists" {
  run "$LINT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a new use of the cache fails, in Bash and in Rust, and one in a comment does not" {
  local use
  for use in 'dir=${XDG_CACHE_HOME:-$HOME/.cache}/nova' 'dir=~/.cache/nova' 'dir="${HOME}/.cache"' 'mkdir -p "$HOME/.cache"'; do
    printf '#!/bin/bash\nset -euo pipefail\n%s\n' "$use" >"$SCRATCH/new-script"
    run "$LINT" "$SCRATCH/new-script"
    [ "$status" -eq 1 ]
    [[ $output == "$SCRATCH/new-script:3:$use (the cache: "* ]]
  done
  for use in 'let dir = home.join(".cache");' 'let dir = std::env::var_os("XDG_CACHE_HOME");' 'let dir = format!("{home}/.cache/nova");'; do
    printf 'fn main() {\n    %s\n}\n' "$use" >"$SCRATCH/new.rs"
    run "$LINT" "$SCRATCH/new.rs"
    [ "$status" -eq 1 ]
    [[ $output == "$SCRATCH/new.rs:2:    $use (the cache: "* ]]
  done
  printf '#!/bin/bash\n# kept in ~/.cache/nova, $XDG_CACHE_HOME\n  # indented too: ~/.cache\nstate=$HOME/.local/state\n' >"$SCRATCH/commented"
  printf '//! in ~/.cache\n/// XDG_CACHE_HOME\n    // ".cache"\nfn cached() {}\n' >"$SCRATCH/commented.rs"
  run "$LINT" "$SCRATCH/commented" "$SCRATCH/commented.rs"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # A file the lint lists may use it, wherever it is run from.
  run bash -c 'cd / && "$1" "$2"' _ "$LINT" "$REPO_ROOT/installer/nova-usb"
  [ "$status" -eq 0 ]
  run "$LINT" --verbose
  [ "$status" -eq 2 ]
}

@test "a new use in the shell's QML or JavaScript, Hyprland's Lua or a unit fails, and one in their comments does not" {
  printf 'Item {\n  property string dir: Quickshell.env("HOME") + "/.cache/nova"\n}\n' >"$SCRATCH/New.qml"
  printf 'function dir(home) {\n  return home + "/.cache/nova"\n}\n' >"$SCRATCH/new.js"
  printf 'local dir = os.getenv("XDG_CACHE_HOME")\n' >"$SCRATCH/new.lua"
  # systemd's %C, a user unit's cache.
  printf '[Service]\nExecStart=/usr/bin/nova-x %%C/nova/x\n' >"$SCRATCH/nova-x.service"
  printf 'fn kept(dir: &mut PathBuf) {\n    *dir = home.join(".cache");\n}\n' >"$SCRATCH/deref.rs"
  run "$LINT" "$SCRATCH/New.qml" "$SCRATCH/new.js" "$SCRATCH/new.lua" "$SCRATCH/nova-x.service" "$SCRATCH/deref.rs"
  [ "$status" -eq 1 ]
  [ "${#lines[@]}" -eq 5 ]
  [[ ${lines[0]} == "$SCRATCH/New.qml:2:"*'"/.cache/nova" (the cache: '* ]]
  [[ ${lines[1]} == "$SCRATCH/new.js:2:"*'"/.cache/nova" (the cache: '* ]]
  [[ ${lines[2]} == "$SCRATCH/new.lua:1:local dir = os.getenv(\"XDG_CACHE_HOME\") (the cache: "* ]]
  [[ ${lines[3]} == "$SCRATCH/nova-x.service:2:ExecStart=/usr/bin/nova-x %C/nova/x (the cache: "* ]]
  [[ ${lines[4]} == "$SCRATCH/deref.rs:2:    *dir = home.join(\".cache\"); (the cache: "* ]]
  printf 'Item {\n  // kept in ~/.cache\n  /* or $XDG_CACHE_HOME\n   * or ~/.cache */\n}\n' >"$SCRATCH/Commented.qml"
  printf -- '-- kept in ~/.cache\n  -- XDG_CACHE_HOME\nlocal dir = "x"\n' >"$SCRATCH/commented.lua"
  printf '# %%C\n; %%C\n[Service]\nExecStart=/usr/bin/nova-x %%t/nova\n' >"$SCRATCH/commented.service"
  run "$LINT" "$SCRATCH/Commented.qml" "$SCRATCH/commented.lua" "$SCRATCH/commented.service"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a file on the list that is gone or no longer uses the cache fails the whole tree's check" {
  local tree=$SCRATCH/tree
  mkdir -p "$tree/tools" "$tree/src/cli/bin" "$tree/src/apps/bin" "$tree/installer"
  cp "$REPO_ROOT/tools/lint-cache" "$REPO_ROOT/tools/lint-patterns" "$tree/tools/"
  # One listed that still uses it, one listed that no longer does, and one
  # new, not listed.
  printf '#!/bin/bash\nset -euo pipefail\nroot=${XDG_CACHE_HOME:-$HOME/.cache}\n' >"$tree/installer/nova-usb"
  printf '#!/bin/bash\nset -euo pipefail\ndir=$XDG_STATE_HOME/nova\n' >"$tree/src/cli/bin/nova-update"
  printf '#!/bin/bash\nset -euo pipefail\ndir=$HOME/.cache/new\n' >"$tree/src/apps/bin/nova-apps-new"
  # The shell's and the units' are checked too; a tracked link, which may
  # lead nowhere here, is not.
  mkdir -p "$tree/src/shell" "$tree/data/systemd/user"
  printf 'Item {\n  property string dir: "/home/a/.cache/new"\n}\n' >"$tree/src/shell/New.qml"
  printf '[Service]\nExecStart=/usr/bin/nova-new %%C/new\n' >"$tree/data/systemd/user/nova-new.service"
  ln -s /usr/lib/systemd/system/gone.service "$tree/data/systemd/user/gone.service"
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null git -C "$tree" init -q
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null git -C "$tree" add -A
  run env GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null "$tree/tools/lint-cache"
  [ "$status" -eq 1 ]
  [[ $output == *'src/apps/bin/nova-apps-new:3:dir=$HOME/.cache/new (the cache: '* ]]
  [[ $output == *'src/shell/New.qml:2:  property string dir: "/home/a/.cache/new" (the cache: '* ]]
  [[ $output == *'data/systemd/user/nova-new.service:2:ExecStart=/usr/bin/nova-new %C/new (the cache: '* ]]
  [[ $output != *gone.service* ]]
  [[ $output == *"src/cli/bin/nova-update: listed in tools/lint-cache, and no longer uses the cache: take it off the list"* ]]
  [[ $output == *"src/theme/src/paths.rs: listed in tools/lint-cache, and gone: take it off the list"* ]]
  [[ $output != *"installer/nova-usb"* ]]
}
