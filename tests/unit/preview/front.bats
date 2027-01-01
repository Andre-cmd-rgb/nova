#!/usr/bin/env bats

# nova-previewer, Quick Look's front on D-Bus, as Files calls it (client), on a
# session bus of its own where nova-quick-look.service put it, with a fake
# nova-shell in the shell's place. The window is tested in tests/qml, what a
# file is described as in the previewer's own tests.

load ../test_helper

# The previewer is built once for these, as `cargo test` builds only its
# tests.
setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-previewer)
  fi
}

setup() {
  setup_scratch
  command -v dbus-run-session >/dev/null || needs dbus-run-session
  export PREVIEWER=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/nova-previewer
  [[ -x $PREVIEWER ]] || needs "cargo, to build nova-previewer"
  export SHELL_LOG=$SCRATCH/shell.log
  mkdir -p "$SCRATCH/bin" "$SCRATCH/files"
  cat >"$SCRATCH/bin/nova-shell" <<'EOF'
#!/bin/bash
printf '%s\t' "$@" >>"$SHELL_LOG"
echo >>"$SHELL_LOG"
[[ -z ${SHELL_FAILS:-} ]]
EOF
  chmod +x "$SCRATCH/bin/nova-shell"
  export NOVA_PREVIEW_SHELL=$SCRATCH/bin/nova-shell
  export NOVA_PREVIEW_IDLE_SECONDS=2
  # GIO would start GVfs on the test's bus, and its FUSE helper reaches for
  # the real runtime folder: local files are all these tests read.
  export GIO_USE_VFS=local
  # What is installed, and the unit's own commands run on it.
  service=$SCRATCH/org.gnome.NautilusPreviewer.service
  sed "s#^Exec=.*#Exec=$PREVIEWER#" "$REPO_ROOT/src/preview/org.gnome.NautilusPreviewer.service" >"$service"
  sed -n -e "s#%t#$XDG_RUNTIME_DIR#g" -e "s#/usr/share/nova/quick-look/org.gnome.NautilusPreviewer.service#$service#" \
    -e 's/^ExecStart=-\?//p' "$REPO_ROOT/src/preview/nova-quick-look.service" >"$SCRATCH/start"
  sed -n -e "s#%t#$XDG_RUNTIME_DIR#g" -e "s#/usr/lib/nova/bin#$REPO_ROOT/src/cli/bin#" \
    -e 's/^ExecStop=-\?//p' "$REPO_ROOT/src/preview/nova-quick-look.service" >"$SCRATCH/stop"
}

teardown() { teardown_scratch; }

@test "Files' calls: shown, replaced in place, closed, navigated; quits when idle" {
  run dbus-run-session -- bash -c 'bash "$SCRATCH/start" && exec "$@"' bash "$BATS_TEST_DIRNAME/client" "$SCRATCH/files"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *DONE* ]]
  [[ $output != *FAIL* ]]
  [ "$(grep -c "^ok " <<<"$output")" -eq 17 ]
}

# Shown as ShowFile answers, and taken away once the shell's call has
# failed, which a busy computer can take a while to run: looked at until then.
@test "a shell that is not there takes the preview away again" {
  export SHELL_FAILS=1
  run dbus-run-session -- bash -c 'bash "$SCRATCH/start"
    call() { gdbus call --session --dest org.gnome.NautilusPreviewer --object-path /org/gnome/NautilusPreviewer "$@"; }
    call --method org.gnome.NautilusPreviewer2.ShowFile "file:///etc/hostname" "" false "" >/dev/null
    for _ in $(seq 100); do
      visible=$(call --method org.freedesktop.DBus.Properties.Get org.gnome.NautilusPreviewer2 Visible)
      [[ $visible != *"<true>"* ]] && break
      sleep 0.1
    done
    echo "$visible"'
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"<false>"* ]]
}

# gdbus monitor listens to the front once it has found it (it starts it),
# and says so; the signal is waited for, not given a moment to come in.
@test "the shell's own calls, as it makes them with gdbus: a direction, and a window closed" {
  run dbus-run-session -- bash -c 'bash "$SCRATCH/start"
    call() { gdbus call --session --dest org.gnome.NautilusPreviewer --object-path /org/gnome/NautilusPreviewer "$@"; }
    gdbus monitor --session --dest org.gnome.NautilusPreviewer >"$SCRATCH/signals" & monitor=$!
    for _ in $(seq 100); do grep -q "is owned by" "$SCRATCH/signals" && break; sleep 0.1; done
    call --method org.gnome.NautilusPreviewer2.ShowFile "file:///etc/hostname" "" false "" >/dev/null
    call --method org.nova.Previewer.Select 5 >/dev/null
    call --method org.nova.Previewer.Closed 1 >/dev/null
    call --method org.freedesktop.DBus.Properties.Get org.gnome.NautilusPreviewer2 Visible
    for _ in $(seq 100); do grep -q SelectionEvent "$SCRATCH/signals" && break; sleep 0.1; done
    kill $monitor'
  echo "$output"
  cat "$SCRATCH/signals"
  [ "$status" -eq 0 ]
  [[ $output == *"<false>"* ]]
  grep -q 'SelectionEvent (uint32 5,)' "$SCRATCH/signals"
}

# In another desktop Space stays Sushi's, or nothing's.
@test "Files is answered from the session's start to its end, and not after" {
  run dbus-run-session -- bash -c '
    asks() { busctl --user call org.gnome.NautilusPreviewer /org/gnome/NautilusPreviewer org.gnome.NautilusPreviewer2 Close; }
    asks && echo "before"
    bash "$SCRATCH/start"
    asks && echo "during"
    bash "$SCRATCH/stop"
    asks && echo "after"; true'
  echo "$output"
  [ "$(grep -xE 'before|during|after' <<<"$output")" = during ]
  [ -z "$(find "$XDG_RUNTIME_DIR" -name '*.service')" ]
}
