#!/usr/bin/env bats

# A QML test waits for what it checks, not for a time: it looks every 50 ms
# with a deadline that is a failure (when(ready, what, then)), and goes on the
# moment the condition holds. A check made once a fixed time has run out
# fails on a machine slower than the one it was timed on (style-hyprland on
# CI, calendar-accounts' read of a file written on a thread of its own), and
# a check that nothing came, made after one, passes a build that does it
# late. Where a test checks that something does not happen, it waits for
# the moment that thing would have started, read from the code under test
# (its process ended, its state set), as tests/qml/store-closed-test.qml
# does.
#
# The Timers listed here are the fixed waits not converted yet, one line a
# Timer (fixed-waits.awk): each one converted leaves the list, and a new one
# fails this test.
#
# What a test reads when it looks is the file as it is then: a FileView it
# reads again at each look (reload(), then text()) says blockAllReads.
# Quickshell's blockLoading blocks only until the file has loaded once;
# after that, reload() reads on in the background and text() answers at
# once with the read before, so a check counted one look behind
# (fresh-reads.awk).

load ../test_helper

qml=$REPO_ROOT/tests/qml

waits=(
  # Waits written in the Timer.
  "batterylife-profiles-test.qml 500"
  "batterylife-profiles-test.qml 500"
  "batterylife-profiles-test.qml 500"
  "clipboard-history-test.qml 1500"
  "dnd-schedule-test.qml 700"
  "keyboard-layout-seat-test.qml 200"
  "keyboard-layout-seat-test.qml 500"
  "mic-light-test.qml 300"
  "nightlight-service-test.qml 1200"
  "screentime-total-test.qml 200"
  "service-hold-test.qml 200"
  "system-update-test.qml 200"
  "system-update-test.qml 500"
  "tray-menu-test.qml 400"
  "wake-test.qml 700"
  "watched-file-test.qml 500"
  "weather-panel-test.qml 200"
  # A Timer each test aims at its own waits, a later(ms, next) or wait(ms).
  "batterylife-live-test.qml -"
  "batterylife-service-test.qml -"
  "calendar-unlock-test.qml -"
  "lock-hint-test.qml -"
  "lock-stranded-test.qml -"
  "lock-view-test.qml -"
  "mobile-data-test.qml -"
  "network-enterprise-test.qml -"
  "network-prompt-test.qml -"
  "notifications-commands-test.qml -"
  "notifications-keep-test.qml -"
  "polkit-card-test.qml -"
  "polkit-lock-test.qml -"
  "power-modes-test.qml -"
  "settings-state-test.qml -"
)

@test "a QML test waits for what it checks: no fixed wait but the ones listed" {
  run bash -c "cd '$qml' && find . -name '*.qml' -print0 | LC_ALL=C sort -z |
    xargs -0 awk -f '$BATS_TEST_DIRNAME/fixed-waits.awk' | sed 's#^\./##'"
  [ "$status" -eq 0 ]
  diff <(printf '%s\n' "$output" | LC_ALL=C sort) <(printf '%s\n' "${waits[@]}" | LC_ALL=C sort)
}

@test "the fixed-wait check sees one however it is written, and leaves the looks alone" {
  setup_scratch
  # Counted: 2 (a wait of its own lines), 9 (on one line), 10 (held by a
  # property), 11 (aimed as it starts), 12 (bound), 13 (worked out), 14
  # (no interval: Qt's second). Not: 15 (a look), 16 (a turn of the event
  # loop), 17 (a look of 500 ms), 18 and 19 (a comment, a string).
  cat >"$SCRATCH/A.qml" <<'EOF'
Item {
  Timer {
    id: settle
    interval: 1500
    onTriggered: {
      if (a) { b() }
    }
  }
  Timer { id: soon; interval: 300 }
  property Timer later: Timer { interval: 200; onTriggered: next() }
  Timer { id: pause; property var next: null; onTriggered: next() }
  Timer { interval: test.slow ? 2000 : 500 }
  Timer { interval: 1000 * 2 }
  Timer { running: true }
  Timer { interval: 50; repeat: true; onTriggered: if (ready()) stop() }
  Timer { interval: 0; onTriggered: next() }
  Timer { interval: 500; repeat: true }
  // Timer { interval: 900 }
  property string note: "Timer { interval: 900 }"
}
EOF
  printf 'Item {\n  Timer { interval: 100 }\n  Timer { interval: 99 }\n}\n' >"$SCRATCH/B.qml"
  run awk -f "$BATS_TEST_DIRNAME/fixed-waits.awk" "$SCRATCH/A.qml" "$SCRATCH/B.qml"
  local want
  want=$(printf '%s\n' 1500 300 200 - - - - | sed "s#^#$SCRATCH/A.qml #"; echo "$SCRATCH/B.qml 100")
  teardown_scratch
  [ "$output" = "$want" ]
}

@test "a file a QML test reads again at each look is read as it is then" {
  run bash -c "cd '$qml' && find . -name '*.qml' -print0 | LC_ALL=C sort -z |
    xargs -0 awk -f '$BATS_TEST_DIRNAME/fresh-reads.awk' | sed 's#^\./##'"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the fresh-read check sees a reader that answers with the read before, however it is held" {
  setup_scratch
  # Counted: calls (blockLoading, read again), held (by a property), multi
  # (its own lines). Not: once (read once), fresh (blockAllReads), plain
  # (read in the background, heard by onLoaded), gone (a comment).
  cat >"$SCRATCH/A.qml" <<'EOF'
Item {
  FileView { id: calls; path: "calls"; blockLoading: true; printErrors: false }
  FileView { id: once; blockLoading: true }
  FileView { id: fresh; blockLoading: true; blockAllReads: true }
  FileView { id: plain; onLoaded: seen(text()) }
  property FileView held: FileView { blockLoading: true }
  FileView {
    id: multi
    blockLoading: true
  }
  FileView { id: gone; blockLoading: true }
  function look() {
    calls.reload()
    fresh.reload()
    plain.reload()
    held.reload()
    multi . reload()
    // gone.reload()
    return once.text()
  }
}
EOF
  run awk -f "$BATS_TEST_DIRNAME/fresh-reads.awk" "$SCRATCH/A.qml"
  local want
  want=$(printf '%s\n' calls held multi | sed "s#^#$SCRATCH/A.qml #")
  teardown_scratch
  [ "$output" = "$want" ]
}
