#!/usr/bin/env bats

# One look, one home. Each of the shell's sizes, corners and animation times
# is a value of src/shell/Commons/Style.qml, and the pill at the bottom of
# the screen is one component, Ui/Pill.qml, in one window, Ui/PillWindow.qml.
# Written out again in a file, a value drifts from the others: the OSD's
# volume card had a padding and a row of its own and came out twice the
# dictation's pill, which it stands in for at the bottom of the screen, and
# the dictation's pill, in a window of its own, came out a pixel taller than
# the volume's at a scale of 1.6. style-values.awk finds a place that
# writes one again; a line that means its own number says why, in a
# `// style-values: <why>` comment, and the shell has few of those.

load ../test_helper

shell=$REPO_ROOT/src/shell

# What the check finds in the QML under <dir>, a line each.
found() {
  (cd "$1" && find . -name '*.qml' -print0 | LC_ALL=C sort -z |
    xargs -0 awk -f "$BATS_TEST_DIRNAME/style-values.awk" | sed 's#^\./##')
}

@test "the shell's QML takes its sizes, corners and times from Style, and its pills are Pills in PillWindows" {
  run found "$shell"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the lines that keep a number of their own are few, and each says why" {
  # The shake's three quick steps (Ui/Shake.qml), the dictation's wave, five
  # click targets that keep today's size however small the type (a switch, a
  # switch's row, a slider's knob and height, a bar button), the clock's, the
  # weather's and the tray's widths, the seam of the background's wipe, and
  # the welcome's keycap, round as a key is. One taken away lowers this too.
  run bash -c "cd '$shell' && grep -rn --include='*.qml' 'style-values:' . | wc -l"
  [ "$output" -le 14 ]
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
  # The dictation as it is: its pill a Pill in a PillWindow.
  cat >"$SCRATCH/shell/plugins/dictation/Dictation.qml" <<'EOF'
Item {
  onShownChanged: Bottom.claim("dictation", 0)
  PillWindow { rowWidth: row.implicitWidth }
}
EOF
  # The dictation as it was: a Pill in a window of its own (found, as a
  # claim of the bottom with no PillWindow, and the Pill outside one).
  cat >"$SCRATCH/shell/plugins/a/Old.qml" <<'EOF'
Item {
  onShownChanged: Bottom.claim("dictation", 0)
  PanelWindow {
    Pill { rowWidth: row.implicitWidth }
  }
}
EOF
  # The same under the modules' names, as a panel that imports qs.Ui as Ui
  # writes them: a Pill in a window of its own (found, both), and a card
  # in a PillWindow (not).
  cat >"$SCRATCH/shell/plugins/a/Named.qml" <<'EOF'
Item {
  onShownChanged: Commons.Bottom.claim("weather", 0)
  PanelWindow {
    Ui.Pill { rowWidth: row.implicitWidth }
  }
}
EOF
  cat >"$SCRATCH/shell/plugins/a/Card.qml" <<'EOF'
Item {
  onShownChanged: Bottom.claim("card", 0)
  Ui.PillWindow { rowWidth: row.implicitWidth }
}
EOF
  # The PillWindow itself holds the Pill.
  cat >"$SCRATCH/shell/Ui/PillWindow.qml" <<'EOF'
PanelWindow {
  Pill { id: card }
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
  # height of its own), 28 (a letter spacing), 29 (a corner kept at least
  # a number), 30 and 31 (a number added or taken), 32 (one of two
  # numbers), 33 (a panel's width of its own), 47 (motion, a QML object's
  # after a JavaScript one's). Not: 14 (a share), 15 (a comment), 16 (a
  # string), 17 (a request's duration), 18 and 20 (meant, said on the line
  # and above), 21 (zero), 22 (a pixel), 23 and 25 (Style's), 27 (a floor
  # of two pixels), 34 (Style's), 35 (numbers Style.space scales), 36 (a
  # number that multiplies), 37 (a time of nought), 41 (a JavaScript
  # object's duration), 44 (one of a Style value and a pixel), 45 (a
  # spacing of a value or none).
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
    font.letterSpacing: 1.2
    radius: Math.max(4, Style.cornerRadius)
    implicitWidth: words.implicitWidth + 20
    width: parent.width - 80
    border.width: current ? 2 : 1
    wantWidth: Style.space(320)
    font.letterSpacing: Style.font.capsSpacing
    width: Style.space(menu.wide(menu.here) ? 520 : 300) + Style.space(4)
    width: Math.max(2, modelData.width - 2 * hair)
    NumberAnimation { duration: 0 }
    function say() {
      show({
        message: "x",
        duration: 300
      })
    }
    border.width: current ? Style.chosenBorderWidth : 1
    font.letterSpacing: on ? gap : 0
    NumberAnimation {
      duration: 500
    }
  }
}
EOF
  run found "$SCRATCH/shell"
  teardown_scratch
  [ "$status" -eq 0 ]
  diff <(printf '%s\n' "$output" | cut -d: -f1-3) - <<'EOF'
plugins/a/Named.qml:4: pill
plugins/a/Named.qml:2: pill
plugins/a/Old.qml:4: pill
plugins/a/Old.qml:2: pill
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
plugins/a/View.qml:28: type
plugins/a/View.qml:29: corner
plugins/a/View.qml:30: size
plugins/a/View.qml:31: size
plugins/a/View.qml:32: size
plugins/a/View.qml:33: size
plugins/a/View.qml:47: motion
plugins/osd/Osd.qml:6: pill
plugins/osd/Osd.qml:7: frame
plugins/osd/Osd.qml:2: pill
EOF
}

@test "the check reads a property at a time, in its place, and finds a number kept, picked or written first" {
  # Cases a review planted. V.qml, found: 3 and 4 (letter spacings of their
  # own), 9 and 10 (corners kept at least or at most a number, first or
  # second), 13 (a corner picked), 14 (a corner property), 16 to 19 (a
  # number taken or added, after or before), 20 and 21 (a least and a most
  # of their own, second), 22 and 23 (a number picked beside a scaled one),
  # 26 to 28 (a panel's width of its own, as a number, spaceReal or
  # rounded), 29 and 30 (lengths outside the usual names), 31 and 32 (a
  # time picked, a duration declared), 38 (a margin), 49 (a font size
  # picked), 51 (a least of 12 px), 52 (a panel's width wider than the
  # class's), 53 (a number taken). Not: 5 and 6 (scaled, spaceReal too), 7
  # and 8 (a letter spacing that multiplies), 11 and 12 (corners of Style's
  # alone), 15 (Style's), 24 (a factor picked), 25 (a number that
  # multiplies, which might be a count: 24 * hourHeight), 33 (a pause), 34
  # to 36 (a timer, an opacity, a z), 37 (an image's sourceSize), 39 (a
  # line height), 42 and 43 (a JavaScript object's keys), 47 (in a /* */
  # comment), 50 (one pixel taken), 54 (a scaled least).
  # W.qml, found: 8 (a least of its own after a scaled one), 9 (a corner
  # round in a square theme), 10 (two pixels taken). Not: 3 to 6 (the line
  # read past a ; or a }), 7 (sourceSize), 12 and 15 (JavaScript objects'
  # keys), 17 (a Style time that multiplies), 18 (a count times a length),
  # 19 (a bar button's margin, which it scales), 20 (a time from a speed,
  # kept at least a floor), 21 (a number of a call inside Math.min), 22 (a
  # font size kept at least a pixel), 23 (Style's corner).
  setup_scratch
  mkdir -p "$SCRATCH/shell/plugins/x"
  cat >"$SCRATCH/shell/plugins/x/V.qml" <<'EOF'
Item {
  Text {
    font.letterSpacing: 1
    font.letterSpacing: -0.5
    font.letterSpacing: Style.space(1)
    font.letterSpacing: Style.spaceReal(0.5)
    font.letterSpacing: font.pixelSize * 0.04
    font.letterSpacing: Style.font.capsSpacing * 2
    radius: Math.min(8, Style.cornerRadius)
    radius: Math.max(Style.cornerRadius, 4)
    radius: Math.min(Style.cornerRadius, height / 2)
    radius: Style.cornerRadius > 0 ? width * 0.22 : 0
    radius: Style.cornerRadius > 0 ? 4 : 0
    property int corner: Math.max(4, Style.cornerRadius)
    width: parent.width - 2 * Style.spacing.md
    width: parent.width-20
    width: (parent.width - 40) / 2
    implicitWidth: 20 + label.implicitWidth
    implicitWidth: Style.space(20) + 4
    height: Math.max(words.implicitHeight, 54)
    width: Math.min(parent.width, 400)
    width: wide ? Style.space(300) : 200
    width: wide ? 200 : Style.space(300)
    width: Style.space(10) * (wide ? 2 : 1)
    implicitHeight: count * 40
    wantWidth: 320
    wantWidth: Style.spaceReal(320)
    wantWidth: Math.round(Style.space(320))
    cellWidth: 40
    property int rowHeight: 40
    NumberAnimation { duration: slow ? 400 : 200 }
    property int duration: 250
    PauseAnimation { duration: 500 }
    Timer { interval: 300 }
    opacity: on ? 1 : 0.5
    z: on ? 2 : 1
    sourceSize.width: 64
    anchors.topMargin: -4
    lineHeight: 1.2
    function geometry() {
      return {
        width: 300,
        height: 200
      }
    }
    /*
      duration: 300
    */
    font.pixelSize: big ? 20 : 14
    width: count - 1
    implicitWidth: Math.max(12, Style.barSize(12))
    wantWidth: Style.spacing.panelWidth + Style.space(40)
    Layout.preferredWidth: parent.width / 3 - 10
    implicitHeight: Math.max(Style.space(22), _knob + Style.spacing.md)
  }
}
EOF
  cat >"$SCRATCH/shell/plugins/x/W.qml" <<'EOF'
Item {
  Text {
    font { letterSpacing: Style.font.capsSpacing; weight: 600 }
    font.letterSpacing: Style.font.capsSpacing; maximumLineCount: 2
    Layout.fillWidth: true; Layout.columnSpan: wide ? 2 : 1
    width: Style.space(10); z: layers - 20
    sourceSize.width: hi ? 128 : 64
    width: Math.max(Style.space(40), 40)
    radius: Math.max(Style.space(4), Style.cornerRadius)
    height: Style.spacing.controlHeight - 2
    model: [{
      duration: 300
    }]
    property var spec: ({
      duration: 300
    })
    NumberAnimation { duration: Style.motion.quick * 2 }
    contentHeight: 24 * view.hourHeight
    BarButton { margin: 6 }
    NumberAnimation { duration: Math.max(6000, tape.implicitWidth * 25) }
    implicitWidth: Math.min(Number(setting(maxWidth, 280)), line.implicitWidth)
    font.pixelSize: Math.max(1, Math.floor(dotSize))
    radius: Style.cornerRadius
  }
}
EOF
  run found "$SCRATCH/shell"
  teardown_scratch
  [ "$status" -eq 0 ]
  diff <(printf '%s\n' "$output" | cut -d: -f1-3) - <<'EOF'
plugins/x/V.qml:3: type
plugins/x/V.qml:4: type
plugins/x/V.qml:9: corner
plugins/x/V.qml:10: corner
plugins/x/V.qml:13: corner
plugins/x/V.qml:14: corner
plugins/x/V.qml:16: size
plugins/x/V.qml:17: size
plugins/x/V.qml:18: size
plugins/x/V.qml:19: size
plugins/x/V.qml:20: size
plugins/x/V.qml:21: size
plugins/x/V.qml:22: size
plugins/x/V.qml:23: size
plugins/x/V.qml:26: size
plugins/x/V.qml:27: size
plugins/x/V.qml:28: size
plugins/x/V.qml:29: size
plugins/x/V.qml:30: size
plugins/x/V.qml:31: motion
plugins/x/V.qml:32: motion
plugins/x/V.qml:38: size
plugins/x/V.qml:49: type
plugins/x/V.qml:51: size
plugins/x/V.qml:52: size
plugins/x/V.qml:53: size
plugins/x/W.qml:8: size
plugins/x/W.qml:9: corner
plugins/x/W.qml:10: size
EOF
}

@test "the check finds a gap, a pad, an inset or a place of its own, and leaves a count, a wait and a speed" {
  # Found: 3 to 8 (a gap, a pad, a padX, an inset, a ringGap, a
  # verticalInset), 9 and 10 (a place offset by a number of its own, as
  # Capture's size label once was), 11 (a place of its own), 12 (a place
  # picked), 13 (one named for a place). Not: 14 and 15 (scaled), 16 (a pad that
  # multiplies), 17 (a pixel), 18 (a place of nought), 19 (a touchpad, no
  # length), 20 (a count named a size), 21 (a wait, no motion), 22 (a z),
  # 23 (a share of the width), 24 and 25 (a speed and a count along an
  # axis). Found too: 26 (a place whose name ends in "row" that is no
  # row: arrowX).
  setup_scratch
  mkdir -p "$SCRATCH/shell/plugins/x"
  cat >"$SCRATCH/shell/plugins/x/G.qml" <<'EOF'
Item {
  Rectangle {
    readonly property int gap: 8
    readonly property real _pad: 12
    property real padX: wide ? 14 : Style.space(10)
    readonly property real inset: Math.max(16, edge)
    property int ringGap: 6
    readonly property real verticalInset: padding * 2 + 4
    x: Math.max(0, Math.min(parent.width - width, cornerX + 12))
    y: Math.max(0, Math.min(parent.height - height, cornerY - 12))
    x: 24
    y: atTop ? 0 : 40
    readonly property real cornerX: pointX + 6
    readonly property real cornerY: pointY + Style.space(12)
    readonly property int gap: Style.space(8)
    readonly property real _pad: 2 * Style.spacing.md
    readonly property real _inset: 1
    x: 0
    property var touchpad: 4
    property int pageSize: 20
    property int holdDuration: 600
    z: 10
    x: parent.width / 3
    property real velocityY: 40
    property int tileCountX: 3
    readonly property real arrowX: 12
  }
}
EOF
  run found "$SCRATCH/shell"
  teardown_scratch
  [ "$status" -eq 0 ]
  diff <(printf '%s\n' "$output" | cut -d: -f1-3) - <<'EOF'
plugins/x/G.qml:3: size
plugins/x/G.qml:4: size
plugins/x/G.qml:5: size
plugins/x/G.qml:6: size
plugins/x/G.qml:7: size
plugins/x/G.qml:8: size
plugins/x/G.qml:9: size
plugins/x/G.qml:10: size
plugins/x/G.qml:11: size
plugins/x/G.qml:12: size
plugins/x/G.qml:13: size
plugins/x/G.qml:26: size
EOF
}
