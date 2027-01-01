#!/usr/bin/env bats

# The joints between Nova's parts: what one names of another, a command, a
# key, a page of Settings, a unit, is there and takes what it is given.
# joints.py reads them all from the sources and the installed tree, once.

load ../test_helper

setup_file() {
  cd "$REPO_ROOT"
  export ROOT=$BATS_FILE_TMPDIR/root JOINTS=$BATS_FILE_TMPDIR/joints
  install_tree "$ROOT"
  python3 tests/unit/tools/joints.py "$ROOT" >"$JOINTS"
}

setup() { setup_scratch; }
teardown() { teardown_scratch; }

# Nothing is missing of these kinds of joints.
whole() { # kind...
  local kind lines
  for kind; do lines+=$(grep "^$kind"$'\t' "$JOINTS" | cut -f2-)$'\n'; done
  lines=$(grep . <<<"$lines") || return 0
  printf '%s\n' "$lines"
  return 1
}

@test "every command one part runs, or the docs name, is there and knows its options" {
  whole commands toggles
}

@test "the shell answers every call, with as many arguments, and has every plugin and layer named" {
  whole "shell calls" layers
}

@test "every entry of the menu does something, and every menu that is opened is there" {
  whole menu
}

@test "every page of Settings has its parts, shows what is read for it, and is where the ways to it lead" {
  whole settings
}

@test "every unit, file and icon that is named is installed" {
  whole units files icons
}

@test "the docs' links, keys, buttons and commands are Nova's" {
  whole docs gone
}

@test "everything installed is used" {
  whole unused
}

@test "the list of keys in the docs is the keys Nova binds" {
  for tool in lua jq xkbcli; do command -v "$tool" >/dev/null || needs "$tool"; done
  "$REPO_ROOT/docs/keys.sh" | diff "$REPO_ROOT/docs/keys.md" - || {
    echo "docs/keys.sh --write makes it again"
    return 1
  }
}

# A change to how the sources are written could leave joints.py finding
# nothing to look at, and so nothing wrong.
@test "the joints are found at all, and a broken one of each kind is named" {
  read -r _ calls _ targets _ plugins _ keys _ programs _ entries _ < <(grep ^read "$JOINTS")
  ((calls > 500 && targets > 15 && plugins > 35 && keys > 120 && programs > 120 && entries > 25))

  mkdir "$SCRATCH/broken"
  cd "$REPO_ROOT"
  git ls-files -z | xargs -0 cp -P --parents -t "$SCRATCH/broken"
  cd "$SCRATCH/broken"
  cat >src/cli/bin/nova-broken <<'END'
#!/bin/bash
# As nova-nowhere does.
nova-missing --now
nova-theme unheard
nova-shell shell unheard
nova-shell shell summon nova.unheard "{}"
nova-shell shell summon
nova-osd -i unheard
nova-settings unheard
nova-hyprland-toggle unheard
systemctl --user start nova-unheard.service
cat /usr/share/nova/unheard
END
  sed -i '0,/{/s//{\n  "unheard.entry": { "label": "x", "icon": "x", "action": "true" },/' data/defaults/menu.jsonc
  echo 'Settings → Unheard, Settings → Keyboard things, `nova unheard`, Super+Ctrl+Shift+Alt+Q, [there](unheard.md)' >>docs/using.md
  echo 'hl.layer_rule({ match = { namespace = "nova-unheard" } })' >>data/hypr/hyprland.lua
  echo 'x=$NOVA_UNHEARD' >>tests/unit/test_helper.bash
  echo 'info.unheard' >>src/shell/plugins/settings/AboutView.qml
  echo 'Item {}' >src/shell/plugins/menu/Unheard.qml
  git init -q .
  git add -A
  python3 "$REPO_ROOT/tests/unit/tools/joints.py" "$ROOT" >"$SCRATCH/found"
  cat "$SCRATCH/found"
  for what in "nova-missing is not installed" "nova-theme knows no unheard" "the shell has no \`shell unheard\`" \
    "\`shell summon\` takes 2 arguments, not 0" \
    "there is no plugin nova.unheard" "the on-screen display has no icon unheard" "Settings has no page unheard" \
    "\`nova-settings state about\` gives no unheard" \
    "there is no toggle unheard" "there is no unit nova-unheard.service" "/usr/share/nova/unheard is not installed" \
    "there is no unheard for it to be in" "Settings has no page called Unheard" "Settings has no page called Keyboard things" "there is no \`nova unheard\`" \
    "no key is Super+Ctrl+Shift+Alt+Q" "unheard.md is not there" "the shell has no layer nova-unheard" \
    "nothing reads NOVA_UNHEARD" "Unheard.qml: nothing uses it" "there is no nova-nowhere"; do
    grep -qF "$what" "$SCRATCH/found" || { echo "not found: $what"; return 1; }
  done
}
