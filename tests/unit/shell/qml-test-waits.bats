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
# The Timers listed here are the fixed waits kept, one line a Timer
# (fixed-waits.awk), each about time: its length, or when it comes in
# another wait, is the behaviour under test, and why is said beside it. A
# new one fails this test. So does a look that waits a fixed time: one that
# returns until a clock or a count of looks runs out with no condition of
# the test's beside it (charge-test waited ten looks and 500 ms so), and a
# wait for a condition that never holds. A time that is the behaviour is
# otherwise measured, not slept through: the moment a thing came, from
# Date.now() as it came, checked against its bounds (lock-view's 1.5 s,
# polkit-card's 300 ms).
#
# What a test reads when it looks is the file as it is then: a FileView it
# reads again at each look (reload(), then text()) says blockAllReads.
# Quickshell's blockLoading blocks only until the file has loaded once, and
# a FileView with neither never does; after that, reload() reads on in the
# background and text() answers at once with the read before, so a check
# counted one look behind (fresh-reads.awk). One the test waits for
# (waitForJob()), or that hears its reads (onLoaded), is read as it is.
#
# What a test writes is in place before it goes on: a FileView it writes
# (setText(), setData(), writeAdapter()) says blockWrites, or hears its
# writes (onSaved, in its block or in a Connections block aimed at it) and
# goes on from there (late-writes.awk). Otherwise Quickshell writes on
# another thread, to a temporary copy that it syncs to disk and then
# renames into place, and a stub the shell starts at once can still read
# the old file: charge-test's second read of the charge limit found the old
# answer on CI's disk, and failed there and on every run on this laptop's
# disk, while a /tmp in memory, where the sync takes no time, hid it.

load ../test_helper

qml=$REPO_ROOT/tests/qml

waits=(
  # Waits written in the Timer, kept as they are about time.
  # The rows made anew 1.2 s into a failure's two seconds: when, in them, is
  # the case under test (a timer of the row's would start again then).
  "network-prompt-test.qml 1200"
  # Yardsticks: never waited for, only asked whether still running when the
  # timer under test ends, which tells a timer started again from one left
  # alone without reading the clock (each test's header).
  # Against the failure's two seconds, started with them.
  "network-prompt-test.qml 2600"
  # Against the battery service's countdown, started just before the wake,
  # 5/8 of its wait, whatever the test makes that.
  "battery-service-test.qml -"
  # A look kept as it is about time: mobile data turned off at the radio,
  # two of the service's 2 s polls pass with nothing asked.
  "mobile-data-poll-test.qml 5000"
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
  # (no interval: Qt's second); looks that wait a fixed time: 21 and 22 (a
  # clock, alone or with ||), 23 (a count of looks), 26 and 27 (a condition
  # that never holds). Not: 15 (a look), 16 (a turn of the event loop), 17
  # (a look of 500 ms), 18 and 19 (a comment, a string), 24 and 25
  # (deadlines on a condition), 28 (a wait for one that comes).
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
  function go() {
    if (Date.now() - since < 500) return
    if (busy || Date.now() - since < 800) return
    if (++tries < 10) return
    if (!ready() && Date.now() - started < 5000) return
    if (!ready() && ++tries < 100) return
    when(() => false, 5000, next)
    when(() => false, "nothing comes", next)
    when(() => ready, 5000, next)
  }
}
EOF
  printf 'Item {\n  Timer { interval: 100 }\n  Timer { interval: 99 }\n}\n' >"$SCRATCH/B.qml"
  run awk -f "$BATS_TEST_DIRNAME/fixed-waits.awk" "$SCRATCH/A.qml" "$SCRATCH/B.qml"
  local want
  want=$(printf '%s\n' 1500 300 200 - - - - 500 800 "10 looks" 5000 - | sed "s#^#$SCRATCH/A.qml #"; echo "$SCRATCH/B.qml 100")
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
  # Counted: calls (blockLoading, read again), bare (neither, read again),
  # held (by a property), multi (its own lines). Not: once (read once), fresh
  # (blockAllReads), plain (read in the background, heard by onLoaded),
  # waited (its read waited for), gone (a comment).
  cat >"$SCRATCH/A.qml" <<'EOF'
Item {
  FileView { id: calls; path: "calls"; blockLoading: true; printErrors: false }
  FileView { id: once; blockLoading: true }
  FileView { id: fresh; blockLoading: true; blockAllReads: true }
  FileView { id: plain; onLoaded: seen(text()) }
  FileView { id: bare; path: "bare" }
  FileView { id: waited; path: "waited" }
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
    bare.reload()
    waited.reload()
    waited.waitForJob()
    held.reload()
    multi . reload()
    // gone.reload()
    return once.text()
  }
}
EOF
  run awk -f "$BATS_TEST_DIRNAME/fresh-reads.awk" "$SCRATCH/A.qml"
  local want
  want=$(printf '%s\n' calls bare held multi | sed "s#^#$SCRATCH/A.qml #")
  teardown_scratch
  [ "$output" = "$want" ]
}

@test "a file a QML test writes is in place before the test goes on" {
  run bash -c "cd '$qml' && find . -name '*.qml' -print0 | LC_ALL=C sort -z |
    xargs -0 awk -f '$BATS_TEST_DIRNAME/late-writes.awk' | sed 's#^\./##'"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the late-write check sees a write that may land later, however it is held" {
  setup_scratch
  # Counted: bare (written by its id), multi (its own lines), held (by a
  # property), bytes (setData), adapted (writeAdapter), loaded (a
  # Connections that hears its reads, not its writes), other (in a file of
  # its own). Not: blocked (blockWrites), saved (onSaved), connected (heard
  # by a Connections), read (never written), gone (a comment and a string).
  cat >"$SCRATCH/A.qml" <<'EOF'
Item {
  FileView { id: bare; path: "bare" }
  FileView { id: blocked; path: "blocked"; blockWrites: true }
  FileView { id: saved; path: "saved"; onSaved: next() }
  FileView {
    id: multi
    path: "multi"
  }
  property FileView held: FileView { path: "held" }
  FileView { id: bytes; path: "bytes" }
  FileView { id: adapted; JsonAdapter { property int a } }
  FileView { id: connected; path: "connected" }
  FileView { id: loaded; path: "loaded" }
  FileView { id: read; path: "read" }
  FileView { id: gone; path: "gone" }
  Connections {
    target: connected
    function onSaved() { next() }
  }
  Connections { target: loaded; function onLoaded() { next() } }
  function go() {
    bare.setText("a")
    blocked.setText("a")
    saved.setText("a")
    multi . setText("a")
    held.setText("a")
    bytes.setData(stuff)
    adapted.writeAdapter()
    connected.setText("a")
    loaded.setText("a")
    // gone.setText("a")
    console.info("gone.setText(1)")
    return read.text()
  }
}
EOF
  printf 'Item {\n  FileView { id: other; path: "x" }\n  Component.onCompleted: other.setText("1")\n}\n' >"$SCRATCH/B.qml"
  run awk -f "$BATS_TEST_DIRNAME/late-writes.awk" "$SCRATCH/A.qml" "$SCRATCH/B.qml"
  local want
  want=$(printf '%s\n' bare multi held bytes adapted loaded | sed "s#^#$SCRATCH/A.qml #"; echo "$SCRATCH/B.qml other")
  teardown_scratch
  [ "$output" = "$want" ]
}
