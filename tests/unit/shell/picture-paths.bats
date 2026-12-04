#!/usr/bin/env bats

# A picture another program names, an MPRIS player's cover, a tray icon, a
# file copied, may be a pipe: Qt, opening it, blocks the shell's picture
# loading, or its main thread through the icon provider, for good, and the
# shell's quit with it. An icon's name with ../ in it climbs out of the
# theme to such a file. The media widget's cover loaded the player's file
# straight (and a cover on the network fetched it). So each picture the
# shell loads goes through Commons/Pictures.qml, or says where it comes from
# (picture-paths.awk), and an icon is looked up by a plain name alone.

load ../test_helper

shell=$REPO_ROOT/src/shell

# The files under <dir> whose root is a picture, by type name, on a line.
images() {
  grep -rlE '^[A-Z][A-Za-z0-9_.]*Image[ \t]*\{' "$1" --include='*.qml' | xargs -r -n1 basename | sed 's/\.qml$//' | tr '\n' ' '
}

found() {
  (cd "$1" && find . \( -name '*.qml' -o -name '*.js' \) -print0 | sort -z \
    | xargs -0 awk -v images="$(images .)" -f "$BATS_TEST_DIRNAME/picture-paths.awk" | sed 's#^\./##')
}

@test "every picture the shell loads says where it comes from" {
  run found "$shell"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the check finds the media widget's cover as it was, loaded from the player's file" {
  setup_scratch
  mkdir -p "$SCRATCH/media"
  # src/shell/plugins/services/media/BarWidget.qml before Pictures.qml.
  cat >"$SCRATCH/media/BarWidget.qml" <<'Q'
BarWidget {
  id: widget
  component Cover: BorderSurface {
    id: cover

    readonly property string art: widget.player && widget.player.trackArtUrl ? widget.player.trackArtUrl : ""

    width: Style.space(64)
    height: width

    Image {
      anchors.fill: parent
      anchors.margins: Style.space(2)
      visible: cover.art !== ""
      source: cover.art
      // Covers come as large as 1200 px square, for 64 here.
      sourceSize: Qt.size(width, height)
      fillMode: Image.PreserveAspectCrop
      asynchronous: true
    }
  }
}
Q
  run found "$SCRATCH"
  [ "$status" -eq 0 ]
  [ "$output" = "media/BarWidget.qml:15: the source of this Image says not where its picture comes from: one another program names goes through Pictures.safe() (Commons/Pictures.qml), else say why it may be loaded as it is in a \`// picture-paths: <why>\` comment above" ]
}

@test "the check finds a picture of any kind, said or not, and passes one through Pictures.safe" {
  setup_scratch
  # A file whose root is a picture, used by its name.
  cat >"$SCRATCH/Cover.qml" <<'Q'
AnimatedImage {
  // picture-paths: its user's word
  source: ""
}
Q
  # Found: 4 (an IconImage on one line), 6 (a file's component of one), 9
  # (Cover.qml, used), 15 (an AnimatedImage, carried over lines), 18 (a
  # BorderImage), 24 (said above, but with no reason), 27 and Lib.js's 6
  # (Quickshell.iconPath), Lib.js's 9 and 14 (an icon's URL built from a
  # name). Not: 7 (sourceSize), 11 (through Pictures.safe, over lines too),
  # 22 (said in the comment above, which starts with the word), 26 (a source
  # of a type that is not a picture), Lib.js's 3 (said) and 12 (a URL read,
  # one with no name in it), the strings and the comment.
  cat >"$SCRATCH/View.qml" <<'Q'
Item {
  component Art: Image {}
  property string text: "Image { source: x }"
  IconImage { source: x }
  Art {
    source: y
    sourceSize: Qt.size(2, 2)
  }
  Cover { source: z }
  Image {
    source: a ? Pictures.safe(b,
      c) : ""
  }
  AnimatedImage {
    source: a ? (
      b) : c
  }
  BorderImage { source: x }
  Image {
    // picture-paths: the shell's own
    // file, said over two lines
    source: x
    //picture-paths:
    source: y
  }
  MultiEffect { source: picture }
  readonly property string icon: Quickshell.iconPath(name, true) // Image { source: x }
}
Q
  cat >"$SCRATCH/Lib.js" <<'Q'
function themed(name) {
  // picture-paths: a plain name, checked above
  return Quickshell.iconPath(name)
}
function any(name) {
  return Quickshell.iconPath(name)
}
function built(name) {
  return "image://icon/" + name
}
function read(url) {
  return url.startsWith('image://icon/') ? `image://icon/x` : ""
}
const also = `image://icon/${name}?fallback=x`
Q
  run found "$SCRATCH"
  [ "$status" -eq 0 ]
  local lines
  lines=$(cut -d: -f1,2 <<<"$output" | tr '\n' ' ')
  [ "$lines" = "Lib.js:6 Lib.js:9 Lib.js:14 View.qml:4 View.qml:6 View.qml:9 View.qml:15 View.qml:18 View.qml:24 View.qml:27 " ]
}
