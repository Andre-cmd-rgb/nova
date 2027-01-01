import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The theme and the background, on Settings' Appearance page and the
// welcome's, in even grids as wide as the page's text column, with as many
// columns at any width (the tiles smaller on a narrower page): a tile for each
// theme in its own colours, the adaptive theme's mode while one is in use,
// and a tile for each background, its tile. BACKGROUND shows the current
// theme's own backgrounds large (the wordmark, then Nova's three wallpapers
// drawn for it); NOVA shows all of Nova's wallpapers, each theme's three
// together in the order of the themes, which stays the same whichever theme
// is in use; YOUR PICTURES shows the user's (Pictures › Wallpapers, and the
// folders of Nova before), with Add Pictures… under them, which copies
// pictures in from the file picker. The theme and the background in use have
// a ring in the accent a little way out. The background picker's list, with
// a 640x360 tile made from each thumbnail (`nova-theme bg list
// --thumbnails`), kept by Commons/Backgrounds.qml, so that the tiles are
// there as the page is made, and read again then and as the theme, the
// background or their number changes.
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
  // What went wrong outside those commands, said under <pictures>, or as the
  // welcome says it.
  signal failed(string message)
  property alias pictures: pictures

  // The backgrounds offered: {path, thumbnail, tile, nova, file}.
  readonly property var backgrounds: root.background ? Commons.Backgrounds.rows : []
  readonly property var novas: backgrounds.filter(b => b.nova)
  readonly property var yours: backgrounds.filter(b => !b.nova)
  readonly property var themeNames: (appearance.themes || []).map(t => t.name)
  // The current theme's own backgrounds: the ones named for no theme (the
  // wordmark), then Nova's wallpapers drawn for it.
  readonly property var forTheme: novas.filter(b => themeNames.indexOf(themeOf(b)) < 0)
    .concat(novas.filter(b => themeOf(b) === appearance.theme))
  // All of Nova's wallpapers drawn for a theme, each theme's together, in the
  // order of the themes: the same whichever theme is in use.
  readonly property var designs: {
    var list = []
    themeNames.forEach(name => { list = list.concat(novas.filter(b => themeOf(b) === name)) })
    return list
  }

  // The theme a wallpaper of Nova's is drawn for, from its name: <theme>,
  // <theme>+wave or <theme>+depth, as nova-theme lists them.
  function themeOf(b) {
    return String(b.path).split("/").pop().replace(/\.[^.]*$/, "").split("+")[0]
  }

  // The appearance the backgrounds were last asked for by.
  property string readFor: ""

  function readBackgrounds() {
    if (root.background) Commons.Backgrounds.read()
  }

  onBackgroundChanged: readBackgrounds()
  Component.onCompleted: readBackgrounds()
  onAppearanceChanged: {
    var key = [appearance.theme, appearance.background, appearance.backgrounds].join("\n")
    if (key === root.readFor) return
    root.readFor = key
    readBackgrounds()
  }

  // The file picker of Add Pictures…, outside the window's commands, which
  // run one at a time: the pictures chosen are then added as one of them,
  // the first set.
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

  // A background's tile in a grid: its tile's thumbnail, with a hairline
  // round it and the accent's ring a little way out while it is the one in
  // use. One with no thumbnail (nova-theme could not make one, and sends
  // none) shows its name: the picture is never decoded in the shell,
  // whatever a Pictures app put in Wallpapers.
  component BackgroundTile: Rectangle {
    id: tile
    required property var modelData
    readonly property bool current: root.appearance.background === modelData.file
    readonly property bool shown: modelData.tile !== "" && modelData.tile !== modelData.path
    // The background this tile is, unless it is already.
    function choose() {
      if (!current) root.command(["nova-theme", "bg", "set", modelData.path], { background: modelData.file })
    }
    objectName: "background-tile"
    width: parent ? parent.cellWidth : 0
    height: parent ? parent.cellHeight : 0
    radius: Style.cornerRadius
    color: Qt.alpha(Commons.Color.foreground, 0.06)

    Image {
      anchors.fill: parent
      visible: tile.shown
      // picture-paths: nova-theme's thumbnail for a tile, 640x360, which it
      // made in its own state folder through nova-sandboxed (`nova-theme bg
      // list --thumbnails`, run by Commons/Backgrounds.qml, never another
      // program's rows)
      source: tile.shown ? Util.fileUrl(tile.modelData.tile) : ""
      // Twice the tile's size, which a 2x screen doubles again. The 640x360
      // thumbnail covers a tile up to 288x180 on a 1x screen and 144x90 on a
      // 2x one; a larger tile is drawn up from it. On a 2x screen with type a
      // sixth larger (14 px), BACKGROUND's tiles are larger as Settings opens
      // on a laptop; the six-across grids' only in a window made wider.
      sourceSize: Qt.size(Math.round(tile.width * 2), Math.round(tile.height * 2))
      fillMode: Image.PreserveAspectCrop
      asynchronous: Util.loadsAsync(source)
      smooth: true
      mipmap: true
      clip: true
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
      clip: true
    }
    // The picture's corners, rounded as the tile's: what is outside the
    // radius painted in the page's ground (a ring as wide as the corner,
    // from the tile's edge out, cut at the tile's edge), so that no layer is
    // needed to cut it.
    Item {
      anchors.fill: parent
      visible: tile.radius > 0
      clip: true
      Rectangle {
        objectName: "corners"
        anchors.fill: parent
        anchors.margins: -border.width
        radius: tile.radius + border.width
        color: "transparent"
        border.width: Math.ceil(tile.radius)
        border.color: Commons.Color.background
      }
    }
    Rectangle {
      objectName: "outline"
      anchors.fill: parent
      radius: parent.radius
      color: "transparent"
      border.width: 1
      border.color: Qt.alpha(Commons.Color.foreground, pointer.hovered ? 0.4 : 0.15)
    }
    Ring { visible: tile.current }
    HoverHandler {
      id: pointer
      cursorShape: Qt.PointingHandCursor
    }
    TapHandler { onTapped: tile.choose() }
  }

  // The mark of the theme or the background in use: the accent's ring a
  // little way out from its tile.
  component Ring: Rectangle {
    readonly property real gap: Style.space(3)
    objectName: "ring"
    anchors.fill: parent
    anchors.margins: -(gap + border.width)
    radius: Style.cornerRadius > 0 ? Style.cornerRadius + gap + border.width : 0
    color: "transparent"
    border.width: Style.chosenBorderWidth
    border.color: Commons.Color.accent
  }

  // An even grid across the width it is given, its edges those of the
  // column it stands in: <across> columns, every tile as wide, 16:10, as
  // small as the width makes them, so that the page looks the same at any
  // width, Settings' on a laptop and the welcome's as on a large monitor.
  // Below six tiles <least> wide and their gaps, narrower than the
  // welcome's page (Settings made smaller by hand), every grid has half its
  // columns. Six and three divide the twelve themes and the 36 wallpapers of
  // Nova's drawn for them, so their rows are always full.
  component Tiles: Grid {
    property int across: 6
    readonly property real least: Style.space(64)
    readonly property real gap: Style.space(12)
    readonly property int count: 6 * least + 5 * gap <= width ? across : Math.ceil(across / 2)
    readonly property int cellWidth: Math.max(1, Math.floor((width - (count - 1) * gap) / count))
    readonly property int cellHeight: Math.round(cellWidth * 10 / 16)
    width: parent ? parent.width : 0
    columns: count
    rowSpacing: gap
    // What is left of the width over the columns goes into their gaps.
    columnSpacing: count > 1 ? Math.floor((width - count * cellWidth) / (count - 1)) : 0
  }

  // A theme's tile in its grid: its background, a bar of its accent and its
  // name, in its own colours. The bar, the name and their margins are as
  // large as on a tile 100 wide, where the longest names fit, and smaller in
  // proportion on a smaller tile.
  component ThemeSwatch: Rectangle {
    id: swatch
    required property var modelData
    readonly property bool current: root.appearance.theme === modelData.name
    readonly property real fit: Math.min(1, width / Style.space(100))
    objectName: "theme-tile"
    width: parent ? parent.cellWidth : 0
    height: parent ? parent.cellHeight : 0
    radius: Style.cornerRadius
    color: modelData.background || Commons.Color.background
    border.width: 1
    border.color: Qt.alpha(Commons.Color.foreground, 0.15)
    Ring { visible: swatch.current }

    Rectangle {
      objectName: "accent"
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.margins: Style.space(10) * swatch.fit
      width: Style.space(26) * swatch.fit
      height: Style.space(6) * swatch.fit
      radius: height / 2
      color: swatch.modelData.accent || Commons.Color.accent
    }
    Text {
      objectName: "name"
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      anchors.margins: Style.space(10) * swatch.fit
      text: swatch.modelData.name.replace(/-/g, " ")
      color: swatch.modelData.foreground || Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Math.max(1, Math.round(Style.font.bodySmall * swatch.fit))
      // Two words that do not fit on one line ("catppuccin latte")
      // take two, which the tile has room for.
      wrapMode: Text.Wrap
      maximumLineCount: 2
      elide: Text.ElideRight
      textFormat: Text.PlainText
    }
    TapHandler { onTapped: if (!swatch.current) root.command(["nova-theme", "set", swatch.modelData.name], { theme: swatch.modelData.name }) }
  }

  Section {
    title: "THEME"
    Tiles {
      objectName: "themes"
      Repeater {
        model: root.appearance.themes || []
        delegate: ThemeSwatch {}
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

  // The current theme's own backgrounds, large: the ones it changes with it.
  Section {
    title: "BACKGROUND"
    visible: root.background
    Tiles {
      objectName: "theme-backgrounds"
      across: 4
      Repeater {
        model: root.forTheme
        delegate: BackgroundTile {}
      }
    }
  }

  // All of Nova's wallpapers, whole themes to a row, in an order a change of
  // theme leaves as it is.
  Section {
    title: "NOVA"
    visible: root.background
    Tiles {
      objectName: "nova-backgrounds"
      Repeater {
        model: root.designs
        delegate: BackgroundTile {}
      }
    }
  }

  // The user's pictures, and Add Pictures…, which copies more in, under
  // them as Settings' other lists have their Add buttons.
  Section {
    id: pictures
    title: "YOUR PICTURES"
    visible: root.background
    Tiles {
      objectName: "your-backgrounds"
      Repeater {
        model: root.yours
        delegate: BackgroundTile {}
      }
    }
    // Pictures from the file picker, copied into Pictures › Wallpapers; the
    // first becomes the background.
    footer: Button {
      objectName: "add"
      anchors.right: parent.right
      text: picking.running ? "Adding…" : "Add Pictures…"
      bordered: true
      enabled: !picking.running
      tabStop: true
      onClicked: {
        pictures.failure = ""
        picking.running = true
      }
    }
  }
}
