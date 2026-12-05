#!/usr/bin/env bats

# The shell's allocator, Qt buffer and cache settings (src/shell/alloc),
# preloaded into Quickshell as nova-launch-shell does: jemalloc takes them,
# Qt reads QSG_NO_DEPTH_BUFFER and QSG_NO_STENCIL_BUFFER, Qt and Mesa keep
# their caches in the shell's own folder in ~/.local/state and none in
# ~/.cache, and what the shell starts has neither the library nor any of
# those settings in its environment. A shell without the library keeps no
# cache at all, by shell.qml's own pragmas. Quickshell runs offscreen, or
# where it draws under a headless sway of the test's own, with no display,
# bus or home of the session's.

load ../test_helper

# Built once for these, as `cargo test` builds only its tests.
setup_file() {
  if command -v cargo >/dev/null; then
    (cd "$REPO_ROOT" && cargo build --quiet --package nova-shell-alloc)
  fi
}

setup() {
  setup_scratch
  LIB=${CARGO_TARGET_DIR:-$REPO_ROOT/target}/debug/libnova_shell_alloc.so
  [[ -f $LIB ]] || needs "cargo, to build the library"
  QS=$(command -v quickshell) || needs Quickshell
  HOME_DIR=$SCRATCH/home
  mkdir -p "$HOME_DIR" "$SCRATCH/shell"
  COMPOSITOR=''
}

teardown() {
  [[ -z ${COMPOSITOR:-} ]] || { kill "$COMPOSITOR" 2>/dev/null; wait "$COMPOSITOR" 2>/dev/null; } || true
  teardown_scratch
}

# Quickshell with only what it needs to start, and the library preloaded
# (preloaded) or not (plain). env execs Quickshell, so the preload is its: a
# command in between, as timeout would be, would take the library out of
# LD_PRELOAD itself. The runtime directory and the session bus are
# test_helper's, never the session's: the scratch one (setup_scratch) and
# one that is not there; the system bus is one that is not there either.
# Offscreen, or on the test's sway once start_sway has run.
plain() {
  local display=(QT_QPA_PLATFORM=offscreen)
  [[ -z ${SOCKET:-} ]] || display=(QT_QPA_PLATFORM=wayland WAYLAND_DISPLAY="$SOCKET" LIBGL_ALWAYS_SOFTWARE=1)
  timeout 30 env -i PATH="$PATH" HOME="$HOME_DIR" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
    DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" \
    DBUS_SYSTEM_BUS_ADDRESS="unix:path=$SCRATCH/no-system-bus" "${display[@]}" "$@"
}

preloaded() {
  plain LD_PRELOAD="$LIB" "$@"
}

# sway on its headless backend, drawing with the CPU, in a runtime folder of
# its own, as tests/qml/run starts it; SOCKET is its display's whole path.
start_sway() {
  command -v sway >/dev/null || needs sway
  mkdir -m 700 "$SCRATCH/sway"
  printf 'output HEADLESS-1 resolution 1280x720\ndefault_border none\n' >"$SCRATCH/sway.conf"
  env -u WAYLAND_DISPLAY -u DISPLAY -u SWAYSOCK XDG_RUNTIME_DIR="$SCRATCH/sway" WLR_BACKENDS=headless \
    WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 sway -c "$SCRATCH/sway.conf" >"$SCRATCH/sway.log" 2>&1 &
  COMPOSITOR=$!
  local i
  for ((i = 0; i < 100; i++)); do
    SOCKET=$(find "$SCRATCH/sway" -maxdepth 1 -type s -name 'wayland-*' | head -n 1)
    [[ -z $SOCKET ]] || return 0
    sleep 0.1
  done
  cat "$SCRATCH/sway.log" >&2
  return 1
}

# The names the library answers for the caches.
CACHE_NAMES=(QML_DISK_CACHE QML_DISK_CACHE_PATH QT_DISABLE_SHADER_DISK_CACHE QSG_RHI_DISABLE_DISK_CACHE
  MESA_SHADER_CACHE_DISABLE MESA_SHADER_CACHE_DIR __GL_SHADER_DISK_CACHE __GL_SHADER_DISK_CACHE_PATH)

# A shell, in $SCRATCH/shell/shell.qml, that loads Part.qml by a file:// URL,
# as the shell loads its plugins (Qt caches only what comes from files),
# then says how the shell and an app it starts see each of CACHE_NAMES:
# "SHELL name=value ..." and "APP name=value ...", unset where there is no
# value. With <draw> true, it opens a window first and waits for a frame of
# it, so that Qt and Mesa build the window's shaders. <pragmas> go first.
write_shell() { # pragmas draw
  local names
  printf 'import QtQuick\nItem { property int answer: 42 }\n' >"$SCRATCH/shell/Part.qml"
  {
    echo "names='${CACHE_NAMES[*]}'"
    cat <<'EOF'
for name in $names; do
  value=$(printenv "$name") || value=unset
  printf ' %s=%s' "$name" "$value"
done
EOF
  } >"$SCRATCH/shell/app.sh"
  names=$(printf '"%s", ' "${CACHE_NAMES[@]}")
  {
    printf '%s' "$1"
    cat <<'EOF'
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  id: root
  property bool draw: @DRAW@

  function report() {
    const part = Qt.createComponent("file://@SCRATCH@/shell/Part.qml")
    const made = part.createObject(null)
    console.info("PART " + (made ? made.answer : part.errorString()))
    console.info("SHELL" + [@NAMES@].map(name => " " + name + "=" + (Quickshell.env(name) ?? "unset")).join(""))
    app.running = true
  }

  Component.onCompleted: if (!draw) report()

  Process {
    id: app
    command: ["sh", "@SCRATCH@/shell/app.sh"]
    stdout: StdioCollector {
      onStreamFinished: {
        console.info("APP" + text)
        Qt.quit()
      }
    }
  }

  // A frame of the window, read back (Item.grabToImage), which draws it with
  // its shaders; asked for every 50 ms until the window can give one.
  FloatingWindow {
    visible: root.draw
    implicitWidth: 240
    implicitHeight: 120
    color: "black"
    Rectangle {
      id: face
      anchors.fill: parent
      anchors.margins: 10
      radius: 12
      color: "#3060a0"
      Text { anchors.centerIn: parent; text: "Nova"; color: "white"; font.pixelSize: 30 }
    }
    Timer {
      property int tries: 0
      interval: 50
      repeat: true
      running: root.draw
      onTriggered: {
        if (face.grabToImage(() => root.report())) stop()
        else if (++tries > 200) { console.info("NO FRAME"); Qt.quit() }
      }
    }
  }
}
EOF
  } | sed -e "s#@DRAW@#$2#" -e "s#@SCRATCH@#$SCRATCH#g" -e "s#@NAMES@#${names%, }#" >"$SCRATCH/shell/shell.qml"
}

# The DefaultEnv pragmas of Nova's shell.qml, which a shell without the
# library takes.
shell_pragmas() {
  grep '^//@ pragma DefaultEnv ' "$REPO_ROOT/src/shell/shell.qml"
}

# What is in the test's ~/.cache, a path a line, but fontconfig's, which is
# not the shell's (docs/ARCHITECTURE.md, ~/.cache).
in_cache() {
  [[ ! -d $HOME_DIR/.cache ]] || (cd "$HOME_DIR/.cache" && find . -mindepth 1 ! -path './fontconfig' ! -path './fontconfig/*' | sort)
}

# Every compiled QML file anywhere in the scratch, a path a line.
qml_caches() {
  find "$SCRATCH" -name '*.qmlc' | sort
}

FOLDER_REL=.local/state/nova/shell-cache

@test "jemalloc in Quickshell takes the library's settings: two arenas" {
  ldd "$QS" | grep -q libjemalloc || needs "a Quickshell built with jemalloc"
  run preloaded MALLOC_CONF=stats_print:true "$QS" --version
  [ "$status" -eq 0 ]
  [[ $output == *"opt.narenas: 2"* ]]
}

@test "an app the shell starts has neither the library nor jemalloc's settings" {
  # The app reports on itself, and the shell on itself: the shell has the
  # library, so the arenas are its own.
  cat >"$SCRATCH/shell/shell.qml" <<'EOF'
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  FileView {
    id: maps
    path: "/proc/self/maps"
    blockLoading: true
  }
  Process {
    running: true
    command: ["sh", "-c", "echo \"app=$(grep -c nova_shell_alloc /proc/self/maps) preload=${LD_PRELOAD-unset} conf=${MALLOC_CONF-unset}\""]
    stdout: StdioCollector {
      onStreamFinished: {
        console.log("SHELL " + (maps.text().indexOf("libnova_shell_alloc.so") >= 0) + " APP " + text.trim())
        Qt.quit()
      }
    }
  }
}
EOF
  run preloaded "$QS" -n -p "$SCRATCH/shell/shell.qml"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"SHELL true APP app=0 preload=unset conf=unset"* ]]
}

@test "Quickshell's crash handler is off in the shell: a crash ends it, for nova-launch-shell to start again with the library, and nothing goes to ~/.cache" {
  # The crash signals the shell catches, of SIGILL, SIGTRAP, SIGABRT, SIGBUS,
  # SIGFPE and SIGSEGV (SigCgt's bits 3 to 7 and 10, 0x4f8), as it reads them
  # itself; and whether the setting reaches an app.
  cat >"$SCRATCH/shell/shell.qml" <<'EOF'
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  FileView {
    id: status
    path: "/proc/self/status"
    blockLoading: true
  }
  Process {
    running: true
    command: ["sh", "-c", "echo \"${QS_DISABLE_CRASH_HANDLER-unset}\""]
    stdout: StdioCollector {
      onStreamFinished: {
        var caught = status.text().match(/^SigCgt:\s*([0-9a-f]+)$/m)[1]
        console.log("SHELL caught=" + (parseInt(caught.slice(-4), 16) & 0x4f8).toString(16)
          + " set=" + (Quickshell.env("QS_DISABLE_CRASH_HANDLER") || "unset") + " APP " + text.trim())
        Qt.quit()
      }
    }
  }
}
EOF
  run preloaded "$QS" -n -p "$SCRATCH/shell/shell.qml"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"SHELL caught=0 set=1 APP unset"* ]]
  [[ $output == *"Crash handling disabled."* ]]
  [ ! -e "$HOME_DIR/.cache/quickshell" ]
  # Without the library, the handler is Quickshell's: each signal caught, to
  # write ~/.cache/quickshell/crashes and start the shell again without it.
  run plain "$QS" -n -p "$SCRATCH/shell/shell.qml"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"SHELL caught=4f8 set=unset APP unset"* ]]
}

@test "the shell reads no depth or stencil buffer for Qt, and an app it starts reads neither" {
  # Quickshell.env() reads through getenv(), as Qt does for these.
  cat >"$SCRATCH/shell/shell.qml" <<'EOF'
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  Process {
    running: true
    command: ["sh", "-c", "echo \"depth=${QSG_NO_DEPTH_BUFFER-unset} stencil=${QSG_NO_STENCIL_BUFFER-unset}\""]
    stdout: StdioCollector {
      onStreamFinished: {
        console.log("SHELL depth=" + Quickshell.env("QSG_NO_DEPTH_BUFFER") + " stencil=" + Quickshell.env("QSG_NO_STENCIL_BUFFER")
          + " APP " + text.trim())
        Qt.quit()
      }
    }
  }
}
EOF
  run preloaded "$QS" -n -p "$SCRATCH/shell/shell.qml"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"SHELL depth=1 stencil=1 APP depth=unset stencil=unset"* ]]
  # Set in the environment, even empty, the environment's value stands, and
  # reaches the app as any variable does.
  run preloaded QSG_NO_STENCIL_BUFFER= "$QS" -n -p "$SCRATCH/shell/shell.qml"
  echo "$output"
  [[ $output == *"SHELL depth=1 stencil= APP depth=unset stencil="* ]]
}

@test "the shell keeps its compiled QML in its own folder in ~/.local/state, reads it back, and keeps none in ~/.cache" {
  # On the old code Qt kept it in ~/.cache/quickshell/qmlcache, where any app
  # of the user's, and a Flatpak given xdg-cache, could put its own.
  write_shell '' false
  run preloaded "$QS" -n -p "$SCRATCH/shell/shell.qml"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"PART 42"* ]]
  folder=$HOME_DIR/$FOLDER_REL
  [ "$(stat -c %a "$folder")" = 700 ]
  [ "$(qml_caches)" = "$(find "$folder/qmlcache" -name '*.qmlc')" ]
  [ "$(qml_caches | wc -l)" -eq 1 ]
  [ "$(in_cache)" = "" ]
  # The next start reads the file: Qt writes a new one (QSaveFile, another
  # inode) only where it could not read it.
  compiled=$(qml_caches)
  before=$(stat -c %i "$compiled")
  run preloaded "$QS" -n -p "$SCRATCH/shell/shell.qml"
  [ "$status" -eq 0 ]
  [[ $output == *"PART 42"* ]]
  [ "$(stat -c %i "$compiled")" = "$before" ]
  [ "$(in_cache)" = "" ]
}

@test "the shell reads each cache's settings, and an app it starts inherits none of them" {
  write_shell '' false
  run preloaded "$QS" -n -p "$SCRATCH/shell/shell.qml"
  echo "$output"
  [ "$status" -eq 0 ]
  folder=$HOME_DIR/$FOLDER_REL
  [[ $output == *"SHELL QML_DISK_CACHE=aot,qmlc QML_DISK_CACHE_PATH=$folder/qmlcache QT_DISABLE_SHADER_DISK_CACHE=1 QSG_RHI_DISABLE_DISK_CACHE=1 MESA_SHADER_CACHE_DISABLE=false MESA_SHADER_CACHE_DIR=$folder __GL_SHADER_DISK_CACHE=1 __GL_SHADER_DISK_CACHE_PATH=$folder"$'\n'* ]]
  unset_all=''
  for name in "${CACHE_NAMES[@]}"; do unset_all+=" $name=unset"; done
  [[ $output == *"APP$unset_all"* ]]
}

@test "a cache's setting in the environment, the session's or one into ~/.cache, changes nothing for the shell, and its apps get the environment's" {
  write_shell '' false
  session=$HOME_DIR/.local/state/nova/shader-cache
  planted=$HOME_DIR/.cache/quickshell/qmlcache
  run preloaded MESA_SHADER_CACHE_DIR="$session" __GL_SHADER_DISK_CACHE_PATH="$session" \
    QML_DISK_CACHE_PATH="$planted" QT_DISABLE_SHADER_DISK_CACHE=0 "$QS" -n -p "$SCRATCH/shell/shell.qml"
  echo "$output"
  [ "$status" -eq 0 ]
  folder=$HOME_DIR/$FOLDER_REL
  [[ $output == *"SHELL QML_DISK_CACHE=aot,qmlc QML_DISK_CACHE_PATH=$folder/qmlcache QT_DISABLE_SHADER_DISK_CACHE=1 QSG_RHI_DISABLE_DISK_CACHE=1 MESA_SHADER_CACHE_DISABLE=false MESA_SHADER_CACHE_DIR=$folder __GL_SHADER_DISK_CACHE=1 __GL_SHADER_DISK_CACHE_PATH=$folder"$'\n'* ]]
  [[ $output == *"APP QML_DISK_CACHE=unset QML_DISK_CACHE_PATH=$planted QT_DISABLE_SHADER_DISK_CACHE=0 QSG_RHI_DISABLE_DISK_CACHE=unset MESA_SHADER_CACHE_DISABLE=unset MESA_SHADER_CACHE_DIR=$session __GL_SHADER_DISK_CACHE=unset __GL_SHADER_DISK_CACHE_PATH=$session"* ]]
  # The QML went where the shell's answer said, not where the environment did.
  [ "$(qml_caches | grep -c "^$folder/qmlcache/")" -eq 1 ]
  [ -z "$(in_cache)" ]
}

@test "drawing, the shell keeps Mesa's shaders in its own folder, and Qt keeps no programs of its own" {
  # On the old code Mesa kept them in ~/.cache/mesa_shader_cache, and Qt its
  # own in ~/.cache/quickshell/qtshadercache-* and qtpipelinecache-*.
  start_sway
  write_shell '' true
  run preloaded "$QS" -n -p "$SCRATCH/shell/shell.qml"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"PART 42"* ]]
  [[ $output != *"NO FRAME"* ]]
  ls -d "$HOME_DIR/$FOLDER_REL"/mesa_shader_cache*
  [ "$(in_cache)" = "" ]
}

@test "with the library, shell.qml's own pragmas change nothing: drawing, the shell keeps its caches in its folder, and an app gets none" {
  # Nova's shell.qml carries DefaultEnv pragmas that turn each cache off,
  # for a shell without the library. Quickshell sets one only where getenv()
  # has no value, and the library has one for each (the cargo test checks
  # its answers against shell.qml); this is Quickshell itself reading them.
  # Were a pragma taken, MESA_SHADER_CACHE_DISABLE=true would leave Mesa no
  # cache, and QML_DISK_CACHE=aot no compiled QML.
  pragmas=$(shell_pragmas)
  [ -n "$pragmas" ]
  start_sway
  write_shell "$pragmas"$'\n' true
  run preloaded "$QS" -n -p "$SCRATCH/shell/shell.qml"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"PART 42"* ]]
  [[ $output != *"NO FRAME"* ]]
  folder=$HOME_DIR/$FOLDER_REL
  [[ $output == *"SHELL QML_DISK_CACHE=aot,qmlc QML_DISK_CACHE_PATH=$folder/qmlcache QT_DISABLE_SHADER_DISK_CACHE=1 QSG_RHI_DISABLE_DISK_CACHE=1 MESA_SHADER_CACHE_DISABLE=false MESA_SHADER_CACHE_DIR=$folder __GL_SHADER_DISK_CACHE=1 __GL_SHADER_DISK_CACHE_PATH=$folder"$'\n'* ]]
  unset_all=''
  for name in "${CACHE_NAMES[@]}"; do unset_all+=" $name=unset"; done
  [[ $output == *"APP$unset_all"* ]]
  [ "$(qml_caches)" = "$(find "$folder/qmlcache" -name '*.qmlc')" ]
  [ "$(qml_caches | wc -l)" -eq 1 ]
  ls -d "$folder"/mesa_shader_cache*
  [ "$(in_cache)" = "" ]
}

@test "a link on the way to the folder is refused: the shell says why, and keeps no cache anywhere" {
  # An app that could make ~/.local/state/nova a link would have the shell
  # keep its code in a folder of the app's.
  mkdir -p "$HOME_DIR/.local/state" "$SCRATCH/an-apps-folder"
  ln -s "$SCRATCH/an-apps-folder" "$HOME_DIR/.local/state/nova"
  write_shell '' false
  run preloaded "$QS" -n -p "$SCRATCH/shell/shell.qml"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"nova-shell: the shell keeps no cache: $HOME_DIR/.local/state/nova is a link"* ]]
  [[ $output == *"PART 42"* ]]
  [[ $output == *"SHELL QML_DISK_CACHE=aot QML_DISK_CACHE_PATH=unset QT_DISABLE_SHADER_DISK_CACHE=1 QSG_RHI_DISABLE_DISK_CACHE=1 MESA_SHADER_CACHE_DISABLE=true MESA_SHADER_CACHE_DIR=unset __GL_SHADER_DISK_CACHE=0 __GL_SHADER_DISK_CACHE_PATH=unset"* ]]
  [ "$(qml_caches)" = "" ]
  [ "$(in_cache)" = "" ]
  [ "$(find "$SCRATCH/an-apps-folder" -mindepth 1)" = "" ]
}

@test "the library and nova-session-shader-cache take and refuse the same folders, however the paths are written" {
  # The shell's folder is checked by the library (Rust) and the session's by
  # data/session/bin/nova-session-shader-cache (bash), each under the same
  # ~/.local/state/nova: one taking a path the other refuses would leave the
  # shell's caches on and every other program's off, or the other way. The
  # library runs as it loads, so a program it is preloaded into says its
  # verdict on stderr; the helper's is its exit status. Each case in a home
  # of its own: "HOME|XDG_STATE_HOME|what both say", @ the home.
  local helper=$REPO_ROOT/data/session/bin/nova-session-shader-cache case n=0
  local home state want lib_says bash_says given
  local cases=(
    '@||take'
    '@|@/state|take'
    '@|@/state/|take'
    '@|@//state|take'
    '@|@/./state|take'
    '@|@/state/.|take'
    '@/|@/state|take'
    '@/.|@/state|take'
    '@|state|take'
    '@|@/x/../state|refuse'
    '@|@/..|refuse'
    "@|$SCRATCH/elsewhere|refuse"
    'home|@/state|refuse'
  )
  for case in "${cases[@]}"; do
    n=$((n + 1))
    mkdir -p "$SCRATCH/case$n/home/x"
    IFS='|' read -r home state want <<<"${case//@/$SCRATCH/case$n/home}"
    given=(HOME="$home")
    [[ -z $state ]] || given+=(XDG_STATE_HOME="$state")
    lib_says=take bash_says=take
    run env -i "${given[@]}" LD_PRELOAD="$LIB" /usr/bin/true
    [[ $output != *"the shell keeps no cache"* ]] || lib_says=refuse
    run env -i PATH=/usr/bin "${given[@]}" NOVA_FLATPAK="$SCRATCH/no-flatpak" "$helper"
    [ "$status" -eq 0 ] || bash_says=refuse
    echo "$case: the library says $lib_says, the helper $bash_says ($output)"
    [ "$lib_says" = "$want" ]
    [ "$bash_says" = "$want" ]
  done
  # The helper prints the folder as its parts, the session's settings name it.
  run env -i PATH=/usr/bin HOME="$SCRATCH/case4/home" XDG_STATE_HOME="$SCRATCH/case4/home//state/." \
    NOVA_FLATPAK="$SCRATCH/no-flatpak" "$helper"
  [ "$output" = "$SCRATCH/case4/home/state/nova/shader-cache" ]
}

@test "a shell without the library keeps no cache, by shell.qml's pragmas, and an app it starts gets none of them" {
  # A Quickshell started without the library: by hand, or from a tree that
  # has none (nova-launch-shell starts it so), with the crash handler on, so
  # that it starts the shell again in the same process, again without it.
  # Such a shell must not go back to ~/.cache. Drawing, for Qt's and Mesa's
  # caches.
  pragmas=$(shell_pragmas)
  [ -n "$pragmas" ]
  start_sway
  write_shell "$pragmas"$'\n' true
  run plain "$QS" -n -p "$SCRATCH/shell/shell.qml"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ $output == *"PART 42"* ]]
  [[ $output != *"NO FRAME"* ]]
  [[ $output == *"SHELL QML_DISK_CACHE=aot QML_DISK_CACHE_PATH=unset QT_DISABLE_SHADER_DISK_CACHE=1 QSG_RHI_DISABLE_DISK_CACHE=1 MESA_SHADER_CACHE_DISABLE=true MESA_SHADER_CACHE_DIR=unset __GL_SHADER_DISK_CACHE=0 __GL_SHADER_DISK_CACHE_PATH=unset"* ]]
  unset_all=''
  for name in "${CACHE_NAMES[@]}"; do unset_all+=" $name=unset"; done
  [[ $output == *"APP$unset_all"* ]]
  [ "$(qml_caches)" = "" ]
  [ "$(in_cache)" = "" ]
  [ ! -e "$HOME_DIR/.local/state/nova" ]
}
