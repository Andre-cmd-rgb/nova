import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "ImagePickerModel.js" as Model

// The picture picker: nova-theme's backgrounds or themes side by side as
// slanted slices (Slice.qml), the chosen one open in the middle and, on a
// card under it, its name and what can be done. A request comes through the
// shell's image-picker IPC target or a summon; the choice is written to its
// answer file, then its done file is made, which is what the one asking
// waits for. One dismissed or replaced gets its done file alone.
Item {
  id: selector

  // The shell, as it hands itself to an overlay (services/Panels.qml).
  property var shell: null

  // ---------------------------------------------------------------- the request

  property string startOn: ""
  property string answerFile: ""
  property string doneFile: ""
  property bool waiting: false
  // One more at each request: what comes for an older one is let go.
  property int serial: 0

  property bool opened: false
  // Out of sight while the file picker asks for a folder.
  property bool away: false

  property var images: []
  property int chosen: 0
  property string query: ""
  readonly property var positions: Model.positions(images, query)
  // Those the filter keeps, and of them the ones near the middle, which
  // alone have a slice: a folder may hold thousands.
  readonly property var kept: images.map((image, index) => index).filter(index => positions[index] >= 0)
  readonly property int middle: Math.round(at)
  readonly property var around: kept.slice(Math.max(0, middle - beside - 8), middle + beside + 9)
  // The chosen picture, null when the filter keeps none.
  readonly property var picture: positions[chosen] >= 0 ? images[chosen] : null
  readonly property bool backgrounds: Model.areBackgrounds(images)

  // The place the carousel stands at: it glides from picture to picture, and
  // jumps where the way is long.
  property real at: Math.max(0, positions[chosen] ?? 0)
  property bool gliding: false
  Behavior on at {
    enabled: selector.gliding
    NumberAnimation { duration: Style.motion.pop; easing.type: Easing.OutCubic }
  }

  // The picker stays loaded, so that it opens at once; its pictures, some 5
  // MB each, go two minutes after it shuts.
  Timer {
    interval: 120000
    running: !selector.opened && selector.images.length > 0
    onTriggered: selector.images = []
  }

  // The shell's summon and hide; open() takes the request as JSON.
  function open(payload) {
    let request = {}
    try {
      request = JSON.parse(payload || "{}") || {}
    } catch (e) {
      console.warn("image picker: " + e)
    }
    rowsFile.path = request.rowsFile || ""
    const rows = request.rowsFile ? rowsFile.text() : request.imageRows
    rowsFile.path = ""
    start(request.imageDirs, rows, request.selectedImage, request.selectionFile, request.doneFile)
  }

  FileView {
    id: rowsFile
    preload: false
    blockLoading: true
  }

  function close() {
    cancel()
  }

  // The pictures of <rows> (ImagePickerModel.js), then those in <dirs>, a
  // folder a line, and for backgrounds in the folders a person added.
  function start(dirs, rows, startOnImage, answer, done) {
    if (waiting && doneFile !== done) release(doneFile)
    serial++
    startOn = startOnImage || ""
    answerFile = answer || ""
    doneFile = done || ""
    waiting = doneFile !== ""
    query = ""
    note = ""
    scope = "all"
    away = false
    screen = focusedScreen()
    themeColors.reload()
    gliding = false
    images = Model.parse(rows)
    chosen = Model.indexOf(images, startOn)
    opened = images.length > 0
    takeKeys()
    const folders = String(dirs || "").split("\n").filter(Boolean)
    awaited = 0
    for (const folder of folders) list(["list", folder])
    if (folders.length > 0 || backgrounds) list(["added"], names => {
      for (const name of names.split("\n").filter(Boolean)) list(["added", name])
    })
  }

  // Each folder is listed by itself: one on a drive that hangs holds up no
  // other. How many are still to answer.
  property int awaited: 0
  function list(words, then) {
    awaited++
    run(words, text => {
      awaited--
      if (then) then(text)
      take(then ? "" : text)
    })
  }

  function focusedScreen() {
    const monitor = Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") ? Hyprland.focusedMonitor : null
    return Quickshell.screens.find(screen => monitor && screen.name === monitor.name) || Quickshell.screens[0] || null
  }

  // What the folders hold. Nothing to show at all is no picker: its scrim
  // would hold the keyboard, and the one asking would wait for good.
  function take(text) {
    const first = chosen === 0
    const more = Model.merge(images, Model.parse(text))
    if (more.length > images.length) {
      gliding = false
      images = more
      if (first) chosen = Model.indexOf(images, startOn)
    }
    if (images.length === 0 && awaited === 0) cancel()
    if (images.length === 0 || opened) return
    opened = true
    takeKeys()
  }

  function takeKeys() {
    Qt.callLater(() => carousel.forceActiveFocus())
  }

  // ---------------------------------------------------------------- the choice

  function choose(index) {
    if (!(positions[index] >= 0)) return
    gliding = Math.abs(positions[index] - at) < 2 * beside
    chosen = index
  }

  // One step goes round the end; a longer one stops there.
  function step(by) {
    if (kept.length === 0) return
    const to = positions[chosen] + by
    choose(kept[Math.abs(by) === 1 ? (to + kept.length) % kept.length : Math.max(0, Math.min(kept.length - 1, to))])
  }

  // A filter that hides the chosen picture chooses the first it keeps.
  function search(text) {
    gliding = false
    query = text
    if (!picture) chosen = Math.max(0, positions.indexOf(0))
  }

  // The picture is the answer, unless it is for this screen alone, which is
  // the background's to keep.
  function accept() {
    if (!picture) return
    if (scope === "this") {
      desktops.setOwn(screen, picture.path)
      return cancel()
    }
    if (!answerFile) return cancel()
    answering.forSerial = serial
    answering.command = ["sh", "-c", "printf '%s\\n' \"$1\" >\"$2\"; [ -z \"$3\" ] || : >\"$3\"", "answer", picture.path, answerFile, doneFile]
    drop()
    answering.running = true
  }

  function cancel() {
    if (waiting) release(doneFile)
    drop()
    shut()
  }

  // What a slow folder holds comes to nothing now.
  function shut() {
    serial++
    opened = false
  }

  function drop() {
    waiting = false
    answerFile = ""
    doneFile = ""
  }

  // A request that ends with no answer.
  function release(done) {
    Quickshell.execDetached(["sh", "-c", ": >\"$1\"", "release", done])
  }

  Process {
    id: answering
    property int forSerial: 0
    onExited: if (forSerial === selector.serial) selector.shut()
  }

  // ---------------------------------------------------------------- folders

  // What became of a folder asked for, when it is not among the pictures.
  property string note: ""

  function addFolder() {
    away = true
    note = ""
    run(["add"], (text, error) => {
      away = false
      note = error.trim().split("\n").pop()
      images = Model.merge(images, Model.parse(text))
      const added = Model.parse(text)[0]
      if (added) {
        query = ""
        choose(Model.indexOf(images, added.path))
      }
      takeKeys()
    })
  }

  function removeFolder(folder) {
    run(["remove", folder], () => {
      gliding = false
      const at = chosen
      images = images.filter(image => image.folder !== folder)
      chosen = Math.min(at, images.length - 1)
      takeKeys()
    })
  }

  // folders.sh <words>, and <then> with what it says, for this request.
  function run(words, then) {
    const script = decodeURIComponent(String(Qt.resolvedUrl("folders.sh")).replace(/^file:\/\//, ""))
    folders.createObject(selector, { command: [script].concat(words), then, forSerial: serial, running: true })
  }

  Component {
    id: folders

    Process {
      id: asking
      property var then: null
      property int forSerial: 0
      stdout: StdioCollector {}
      stderr: StdioCollector {}
      onRunningChanged: {
        if (running) return
        if (forSerial === selector.serial) then(stdout.text, stderr.text)
        asking.destroy()
      }
    }
  }

  // ---------------------------------------------------------------- screens

  // The screen the picker is on, and which ones the choice is for, "all" or
  // "this" (plugins/background).
  property var screen: null
  property string scope: "all"
  readonly property var desktops: shell ? shell.serviceFor("nova.background") : null
  readonly property bool perScreen: backgrounds && Quickshell.screens.length > 1 && !!desktops

  // ---------------------------------------------------------------- the colours

  // The adaptive theme takes its colours from the background. While it is
  // the one in use, the card shows what the chosen picture would give:
  // `nova-theme palette`, asked once the carousel rests, kept by picture.
  property string adaptive: ""
  property var given: ({})
  readonly property var swatch: picture ? given[picture.path] || null : null

  onPictureChanged: resting.restart()

  Timer {
    id: resting
    interval: 150
    onTriggered: selector.askColors()
  }

  function askColors() {
    if (!opened || !adaptive || !backgrounds || !picture || given[picture.path] !== undefined || palette.running) return
    palette.path = picture.path
    palette.command = ["nova-theme", "palette", picture.path].concat(adaptive === "auto" ? [] : [adaptive])
    palette.running = true
  }

  Process {
    id: palette
    property string path: ""
    stdout: StdioCollector {}
    onExited: {
      selector.given = Object.assign({}, selector.given, { [path]: Model.swatch(stdout.text) })
      selector.askColors()
    }
  }

  FileView {
    id: themeColors
    path: Commons.Color.themeDir + "/colors.toml"
    printErrors: false
    onLoaded: {
      adaptiveWord.reload()
      const mode = Model.adaptiveMode(text(), adaptiveWord.text())
      if (mode !== selector.adaptive) selector.given = {}
      selector.adaptive = mode
      selector.askColors()
    }
  }

  FileView {
    id: adaptiveWord
    path: Commons.Color.stateHome + "/nova/adaptive"
    blockAllReads: true
    printErrors: false
  }

  // ---------------------------------------------------------------- sizes

  readonly property color ink: Commons.Color.imagePicker.text
  readonly property color selectedBorder: Commons.Color.imagePicker.selectedBorder
  readonly property color unselectedBorder: Commons.Color.imagePicker.unselectedBorder
  readonly property size room: screen ? Qt.size(screen.width, screen.height) : Qt.size(1280, 800)
  readonly property real ratio: surface.devicePixelRatio

  // The open slice is half the screen high where a thumbnail's 864 pixels
  // stay sharp at that, and never so wide that no slice shows beside it.
  readonly property int expandedHeight: Math.round(Math.min(room.height * 0.5, Math.max(Style.space(475), 900 / ratio), room.width * 0.42))
  readonly property int expandedWidth: Math.round(expandedHeight * 1.6)
  readonly property int sliceHeight: Math.round(expandedHeight * 0.91)
  readonly property int sliceWidth: Math.round(expandedHeight * 0.23)
  readonly property int lean: Math.round(expandedHeight * 0.06)
  // From one slice to the next, which overlap, and how many show each side.
  readonly property int pitch: sliceWidth - lean
  readonly property int beside: Math.ceil((room.width - expandedWidth) / 2 / pitch)

  // ---------------------------------------------------------------- the window

  PanelWindow {
    id: surface
    contentItem { x: Style.nudge; y: Style.nudge }

    screen: selector.screen
    visible: selector.opened && !selector.away
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "nova-image-picker"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore
    // By the compositor, as its screen went.
    onClosed: selector.cancel()

    Rectangle {
      anchors.fill: parent
      color: Commons.Color.imagePicker.scrim
    }

    // A click above or below the carousel dismisses it; the wheel turns it.
    MouseArea {
      anchors.fill: parent
      property int turned: 0
      onClicked: selector.cancel()
      onWheel: wheel => {
        turned += wheel.angleDelta.y + wheel.angleDelta.x
        const steps = Math.trunc(turned / 120)
        turned -= 120 * steps
        for (let i = 0; i < Math.abs(steps); i++) selector.step(steps > 0 ? -1 : 1)
      }
    }

    // Escape clears the filter, then closes; typing is the filter, edited as
    // everywhere in the shell. Tab walks on to the card's buttons.
    Item {
      id: page
      y: card.sharp((parent.height - height) / 2)
      width: parent.width
      height: selector.expandedHeight + Style.space(20) + card.height
      Keys.onPressed: event => {
        const typed = event.text.length === 1 && event.text >= " " && event.text !== "\x7f"
          && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
          && (event.text !== " " || selector.query !== "")
        if (event.key === Qt.Key_Escape) selector.query ? selector.search("") : selector.cancel()
        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) selector.accept()
        else if (event.key === Qt.Key_Left) selector.step(-1)
        else if (event.key === Qt.Key_Right) selector.step(1)
        else if (event.key === Qt.Key_PageUp) selector.step(-Math.max(2, selector.beside))
        else if (event.key === Qt.Key_PageDown) selector.step(Math.max(2, selector.beside))
        else if (event.key === Qt.Key_Home) selector.step(-selector.images.length - 1)
        else if (event.key === Qt.Key_End) selector.step(selector.images.length + 1)
        else if (Util.editsFilter(event, selector.query)) selector.search(Util.editedFilter(event, selector.query))
        else if (typed) selector.search(selector.query + event.text)
        else return
        event.accepted = true
      }

      Item {
        id: carousel
        width: parent.width
        height: selector.expandedHeight
        focus: true
        activeFocusOnTab: true
        // What was typed since the key that opened this, which Hyprland has
        // kept (data/hypr/typing.lua), can come now.
        readonly property bool listening: activeFocus && Window.active
        onListeningChanged: if (listening && Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")) Hyprland.dispatch("nova.give_keys")
        Accessible.role: Accessible.List
        Accessible.name: selector.backgrounds ? "Wallpapers" : "Themes"

        Repeater {
          model: ScriptModel { values: selector.around }
          delegate: Slice {
            picker: selector
          }
        }
      }

      BorderSurface {
        id: card
        x: sharp((parent.width - width) / 2)
        y: sharp(parent.height - height)
        // The words beside the controls, or over them where there is no room
        // for both (large text, a small screen).
        readonly property real most: parent.width - Style.space(32)
        readonly property real inside: most - inset.left - inset.right
        readonly property bool stacked: controls.width > 0 && words.width + Style.space(28) + controls.width > inside
        readonly property bool beside: controls.width > 0 && !stacked
        width: sharp(Math.min(most, Math.max(selector.expandedWidth - 2 * selector.lean,
          (stacked ? Math.max(words.width, controls.width) : words.width + controls.width) + Style.space(60))))
        height: sharp((stacked ? words.height + Style.spacing.panelGap + controls.height : Math.max(words.height, controls.height)) + inset.top + inset.bottom)
        padding: Style.spacing.popupPadding
        radius: Style.cornerRadius
        color: Commons.Color.popups.background
        frame: Border.popupSpec(Commons.Color.popups.border, Style.surfaceBorderWidth)

        MouseArea { anchors.fill: parent }

        Column {
          id: words
          // In the middle where there is nothing beside it.
          x: card.sharp(card.beside ? card.inset.left : (card.width - width) / 2)
          y: card.sharp(card.stacked ? card.inset.top : (card.height - height) / 2)
          width: Math.min(Style.space(260), card.inside)
          spacing: Style.spacing.xxs

          Text {
            width: parent.width
            horizontalAlignment: card.beside ? Text.AlignLeft : Text.AlignHCenter
            textFormat: Text.PlainText
            text: selector.picture ? selector.picture.caption : "No results"
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            font.bold: true
            elide: Text.ElideRight
          }

          Text {
            width: parent.width
            horizontalAlignment: card.beside ? Text.AlignLeft : Text.AlignHCenter
            textFormat: Text.PlainText
            text: selector.query ? "“" + selector.query + "”" : selector.note || (selector.picture?.folder ?? "") || "Type to search"
            color: selector.query ? Commons.Color.accent : Commons.Color.quieter(Commons.Color.popups.text, Commons.Color.popups.background, 0.7)
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            elide: Text.ElideRight
          }
        }

        Row {
          id: controls
          x: card.sharp(card.stacked ? (card.width - width) / 2 : card.width - card.inset.right - width)
          y: card.sharp(card.stacked ? card.height - card.inset.bottom - height : (card.height - height) / 2)
          spacing: Style.spacing.panelGap

          // The colours the picture gives the theme, on its background, where
          // the buttons leave room for them.
          Rectangle {
            id: swatch
            anchors.verticalCenter: parent.verticalCenter
            visible: selector.backgrounds && selector.adaptive !== "" && width + controls.spacing + buttons.width <= card.inside
            width: Style.space(192)
            height: Style.spacing.controlHeight
            radius: Math.min(Style.cornerRadius, height / 2)
            opacity: selector.swatch ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Style.motion.quick } }

            // The last one stays while it fades.
            property var colors: null
            readonly property var next: selector.swatch
            onNextChanged: if (next) colors = next
            color: colors ? colors.ground : "transparent"
            border.width: Style.spacing.hairline
            border.color: Util.alpha(Commons.Color.popups.text, 0.2)

            Row {
              anchors.centerIn: parent
              spacing: Style.spacing.md

              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Aa"
                color: swatch.colors ? swatch.colors.ink : "transparent"
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: true
              }

              Repeater {
                model: swatch.colors ? swatch.colors.hues : []

                Rectangle {
                  required property string modelData
                  anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(12)
                  height: width
                  radius: width / 2
                  color: modelData
                }
              }
            }
          }

          Row {
            id: buttons
            anchors.verticalCenter: parent.verticalCenter
            spacing: controls.spacing

            ButtonGroup {
              anchors.verticalCenter: parent.verticalCenter
              visible: selector.perScreen
              name: "Displays"
              options: [{ value: "all", label: "All displays" }, { value: "this", label: "This display" }]
              value: selector.scope
              onChanged: value => selector.scope = value
            }

            Button {
              anchors.verticalCenter: parent.verticalCenter
              visible: !!selector.picture && selector.picture.folder !== ""
              text: "Remove folder"
              bordered: true
              tabStop: true
              onClicked: selector.removeFolder(selector.picture.folder)
            }

            Button {
              anchors.verticalCenter: parent.verticalCenter
              visible: selector.backgrounds
              text: "Add folder…"
              bordered: true
              tabStop: true
              onClicked: selector.addFolder()
            }
          }
        }
      }
    }
  }
}
