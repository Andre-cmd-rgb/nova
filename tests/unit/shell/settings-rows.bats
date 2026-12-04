#!/usr/bin/env bats

# Settings' rows are grouped as macOS groups them: each Section that holds a
# row is one framed group round all of its rows (plugins/settings/Section.qml,
# checked in tests/qml/settings-section-test.qml), and a switch (Ui/Toggle.qml)
# draws no card of its own. So a Toggle or a Line that no Section holds would
# stand bare, a row with no frame among framed ones, as each switch once stood
# in a card of its own: settings-rows.awk finds one. It finds words or a
# button beside a Section's rows too, which the frame would hold unpadded,
# against its edge: they go in a Block, a row of their own, or under the
# group. And it finds a section's title drawn by a PanelSectionHeader
# outside Section.qml, which would stand at the page's edge rather than in
# the column every Section's title stands in.

load ../test_helper

settings=$REPO_ROOT/src/shell/plugins/settings

# The types of the files in <dir> whose root is one of <types>, on a line.
rooted() {
  local dir=$1 type file
  shift
  for file in "$dir"/*.qml; do
    for type in "$@"; do
      if grep -q "^$type {" "$file"; then
        basename "$file" .qml
        break
      fi
    done
  done | tr '\n' ' '
}

# The types the shell shares (qs.Commons', qs.Ui's), for the view folder
# <dir> in the shell, whose root is a QtObject (Commons' UpdateRun, which
# Settings and the App Center both hold): its first object, the root. A name
# the folder has a file of is that file's, and left to it.
shared_quiet() { # dir
  local file name
  for file in "$1"/../../Commons/*.qml "$1"/../../Ui/*.qml; do
    [[ -f $file ]] || continue
    name=$(basename "$file" .qml)
    [[ ! -e $1/$name.qml ]] || continue
    [[ $(grep -m 1 -E '^[A-Z][A-Za-z0-9_.]*[[:space:]]*\{' "$file") =~ ^QtObject[[:space:]]*\{ ]] && echo "$name"
  done | tr '\n' ' '
}

found() {
  (cd "$1" && awk -v sections="Section $(rooted . Section)" -v rows="$(rooted . Line Toggle Block)" \
    -v quiet="$(rooted . SettingsSheet QtObject) $(shared_quiet "$1")" -f "$BATS_TEST_DIRNAME/settings-rows.awk" ./*.qml | sed 's#^\./##')
}

@test "every row of Settings is in a Section's group" {
  run found "$settings"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the check finds a switch or a row out of a group, and passes the templates" {
  setup_scratch
  mkdir -p "$SCRATCH/settings"
  # A view whose root is a Section, used as one by another.
  cat >"$SCRATCH/settings/LockView.qml" <<'Q'
Section {
  title: "LOCK"
}
Q
  # Found: 3 (a switch alone), 9 (a row in a Column), 29 (said above, but
  # with no reason). Not: 5 (in a Section), 13 (in a view that is a
  # Section), 16 (a template), 20 (a delegate's), 23 (in a string), 24 (in a
  # comment), 27 (meant, said above).
  cat >"$SCRATCH/settings/View.qml" <<'Q'
Column {
  width: 10
  Toggle { label: "Alone" }
  Section {
    Toggle { label: "Grouped" }
  }
  Column {
    spacing: 4
    Line { label: "Bare" }
  }
  LockView {
    width: 10
    Line { label: "Grouped too" }
  }
  component Depth: Line {
    Line { label: "Inside a template" }
  }
  Component {
    id: row
    Line { label: "A delegate" }
  }
  Text {
    text: "Line {"
    // Toggle {
  }
  // settings-rows: a banner of its own
  Line { label: "Keep?" }
  // settings-rows:
  Line { label: "Why?" }
}
Q
  run found "$SCRATCH/settings"
  teardown_scratch
  [ "$status" -eq 0 ]
  diff <(printf '%s\n' "$output" | cut -d: -f1-2) - <<'Q'
View.qml:3
View.qml:9
View.qml:29
Q
}

@test "the check finds words beside a Section's rows, drawn against its frame, and passes footers, blocks and what draws nothing there" {
  setup_scratch
  mkdir -p "$SCRATCH/settings"
  printf 'Line {\n  label: "Hours"\n}\n' >"$SCRATCH/settings/HoursLine.qml"
  printf 'SettingsSheet {\n}\n' >"$SCRATCH/settings/PasswordSheet.qml"
  # Found: 4 (a Caption beside a Line), 12 (a Button beside a row of the
  # file's own component of a Line), 19 (a Text beside a row of a file
  # whose root is a Line). Not: 5 and 6 (under the group, alone and in a
  # list), 25 to 28 (a Block, a Repeater, a timer, a sheet drawn
  # elsewhere), 34 (in a Section of no row: bare), 38 (meant, said above).
  cat >"$SCRATCH/settings/View.qml" <<'Q'
Column {
  Section {
    Line { label: "A" }
    Caption { text: "Beside" }
    footer: Caption { text: "Under" }
  }
  Section {
    footer: [
      Button { text: "Add…" }
    ]
    Depth { }
    Button { text: "Loose" }
  }
  component Depth: Line {
    label: "Depth"
  }
  Section {
    HoursLine { }
    Text { text: "Loose too" }
  }
  Section {
    function words() {
      return { a: 1 }
    }
    Toggle { label: "B" }
    Block { Caption { text: "In a row" } }
    Repeater { model: 2; delegate: Line { } }
    Timer { interval: 50 }
    PasswordSheet { parent: overlay }
  }
  Section {
    title: "BARE"
    ButtonGroup { }
    Caption { text: "Bare words" }
  }
  Section {
    Line { label: "C" }
    // settings-rows: shown only once the rows hide
    Caption { text: "Empty" }
  }
}
Q
  run found "$SCRATCH/settings"
  teardown_scratch
  [ "$status" -eq 0 ]
  diff <(printf '%s\n' "$output" | cut -d: -f1-2) - <<'Q'
View.qml:4
View.qml:12
View.qml:19
Q
}

@test "the check finds a section's title drawn outside a Section, which stands at the page's edge" {
  setup_scratch
  mkdir -p "$SCRATCH/settings"
  # Found: 3 (a title of its own). Not: 1 in Section.qml, where titles are
  # drawn; 6 (meant, said above).
  printf 'Column {\n  PanelSectionHeader { text: "" }\n}\n' >"$SCRATCH/settings/Section.qml"
  cat >"$SCRATCH/settings/View.qml" <<'Q'
Column {
  Section { title: "TOP" }
  PanelSectionHeader { text: "MOST USED" }
  Column {
    // settings-rows: a caption over a chart, not a section
    PanelSectionHeader { text: "CHART" }
  }
}
Q
  run found "$SCRATCH/settings"
  teardown_scratch
  [ "$status" -eq 0 ]
  diff <(printf '%s\n' "$output" | cut -d: -f1-2) - <<'Q'
View.qml:3
Q
}

@test "the check reads a Section whose rows a Repeater makes, and the file's own component of a Section" {
  setup_scratch
  mkdir -p "$SCRATCH/settings"
  # Found: 6 (beside rows a Repeater makes), 10 (beside rows of the file's
  # own component of a Line, which a Repeater makes and which is declared
  # after), 24 (beside a row in the file's own component of a Section).
  # Not: 14 (beside a Repeater of no row: the section is bare), 17 (a row
  # in a Group, which is a Section, used before it is declared), 27 (a
  # row in a Group), 28 (under its group).
  cat >"$SCRATCH/settings/View.qml" <<'Q'
Column {
  Section {
    Repeater {
      delegate: Line { label: "A job" }
    }
    Caption { text: "Beside" }
  }
  Section {
    Repeater { model: 2; Depth { } }
    Caption { text: "Beside too" }
  }
  Section {
    Repeater { delegate: Rectangle { } }
    Caption { text: "Bare" }
  }
  Group {
    Line { label: "In a group" }
  }
  component Depth: Line {
    label: "Depth"
  }
  component Group: Section {
    Toggle { label: "In the component" }
    Caption { text: "Beside, in the component" }
  }
  Group {
    Line { label: "In a group, after" }
    footer: Caption { text: "Under" }
  }
}
Q
  run found "$SCRATCH/settings"
  teardown_scratch
  [ "$status" -eq 0 ]
  diff <(printf '%s\n' "$output" | cut -d: -f1-2) - <<'Q'
View.qml:6
View.qml:10
View.qml:24
Q
}

@test "the check reads the words in a Section component used before it is declared" {
  setup_scratch
  mkdir -p "$SCRATCH/settings"
  # Found: 4 (beside a row of a Group, a Section declared under it). Not:
  # 8 (in a Group of no row: bare), 11 (in a Column of the same name's
  # place before: no Section).
  cat >"$SCRATCH/settings/View.qml" <<'Q'
Column {
  Group {
    Line { label: "A" }
    Caption { text: "Beside" }
  }
  Group {
    title: "BARE"
    Caption { text: "Bare words" }
  }
  Column {
    Caption { text: "Not in a Section" }
  }
  component Group: Section {
    width: parent.width
  }
}
Q
  run found "$SCRATCH/settings"
  teardown_scratch
  [ "$status" -eq 0 ]
  diff <(printf '%s\n' "$output" | cut -d: -f1-2) - <<'Q'
View.qml:4
Q
}

@test "a type the shell shares whose root is a QtObject (Commons' UpdateRun) passes beside a Section's rows" {
  setup_scratch
  mkdir -p "$SCRATCH/shell/plugins/settings" "$SCRATCH/shell/Commons" "$SCRATCH/shell/Ui"
  printf 'import QtQuick\n\n// A run.\nQtObject {\n}\n' >"$SCRATCH/shell/Commons/UpdateRun.qml"
  printf 'Item {\n}\n' >"$SCRATCH/shell/Ui/Caption.qml"
  # Shared, a QtObject; and a file of the view's own by that name, which
  # draws.
  printf 'QtObject {\n}\n' >"$SCRATCH/shell/Commons/Banner.qml"
  printf 'Rectangle {\n}\n' >"$SCRATCH/shell/plugins/settings/Banner.qml"
  # Found: 4 (Ui's Caption, which draws), 5 (the view's own Banner). Not: 3
  # (Commons' QtObject).
  cat >"$SCRATCH/shell/plugins/settings/View.qml" <<'Q'
Section {
  Line { label: "Nova" }
  UpdateRun { id: run }
  Caption { text: "Beside" }
  Banner { }
}
Q
  run found "$SCRATCH/shell/plugins/settings"
  teardown_scratch
  [ "$status" -eq 0 ]
  diff <(printf '%s\n' "$output" | cut -d: -f1-2) - <<'Q'
View.qml:4
View.qml:5
Q
}
