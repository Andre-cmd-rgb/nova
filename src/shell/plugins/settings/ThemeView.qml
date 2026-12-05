import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The theme and the background, on Settings' Appearance page and the
// welcome's: a tile for each theme in its own colours, the adaptive theme's
// mode while one is in use, and a tile for each background, its thumbnail:
// Nova's wallpapers (the one drawn for the theme first), then the user's
// (Pictures › Wallpapers, and the folders of Nova before), and Add…, which
// copies pictures in from the file picker. The same list, and the same
// thumbnails, as the background picker (`nova-theme bg list --thumbnails`),
// read again as the theme, the background or their number changes.
Column {
  id: root
  spacing: Style.space(22)

  // The state's appearance.
  property var appearance: ({})
  // Whether the background's tiles are there: the welcome leaves them out
  // while there is no other background to change to.
  property bool background: true
  // A nova-theme command, which the window runs and then reads the state.
  // <changes>: what it sets, by its path in what this view was given, which
  // Settings shows at once (SettingsState); null for none.
  signal command(var argv, var changes)
  // What went wrong outside those commands, to say as Settings says theirs.
  signal failed(string message)

  // The backgrounds offered: {path, thumbnail, nova, file}.
  property var backgrounds: []
  readonly property var novas: backgrounds.filter(b => b.nova)
  readonly property var yours: backgrounds.filter(b => !b.nova)
  // A background's tile is a theme's size.
  readonly property real tileWidth: Style.space(118)
  readonly property real tileHeight: Style.space(70)

  function readBackgrounds() {
    if (!root.background) return
    if (listing.running) listing.again = true
    else listing.running = true
  }

  function takeBackgrounds(text) {
    var rows = []
    String(text || "").split("\n").forEach(function (line) {
      var parts = line.split("\t")
      if (parts.length < 4 || !parts[0]) return
      rows.push({ path: parts[0], thumbnail: parts[1], nova: parts[2] === "nova", file: parts[3] })
    })
    backgrounds = rows
  }

  onBackgroundChanged: readBackgrounds()
  Component.onCompleted: readBackgrounds()
  onAppearanceChanged: {
    var key = [appearance.theme, appearance.background, appearance.backgrounds].join("\n")
    if (key === listing.readFor) return
    listing.readFor = key
    readBackgrounds()
  }

  // Add…'s file picker, outside the window's commands, which run one at a
  // time: the pictures chosen are then added as one of them, the first set.
  Process {
    id: picking
    command: ["nova-file-picker", "--title", "Add Pictures", "--accept", "Add", "--multiple", "--images", "--pictures"]
    stdout: StdioCollector { id: picked }
    stderr: StdioCollector { id: pickErrors }
    onExited: function (code) {
      const chosen = String(picked.text).split("\n").filter(line => line !== "")
      if (code === 0 && chosen.length > 0) root.command(["nova-theme", "bg", "add", "--set", "--"].concat(chosen), null)
      else if (code !== 0 && code !== 1) root.failed(Util.failureText(pickErrors.text, "Could not open the file picker."))
    }
  }

  Process {
    id: listing
    property bool again: false
    property string readFor: ""
    command: ["nova-theme", "bg", "list", "--thumbnails"]
    stdout: StdioCollector {
      onStreamFinished: root.takeBackgrounds(text)
    }
    onExited: if (again) { again = false; running = true }
  }

  // A background's tile: its thumbnail, outlined in the accent while it is
  // the one in use. One with no thumbnail (nova-theme could not make one,
  // and sends none) shows its name: the picture is never decoded in the
  // shell, whatever a Pictures app put in Wallpapers.
  component BackgroundTile: Rectangle {
    id: tile
    required property var modelData
    readonly property bool current: root.appearance.background === modelData.file
    readonly property bool shown: modelData.thumbnail !== "" && modelData.thumbnail !== modelData.path
    // The background this tile is, unless it is already.
    function choose() {
      if (!current) root.command(["nova-theme", "bg", "set", modelData.path], { background: modelData.file })
    }
    objectName: "background-tile"
    width: root.tileWidth
    height: root.tileHeight
    radius: Style.cornerRadius
    color: Qt.alpha(Commons.Color.foreground, 0.06)
    clip: true

    Image {
      anchors.fill: parent
      visible: tile.shown
      // picture-paths: nova-theme's thumbnail, which it made in its own
      // cache through nova-sandboxed (`nova-theme bg list --thumbnails`,
      // run here, never another program's rows)
      source: tile.shown ? Util.fileUrl(tile.modelData.thumbnail) : ""
      sourceSize: Qt.size(Math.round(tile.width * 2), Math.round(tile.height * 2))
      fillMode: Image.PreserveAspectCrop
      asynchronous: Util.loadsAsync(source)
      smooth: true
      mipmap: true
    }
    Text {
      anchors.fill: parent
      anchors.margins: Style.space(8)
      visible: !tile.shown
      text: String(tile.modelData.path).split("/").pop()
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      wrapMode: Text.WrapAnywhere
      elide: Text.ElideRight
      textFormat: Text.PlainText
    }
    Rectangle {
      objectName: "outline"
      anchors.fill: parent
      radius: parent.radius
      color: "transparent"
      border.width: tile.current ? Style.chosenBorderWidth : 1
      border.color: tile.current ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, pointer.hovered ? 0.4 : 0.15)
    }
    HoverHandler {
      id: pointer
      cursorShape: Qt.PointingHandCursor
    }
    TapHandler { onTapped: tile.choose() }
  }

  Section {
    title: "THEME"
    Flow {
      width: parent.width
      spacing: Style.space(10)
      Repeater {
        model: root.appearance.themes || []
        delegate: Rectangle {
          id: swatch
          required property var modelData
          readonly property bool current: root.appearance.theme === modelData.name
          width: root.tileWidth
          height: root.tileHeight
          radius: Style.cornerRadius
          color: modelData.background || Commons.Color.background
          border.width: current ? Style.chosenBorderWidth : 1
          border.color: current ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.15)

          Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.margins: Style.space(10)
            width: Style.space(26)
            height: Style.space(6)
            radius: height / 2
            color: swatch.modelData.accent || Commons.Color.accent
          }
          Text {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: Style.space(10)
            text: swatch.modelData.name.replace(/-/g, " ")
            color: swatch.modelData.foreground || Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            // Two words that do not fit on one line ("catppuccin latte")
            // take two, which the tile has room for.
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            textFormat: Text.PlainText
          }
          TapHandler { onTapped: if (!swatch.current) root.command(["nova-theme", "set", swatch.modelData.name], { theme: swatch.modelData.name }) }
        }
      }
    }
  }

  // The swatches stand bare, as a choice of buttons does; the adaptive
  // theme's mode is a row of a group under them.
  Section {
    visible: (root.appearance.adaptive || "") !== ""
    Line {
      label: "Adaptive theme"
      ButtonGroup {
        options: [{ value: "auto", label: "Auto" }, { value: "dark", label: "Dark" }, { value: "light", label: "Light" }]
        value: root.appearance.adaptive || "auto"
        onChanged: function (value) { root.command(["nova-theme", "adaptive", value], { adaptive: value }) }
      }
    }
  }

  Section {
    title: "BACKGROUND"
    visible: root.background
    Flow {
      width: parent.width
      spacing: Style.space(10)
      Repeater {
        model: root.novas
        delegate: BackgroundTile {}
      }
    }
    Caption {
      objectName: "yours"
      width: parent.width
      topPadding: Style.space(6)
      text: "Your pictures"
    }
    Flow {
      width: parent.width
      spacing: Style.space(10)
      Repeater {
        model: root.yours
        delegate: BackgroundTile {}
      }
      // Add…: pictures from the file picker, copied into Pictures ›
      // Wallpapers; the first becomes the background.
      Button {
        objectName: "add"
        width: root.tileWidth
        height: root.tileHeight
        text: picking.running ? "Adding…" : "Add…"
        bordered: true
        enabled: !picking.running
        onClicked: picking.running = true
      }
    }
  }
}
