import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Appearance's backgrounds: the theme's own and, when asked for, all of
// Nova's; then the user's pictures (Pictures › Wallpapers), which Add
// Pictures… copies more into. Commons.Backgrounds keeps the list, so that the
// tiles are there as the page opens.
Column {
  id: root

  // The state's appearance.
  property var info: ({})
  property var run: null

  property bool all: false
  readonly property var rows: Commons.Backgrounds.rows
  readonly property var themes: (info.themes || []).map(theme => theme.name)
  // The wordmark, which is for no theme, then the wallpapers drawn for the
  // one in use, and another theme's while that is the background.
  readonly property var ours: rows.filter(one => one.nova
    && (themes.indexOf(drawnFor(one)) < 0 || drawnFor(one) === info.theme || (!all && one.file === info.background)))
  readonly property var novas: themes.reduce((list, name) => list.concat(rows.filter(one => one.nova && drawnFor(one) === name)), [])
  readonly property var yours: rows.filter(one => !one.nova)
  // How many of them show: each tile holds its picture, a MB of it, and a
  // folder may have thousands.
  property int most: 24

  spacing: Style.spacing.huge

  // Nova's are named <theme>.jpg, <theme>+folds.jpg and so on.
  function drawnFor(one) {
    return fileName(one).replace(/\.[^.]*$/, "").split("+")[0]
  }

  function fileName(one) {
    return String(one.path).split("/").pop()
  }

  // Each time the state is read: an answer the same as the last changes
  // nothing.
  onInfoChanged: Commons.Backgrounds.read()

  Process {
    id: picking
    command: ["nova-file-picker", "--title", "Add Pictures", "--accept", "Add", "--multiple", "--images", "--pictures"]
    stdout: StdioCollector { id: chosen }
    stderr: StdioCollector { id: wrong }
    onExited: code => {
      const files = chosen.text.split("\n").filter(Boolean)
      if (code === 0 && files.length) root.run(["nova-theme", "bg", "add", "--set", "--"].concat(files), null)
      else if (code > 1) refused.text = Util.failureText(wrong.text, "Could not open the file picker.")
    }
  }

  // A picture's tile, from the thumbnail nova-theme made of it; one without
  // says its name, as the shell never decodes the picture itself.
  component Picture: Tile {
    id: tile
    required property var modelData
    readonly property string thumbnail: modelData.tile === modelData.path ? "" : modelData.tile
    objectName: "picture"
    name: root.fileName(modelData)
    chosen: modelData.file === root.info.background
    onPicked: root.run(["nova-theme", "bg", "set", modelData.path], { background: modelData.file })

    Rectangle {
      anchors.fill: parent
      color: Qt.alpha(Commons.Color.foreground, 0.06)
      Text {
        anchors { fill: parent; margins: Style.space(8) }
        visible: tile.thumbnail === ""
        text: tile.name
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        wrapMode: Text.WrapAnywhere
        elide: Text.ElideRight
        textFormat: Text.PlainText
      }
    }
    Image {
      anchors.fill: parent
      // picture-paths: nova-theme's own thumbnail (Commons/Backgrounds.qml)
      source: tile.thumbnail === "" ? "" : Util.fileUrl(tile.thumbnail)
      sourceSize: Qt.size(width * 2, height * 2)
      fillMode: Image.PreserveAspectCrop
      asynchronous: Util.loadsAsync(source)
      mipmap: true
    }
  }

  Section {
    title: "BACKGROUND"
    Tiles {
      objectName: "ours"
      across: 4
      Repeater { model: root.ours; delegate: Picture {} }
    }
    Failure { id: refused }
    footer: Row {
      anchors.right: parent.right
      spacing: Style.space(8)
      Button {
        visible: root.novas.length > 0
        text: root.all ? "Show Fewer" : "Show All of Nova's"
        bordered: true
        tabStop: true
        onClicked: root.all = !root.all
      }
      Button {
        objectName: "add"
        text: picking.running ? "Adding…" : "Add Pictures…"
        bordered: true
        tabStop: true
        enabled: !picking.running
        onClicked: {
          refused.text = ""
          picking.running = true
        }
      }
    }
  }

  Section {
    title: "ALL OF NOVA'S"
    visible: root.all
    Tiles {
      objectName: "novas"
      Repeater { model: root.all ? root.novas : []; delegate: Picture {} }
    }
  }

  Section {
    title: "YOUR PICTURES"
    visible: root.yours.length > 0
    Tiles {
      objectName: "yours"
      Repeater { model: root.yours.slice(0, root.most); delegate: Picture {} }
    }
    footer: Button {
      anchors.right: parent.right
      visible: root.yours.length > root.most
      text: "Show More"
      bordered: true
      tabStop: true
      onClicked: root.most *= 2
    }
  }
}
