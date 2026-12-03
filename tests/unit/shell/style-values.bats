#!/usr/bin/env bats

# One look, one home. Each of the shell's sizes, corners and animation times
# is a value of src/shell/Commons/Style.qml, and the pill at the bottom of
# the screen is one component, Ui/Pill.qml. Written out again in a file, a
# value drifts from the others: the OSD's volume card had a padding and a
# row of its own and came out twice the dictation's pill, which it stands
# in for at the bottom of the screen. style-values.awk finds a place that
# writes one again; a line that means its own number says why, in a
# `// style-values: <why>` comment, and the shell has few of those.

load ../test_helper

shell=$REPO_ROOT/src/shell

# What the check finds in the QML under <dir>, a line each.
found() {
  (cd "$1" && find . -name '*.qml' -print0 | LC_ALL=C sort -z |
    xargs -0 awk -f "$BATS_TEST_DIRNAME/style-values.awk" | sed 's#^\./##')
}

@test "the shell's QML takes its sizes, corners and times from Style, and its pills are Pills" {
  run found "$shell"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the lines that keep a number of their own are few, and each says why" {
  # The shake's three quick steps (Ui/Shake.qml), the dictation's wave, five
  # click targets that keep today's size however small the type (a switch, a
  # switch's row, a slider's knob and height, a bar button), and the clock's,
  # the weather's and the tray's widths.
  run bash -c "cd '$shell' && grep -rn --include='*.qml' 'style-values:' . | wc -l"
  [ "$output" -le 12 ]
  run bash -c "cd '$shell' && grep -rnE --include='*.qml' '//[[:space:]]*style-values:[[:space:]]*$' ."
  [ "$output" = "" ]
}

@test "the check finds each kind, the OSD's old card among them, and leaves the rest" {
  setup_scratch
  mkdir -p "$SCRATCH/shell/plugins/osd" "$SCRATCH/shell/plugins/dictation" "$SCRATCH/shell/plugins/a" "$SCRATCH/shell/Ui"
  # The OSD as it was: a card of its own at the bottom of the screen, its
  # padding scaled but its own (found as a claim of the bottom with no Pill,
  # and the pill's face).
  cat >"$SCRATCH/shell/plugins/osd/Osd.qml" <<'EOF'
Item {
  function open() { Bottom.claim("osd", 1) }
  BorderSurface {
    padding: Style.space(16)
    height: inset.top + Style.font.displayLarge + inset.bottom
    color: Util.alpha(Commons.Color.popups.background, 0.97)
    frame: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Math.max(1, Style.space(2)))
  }
}
EOF
  # The dictation as it is: its pill a Pill.
  cat >"$SCRATCH/shell/plugins/dictation/Dictation.qml" <<'EOF'
Item {
  onShownChanged: Bottom.claim("dictation", 0)
  Pill { rowWidth: 10 }
}
EOF
  # The Pill itself may use the pill's own values.
  cat >"$SCRATCH/shell/Ui/Pill.qml" <<'EOF'
BorderSurface {
  padding: Style.spacing.pillPadding
  color: Util.alpha(Commons.Color.popups.background, 0.97)
}
EOF
  # Found: 3 (type), 4 (corner), 5 (size), 6 (size, a margin), 7 (motion,
  # in a Behavior), 9 (motion, on a line of its own), 11 (frame, over two
  # lines), 13 (pill's size), 24 (motion, a control's fade), 26 (a least
  # height of its own). Not: 14 (a share), 15 (a comment), 16 (a string),
  # 17 (a request's duration), 18 and 20 (meant, said on the line and
  # above), 21 (zero), 22 (a pixel), 23 and 25 (Style's), 27 (a floor of
  # two pixels).
  cat >"$SCRATCH/shell/plugins/a/View.qml" <<'EOF'
Item {
  Text {
    font.pixelSize: 52
    radius: 6
    width: 381
    anchors.leftMargin: 18
    Behavior on x { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
    NumberAnimation on opacity {
      duration: 420
    }
    frame: Border.surfaceSpec("tooltip", "border", Commons.Color.tooltip.border,
      1)
    height: Style.spacing.pillRowHeight
    width: parent.width * 0.5
    // radius: 4 once
    text: "duration: 300"
    function say() { osd(JSON.stringify({ message: "x", duration: 0 })) }
    width: 300 // style-values: a picture's own size
    // style-values: a shake is quicker than Style.motion
    NumberAnimation { duration: 35 }
    radius: 0
    border.width: 1
    radius: Style.cornerRadius
    fade: 60
    fade: Style.motion.quick
    implicitHeight: Math.max(54, words.implicitHeight)
    width: Math.max(2, Style.space(3))
  }
}
EOF
  run found "$SCRATCH/shell"
  teardown_scratch
  [ "$status" -eq 0 ]
  diff <(printf '%s\n' "$output" | cut -d: -f1-3) - <<'EOF'
plugins/a/View.qml:3: type
plugins/a/View.qml:4: corner
plugins/a/View.qml:5: size
plugins/a/View.qml:6: size
plugins/a/View.qml:7: motion
plugins/a/View.qml:9: motion
plugins/a/View.qml:11: frame
plugins/a/View.qml:13: pill
plugins/a/View.qml:24: motion
plugins/a/View.qml:26: size
plugins/osd/Osd.qml:6: pill
plugins/osd/Osd.qml:7: frame
plugins/osd/Osd.qml:2: pill
EOF
}
