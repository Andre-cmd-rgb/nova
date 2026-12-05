#!/usr/bin/env bats

# A picture another program names, an MPRIS player's cover, a tray icon, a
# file copied, may be a pipe: Qt, opening it, blocks the shell's picture
# loading, or its main thread through the icon provider, for good, and the
# shell's quit with it. An icon's name with ../ in it climbs out of the
# theme to such a file. The media widget's cover loaded the player's file
# straight (and a cover on the network fetched it). So each picture the
# shell loads goes through Commons/Pictures.qml, or says where it comes from
# (picture-paths.awk), and an icon is looked up by a plain name alone.
#
# A copy is kept whatever its pixels unless the shell says the room it shows
# it in, and Qt decodes it whole in the shell, up to its own 256 MB cap: a
# player's cover, a tray icon and the clipboard's pictures were (review178
# #8). So each Pictures.safe() or Pictures.waiting() call outside Commons/
# asks for a room, { room: px }, or a thumbnail, { thumb: px }.

load ../test_helper

shell=$REPO_ROOT/src/shell

# The files under <dir> whose root is a picture, by type name, on a line.
images() {
  grep -rlE '^[A-Z][A-Za-z0-9_.]*Image([ \t]|/\*.*\*/)*(\{|$)' "$1" --include='*.qml' | xargs -r -n1 basename | sed 's/\.qml$//' | tr '\n' ' '
}

found() {
  (cd "$1" && find . \( -name '*.qml' -o -name '*.js' \) -print0 | sort -z \
    | xargs -0 awk -v images="$(images .)" -f "$BATS_TEST_DIRNAME/picture-paths.awk" | sed 's#^\./##')
}

# Each Pictures.safe(...) or Pictures.waiting(...) call under <dir> but in
# Commons/, outside a // comment, that asks for neither a room nor a
# thumbnail: "<file>:<line>", a line each.
roomless() {
  python3 -I - "$1" <<'PY'
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
for path in sorted(root.rglob("*")):
    if path.suffix not in (".qml", ".js") or "Commons" in path.relative_to(root).parts:
        continue
    text = path.read_text()
    for call in re.finditer(r"Pictures\.(safe|waiting)\s*\(", text):
        if "//" in text[text.rfind("\n", 0, call.start()) + 1:call.start()]:
            continue
        depth, at = 1, call.end()
        while at < len(text) and depth:
            depth += {"(": 1, ")": -1}.get(text[at], 0)
            at += 1
        if not re.search(r"\b(room|thumb)\s*:", text[call.end():at]):
            print(f"{path.relative_to(root)}:{text.count(chr(10), 0, call.start()) + 1}")
PY
}

@test "every picture another program names is asked for the room it is shown in" {
  run roomless "$shell"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "the room check finds the cover, the tray icon and the clipboard's picture as they were" {
  setup_scratch
  # Found: 3 (the media widget's cover, src/shell/plugins/services/media/
  # BarWidget.qml before its room), 4 and 5 (TrayGlyph.qml's, over lines),
  # 7 (Clipboard.qml's pane). Not: 8 to 11 (a room or a thumbnail, over
  # lines too), 12 (a comment), Commons/.
  cat >"$SCRATCH/Widget.qml" <<'Q'
Item {
  Image {
    source: Pictures.safe(widget.player?.trackArtUrl, widget.player?.uniqueId, { web: true })
    visible: !Pictures.waiting(glyph.url,
      "") && Pictures.safe(f(glyph.url))
  }
  Image { source: pane.entry ? Pictures.safe(pane.entry.picture) : "" }
  Image { source: Pictures.safe(art, track, { web: true, room: 64 }) }
  Image { source: Pictures.safe(path, "", { thumb: Math.min(4096, height) }) }
  Image { source: Pictures.safe(path, "",
    { room: f(width) }) }
  // Pictures.safe(source) gives a copy.
}
Q
  mkdir "$SCRATCH/Commons"
  printf 'Item { Image { source: Pictures.safe(b) } }\n' >"$SCRATCH/Commons/Own.qml"
  run roomless "$SCRATCH"
  [ "$status" -eq 0 ]
  [ "$(tr '\n' ' ' <<<"$output")" = "Widget.qml:3 Widget.qml:4 Widget.qml:5 Widget.qml:7 " ]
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
  [ "$output" = "media/BarWidget.qml:15: the source of this Image says not where its picture comes from: one another program names goes through Pictures.safe() (Commons/Pictures.qml), and that alone, else say why it may be loaded as it is in a \`// picture-paths: <why>\` comment above" ]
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
  # (Cover.qml, used), 11 (Pictures.safe, but not alone, over lines), 15
  # (an AnimatedImage, carried over lines), 18 (a BorderImage), 24 (said
  # above, but with no reason), 27 and Lib.js's 6 (Quickshell.iconPath), 30
  # and 31 (Pictures.safe, but not alone), 34 (a PropertyChanges), 36 (a
  # grouped one), 37 (an AnimatedSprite), 38 (set by its name), Lib.js's 9,
  # 14, 15 and 16 (an icon's URL built from a name). Not: 7 (sourceSize), 22
  # (said in the comment above, which starts with the word), 26 (a source of
  # a type that is not a picture), 28 (Pictures.safe alone, over lines), 32
  # (and a property after it), Lib.js's 3 (said) and 12 (a URL read, one
  # with no name in it), the strings and the comment.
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
  Image { source: Pictures.safe(b,
    c, { web: true }) }
  Image { source: Pictures.safe(b) || c }
  Image { source: Pictures.safe(b) + c }
  Image { source: Pictures.safe(b); width: 2 }
  states: State {
    PropertyChanges { target: cover; source: raw }
  }
  Button { icon.source: raw }
  AnimatedSprite { source: raw }
  Binding { target: cover; property: "source"; value: raw }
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
const joined = `image://icon/` + name
const concat = "image://icon/".concat(name)
Q
  run found "$SCRATCH"
  [ "$status" -eq 0 ]
  local lines
  lines=$(cut -d: -f1,2 <<<"$output" | tr '\n' ' ')
  [ "$lines" = "Lib.js:6 Lib.js:9 Lib.js:14 Lib.js:15 Lib.js:16 View.qml:4 View.qml:6 View.qml:9 View.qml:11 View.qml:15 View.qml:18 View.qml:24 View.qml:27 View.qml:30 View.qml:31 View.qml:34 View.qml:36 View.qml:37 View.qml:38 " ]
}

@test "the check reads a source on where the next line goes on with an operator, and one a script sets" {
  setup_scratch
  # Found: 3 (|| raw on the next line), 11 (? raw on the line after a blank
  # one), 16 (an Image's, set from a script), 19 (its own), 24 (a string,
  # not none), and Last.qml's 2 (the last line of a file). Not: 7 (the
  # next line another property), 17 ("" sets none), 18 (a binding of
  # Pictures.safe alone), 20 (a variable), 21 (a comparison), 23 (said
  # above), 25 (a function's argument).
  cat >"$SCRATCH/Script.qml" <<'Q'
Item {
  Image {
    source: Pictures.safe(b)
      || raw
  }
  Image {
    source: Pictures.safe(b)
    width: 2
  }
  Image {
    source: Pictures.safe(b)

      ? raw : ""
  }
  function show() {
    cover.source = raw
    cover.source = ""
    cover.source = Qt.binding(() => Pictures.safe(b))
    source = raw
    const source = raw
    if (cover.source == raw) return
    // picture-paths: the shell's own
    cover.source = Qt.resolvedUrl("a.png")
    cover.source = "a.png"
    list.forEach(source => show(source))
  }
}
Q
  printf 'Item {\n  Image { source: raw } }' >"$SCRATCH/Last.qml"
  run found "$SCRATCH"
  [ "$status" -eq 0 ]
  local lines
  lines=$(cut -d: -f1,2 <<<"$output" | tr '\n' ' ')
  [ "$lines" = "Last.qml:2 Script.qml:3 Script.qml:11 Script.qml:16 Script.qml:19 Script.qml:24 " ]
}

@test "a source a script sets is a binding of Pictures.safe, as one set once is never copied" {
  setup_scratch
  # Pictures lets go of a picture no binding asks for at each run, so
  # Pictures.safe()'s answer set once from a script is never copied. Found:
  # 3 and 4 (Pictures.safe set alone), 5 (a binding of a raw source), 6 (of
  # Pictures.safe or a raw one), 10 (a binding over two lines: a script's
  # source is read on its line alone). Not: 7, 8 and 9 (a binding of
  # Pictures.safe alone, an arrow's or a function's).
  cat >"$SCRATCH/Bound.qml" <<'Q'
Item {
  function show() {
    cover.source = Pictures.safe(b)
    source = Pictures.safe(b, v, { thumb: 64 });
    cover.source = Qt.binding(() => raw)
    cover.source = Qt.binding(() => Pictures.safe(b) || raw)
    cover.source = Qt.binding(() => Pictures.safe(b, v, { thumb: 64 }))
    cover.source = Qt.binding(() => { return Pictures.safe(b) });
    cover.source = Qt.binding(function () { return Pictures.safe(b) })
    cover.source = Qt.binding(() =>
      Pictures.safe(b))
  }
}
Q
  run found "$SCRATCH"
  [ "$status" -eq 0 ]
  local lines
  lines=$(cut -d: -f1,2 <<<"$output" | tr '\n' ' ')
  [ "$lines" = "Bound.qml:3 Bound.qml:4 Bound.qml:5 Bound.qml:6 Bound.qml:10 " ]
}

@test "the check reads a source added to, a { on a line after its type's name, and a comment between them" {
  setup_scratch
  # Found: 4 (an Image's, its { on the next line), 7 (a comment before its
  # {), 12 and 13 (a source added to), Root.qml's 3 (a file's root, its {
  # on the next line) and User.qml's 1 (that file's type). Not: 10 (in a
  # comment over lines), 14 ("" with a comment after it), 15
  # (comparisons), 20 (Pictures.safe alone, a comment over lines after it;
  # its { after a blank line).
  cat >"$SCRATCH/Next.qml" <<'Q'
Item {
  Image
  {
    source: raw
  }
  Image /* a cover */ {
    source: raw
  }
  /* A comment
     over lines: Image { source: raw } */
  function show() {
    cover.source += raw
    source ||= raw
    cover.source = "" /* none */
    if (cover.source >= 2 || cover.source <= 1) return
  }
  ClippingImage

  {
    source: Pictures.safe(b) /* safe
      over lines */
  }
}
Q
  printf 'ClippingImage\n{\n  source: raw\n}\n' >"$SCRATCH/Root.qml"
  printf 'Root { source: raw }\n' >"$SCRATCH/User.qml"
  run found "$SCRATCH"
  [ "$status" -eq 0 ]
  local lines
  lines=$(cut -d: -f1,2 <<<"$output" | tr '\n' ' ')
  [ "$lines" = "Next.qml:4 Next.qml:7 Next.qml:12 Next.qml:13 Root.qml:3 User.qml:1 " ]
}
