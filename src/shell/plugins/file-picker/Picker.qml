import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "FilePickerModel.js" as Model

// The file picker's window: places down the left, the folder's files under a
// trail of its path, and below them what the app asked for and the answers.
// FilePicker.qml makes it for one pick, and it ends with one line: finished().
//
// What a pick may choose, by its mode:
//   open        files; a folder is entered, never chosen
//   save        a folder to save in, and a name typed or clicked
//   folder      folders; files are shown, dimmed, so that the place is known
//   save-files  the folder the app's files go in
FloatingWindow {
  id: win

  property var request: null
  // The hours the bar's clock has, 24 or 12.
  property bool twentyFour: true
  signal finished(string line)

  readonly property alias nameInput: nameField
  readonly property alias locationInput: locationField
  readonly property alias findInput: findField
  readonly property alias newInput: newField
  readonly property alias confirm: sheet
  readonly property alias fileList: list
  readonly property alias folderList: lister

  readonly property string mode: request ? request.mode : "open"
  readonly property bool saves: mode === "save"
  readonly property bool picksFolders: mode === "folder" || mode === "save-files"
  readonly property bool multiple: !!request && request.multiple && !saves
  readonly property var filters: request ? request.filters : []
  readonly property var places: request ? request.places : []
  readonly property var choices: request ? request.choices : []
  readonly property string home: Commons.Color.home

  property string folder: request ? request.folder : "/"
  property var past: []
  property var future: []
  property bool hidden: request ? request.hidden : false
  property int filterIndex: request ? request.filter : 0
  property int sortField: Model.BY_NAME
  property bool sortReversed: false
  // The paths chosen, each with whether it is a folder; the row the keys are
  // on, and its name; and where a run with Shift begins.
  property var chosen: ({})
  property int at: -1
  property string atName: ""
  property int anchor: -1
  // A path to choose once the list has it.
  property string pending: request ? request.select : ""
  // The app's own options, by id.
  property var values: ({})
  property string message: ""
  property bool done: false
  property bool locating: false
  property bool naming: false

  readonly property var chosenPaths: Object.keys(chosen)
  // Where a save goes.
  readonly property string target: mode === "save-files" && chosenPaths.length > 0 ? chosenPaths[0] : folder
  readonly property bool canAccept: saves ? nameField.text !== "" : picksFolders || chosenPaths.length > 0

  readonly property int rowHeight: Math.max(Style.space(32), Style.font.body + Style.space(12))
  readonly property int iconBox: Style.space(22)
  readonly property int sizeWidth: Style.space(84)
  readonly property int dateWidth: Style.space(138)
  readonly property int gap: Style.space(12)

  // ---------------------------------------------------------------- window

  // The focused screen's room, as Settings has it.
  property size room: Qt.size(Style.space(880), Style.space(560))
  property real growth: 1

  function measureRoom() {
    const name = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    const on = Array.prototype.find.call(Quickshell.screens, s => s.name === name)
    if (!on) return
    room = Qt.size(on.width - Style.space(48), on.height - Style.space(80))
    growth = Util.windowGrowth(on.width, on.height, Style.spaceScale)
  }

  title: request ? request.title : ""
  visible: request !== null
  color: Commons.Color.background
  implicitWidth: Math.min(Style.space(880 * growth), room.width)
  implicitHeight: Math.min(Style.space(560 * growth), room.height)
  minimumSize: Qt.size(Math.min(Style.space(480), room.width), Math.min(Style.space(360), room.height))

  // Closed by the window manager.
  onVisibleChanged: if (!visible) cancel()

  Component.onCompleted: {
    if (!request) return
    if (Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")) measureRoom()
    const all = {}
    for (const c of choices) all[c.id] = c.value
    values = all
    nameField.text = request.name
    Qt.callLater(rest)
  }

  // Where the keys are when nothing else has them: the name to save under, its
  // stem chosen, else the list.
  function rest() {
    if (!saves) {
      list.forceActiveFocus()
      return
    }
    nameField.forceActiveFocus()
    nameField.select(0, Model.stemLength(nameField.text))
  }

  // ---------------------------------------------------------------- the answer

  function finish(line) {
    if (done) return
    done = true
    finished(line)
  }

  function cancel() {
    finish(Model.cancelLine())
  }

  function answerNow(paths) {
    finish(Model.answerLine(paths, filters.length > 0 ? filterIndex : -1, values, hidden))
  }

  // <paths>, once it is known where the links on their way lead.
  function answer(paths) {
    linker.paths = paths
    linker.input = [home].concat(paths, "").join("\0")
    linker.ask(["bash", "-c", Model.REAL_PATHS, "bash", saves ? "-m" : "-e"])
  }

  Asked {
    id: linker
    property var paths: []
    onAnswered: text => {
      const say = Model.linkCheck(text, paths, win.mode, win.places)
      if (say.question) sheet.ask(say.question, say.yes, () => win.answerNow(say.answer))
      else if (say.refused) win.message = say.refused
      else win.answerNow(say.answer)
    }
  }

  // The accept button, and Return in the name.
  function accept() {
    if (!canAccept || done || sheet.asking) return
    message = ""
    if (saves) {
      message = Model.nameProblem(nameField.text)
      if (message === "") finder.look(Model.join(folder, nameField.text), "save")
      return
    }
    const files = chosenPaths.filter(p => chosen[p] === picksFolders)
    if (files.length > 0) answer(files)
    else if (picksFolders) answer([folder])
    else navigate(chosenPaths[0])
  }

  // ---------------------------------------------------------------- where

  function navigate(path) {
    if (path !== folder) {
      past = past.concat([folder])
      future = []
    }
    enter(path)
  }

  function goBack() {
    if (past.length === 0) return
    const to = past[past.length - 1]
    past = past.slice(0, -1)
    future = [folder].concat(future)
    enter(to)
  }

  function goForward() {
    if (future.length === 0) return
    const to = future[0]
    future = future.slice(1)
    past = past.concat([folder])
    enter(to)
  }

  function enter(path) {
    // What was asked of the folder before is not to end the pick from here.
    for (const question of [finder, linker, maker]) question.drop()
    const typed = locating || naming
    folder = path
    chosen = ({})
    anchor = -1
    stand(-1)
    pending = ""
    message = ""
    locating = false
    naming = false
    findField.text = ""
    if (typed) rest()
    else if (!nameField.activeFocus) list.forceActiveFocus()
  }

  function openLocation(first) {
    locating = true
    locationField.text = first || folder
    locationField.forceActiveFocus()
    if (first) locationField.cursorPosition = first.length
    else locationField.selectAll()
  }

  // What is at a path: a place typed, or a name about to be saved under.
  Asked {
    id: finder

    property string path: ""
    property string why: ""

    function look(at, reason) {
      path = at
      why = reason
      ask(["find", "-L", at, "-maxdepth", "0", "-printf", "%y"])
    }

    onAnswered: kind => {
      if (kind === "d") {
        if (why === "save") nameField.text = ""
        win.navigate(path)
      } else if (why === "save") {
        if (kind === "") win.answer([path])
        else sheet.ask("“" + Model.oneLine(Model.baseName(path), 96) + "” already exists in “" + (Model.oneLine(Model.baseName(win.folder), 48) || "/") + "”. Replace it?",
          "Replace", () => win.answer([path]))
      } else if (kind === "") {
        win.message = "There is no such file or folder."
      } else if (win.picksFolders) {
        win.message = "That is a file, and a folder is wanted."
      } else if (win.saves) {
        win.navigate(Model.parent(path))
        nameField.text = Model.baseName(path)
      } else {
        win.answer([path])
      }
    }
  }

  Timer {
    interval: 4000
    running: finder.running || linker.running || maker.running
    onTriggered: win.message = "That place does not answer. If it is on the network, check the connection."
  }

  // ---------------------------------------------------------------- the list

  function count() { return lister.rows.length }
  function nameAt(i) { return Model.nameOf(lister.rows[i] || "") }
  function pathAt(i) { return Model.join(folder, nameAt(i)) }
  function isDirAt(i) { return Model.isFolder(lister.rows[i] || "") }
  // Files are not for choosing where a folder is wanted.
  function selectable(i) { return i >= 0 && i < count() && (!picksFolders || isDirAt(i)) }

  // A click or a key chooses a row; where several may be, Control adds one or
  // takes it away, and Shift runs from the last.
  function choose(i, modifiers) {
    if (!selectable(i)) return
    const path = pathAt(i)
    let next = {}
    if (multiple && (modifiers & Qt.ShiftModifier) && anchor >= 0) {
      for (let k = Math.min(anchor, i); k <= Math.max(anchor, i); k++)
        if (selectable(k)) next[pathAt(k)] = isDirAt(k)
    } else {
      if (multiple && (modifiers & Qt.ControlModifier)) next = Object.assign({}, chosen)
      if (next.hasOwnProperty(path)) delete next[path]
      else next[path] = isDirAt(i)
      anchor = i
    }
    chosen = next
    message = ""
    if (saves && !isDirAt(i)) nameField.text = nameAt(i)
    stand(i)
  }

  function stand(i) {
    at = i
    atName = i < 0 ? "" : nameAt(i)
    if (i >= 0) list.positionViewAtIndex(i, ListView.Contain)
  }

  function selectAll() {
    if (!multiple) return
    const next = {}
    for (let i = 0; i < count(); i++) if (isDirAt(i) === picksFolders) next[pathAt(i)] = picksFolders
    chosen = next
  }

  function move(key, modifiers) {
    const page = Math.max(1, Math.floor(list.height / rowHeight) - 1)
    const last = count() - 1
    const [from, step] = {
      [Qt.Key_Down]: [at + 1, 1], [Qt.Key_Up]: [at < 0 ? last : at - 1, -1],
      [Qt.Key_Home]: [0, 1], [Qt.Key_End]: [last, -1],
      [Qt.Key_PageDown]: [Math.min(last, Math.max(0, at) + page), -1], [Qt.Key_PageUp]: [Math.max(0, at - page), 1]
    }[key]
    for (let i = from; i >= 0 && i <= last; i += step) {
      if (!selectable(i)) continue
      choose(i, modifiers & Qt.ShiftModifier)
      return
    }
  }

  // Return, or two clicks: a folder is entered, a file answered with.
  function open(i) {
    if (!selectable(i)) {
      accept()
    } else if (isDirAt(i)) {
      navigate(pathAt(i))
    } else {
      if (!chosen.hasOwnProperty(pathAt(i))) choose(i, 0)
      accept()
    }
  }

  function chooseFilter(index) {
    if (index === filterIndex) return
    if (saves) nameField.text = Model.swapExtension(nameField.text, filters[filterIndex].globs, filters[index].globs)
    filterIndex = index
    chosen = ({})
    stand(-1)
  }

  function sortBy(field) {
    sortReversed = sortField === field && !sortReversed
    sortField = field
  }

  function setChoice(id, value) {
    values = Object.assign({}, values, { [id]: value })
  }

  // ---------------------------------------------------------------- a new folder

  function startNaming() {
    naming = true
    newField.text = Model.freeName("New folder", lister.lines.map(Model.nameOf))
    newField.forceActiveFocus()
    newField.selectAll()
  }

  function makeFolder() {
    message = Model.nameProblem(newField.text)
    if (message !== "") return
    maker.target = Model.join(folder, newField.text)
    maker.ask(["sh", "-c", "LC_ALL=C mkdir -- \"$1\" 2>&1", "sh", maker.target])
  }

  Asked {
    id: maker
    property string target: ""
    onAnswered: (text, code) => {
      if (code === 0) win.navigate(target)
      else win.message = text.includes("File exists") ? "“" + Model.shown(Model.baseName(target)) + "” already exists."
        : text.includes("Permission denied") ? "You are not allowed to make a folder here. Choose another place."
        : text.includes("Read-only") ? "Nothing can be written here. Choose another place." : "The folder could not be made. Choose another place."
    }
  }

  // ---------------------------------------------------------------- keys

  // True for a key the window took; a field has had what it wants of it.
  function handleKey(event) {
    event.accepted = pressed(event.key, event.modifiers, event.text || "", event.isAutoRepeat)
    return event.accepted
  }

  function pressed(key, modifiers, text, held) {
    if (sheet.asking) return sheet.key({ key: key, isAutoRepeat: held })
    const ctrl = (modifiers & Qt.ControlModifier) !== 0
    const alt = (modifiers & Qt.AltModifier) !== 0
    if (key === Qt.Key_Escape) {
      if (locating || naming) {
        locating = naming = false
        list.forceActiveFocus()
      } else if (findField.text !== "") {
        findField.text = ""
        list.forceActiveFocus()
      } else {
        cancel()
      }
    } else if (ctrl && key === Qt.Key_H) hidden = !hidden
    else if (ctrl && key === Qt.Key_L) openLocation("")
    else if (ctrl && key === Qt.Key_F) findField.forceActiveFocus()
    else if (alt && key === Qt.Key_Left) goBack()
    else if (alt && key === Qt.Key_Right) goForward()
    else if (alt && key === Qt.Key_Up) navigate(Model.parent(folder))
    else if (locationField.activeFocus || newField.activeFocus) return false
    else if ([Qt.Key_Up, Qt.Key_Down, Qt.Key_PageUp, Qt.Key_PageDown].includes(key)) move(key, modifiers)
    else if (!list.activeFocus) return false
    else if (ctrl && key === Qt.Key_A) selectAll()
    else if (key === Qt.Key_Home || key === Qt.Key_End) move(key, modifiers)
    else if (key === Qt.Key_Return || key === Qt.Key_Enter) open(at)
    else if (key === Qt.Key_Backspace) navigate(Model.parent(folder))
    else if (ctrl || alt) return false
    else if (text === "/" || text === "~") openLocation(text)
    else if (text.length > 0 && text.charCodeAt(0) > 32 && text !== "\x7f") {
      findField.forceActiveFocus()
      findField.text = text
    } else return false
    return true
  }

  // ---------------------------------------------------------------- what is there

  FolderList {
    id: lister
    folder: win.folder
    globs: win.filters.length > 0 ? win.filters[win.filterIndex].globs : []
    hidden: win.hidden
    order: win.sortField
    reversed: win.sortReversed
    typed: findField.text

    onRowsChanged: win.show()
    onRead: {
      const i = win.pending === "" ? -1 : rows.findIndex(line => Model.join(folder, Model.nameOf(line)) === win.pending)
      win.pending = ""
      if (i < 0) return
      win.choose(i, 0)
      list.positionViewAtIndex(i, ListView.Center)
    }
  }

  // The rows anew, in the place the list was and the keys on the same file;
  // or, as more is typed to find, on the one most likely meant.
  property string sought: ""
  function show() {
    const y = list.contentY
    list.model = count()
    list.forceLayout()
    list.contentY = Math.max(-list.topMargin, Math.min(y, list.contentHeight - list.height))
    if (sought === lister.typed || lister.typed === "") {
      if (atName !== "") at = anchor = lister.rows.findIndex(line => Model.nameOf(line) === atName)
    } else {
      const best = Model.bestMatch(lister.rows, lister.typed, picksFolders)
      chosen = ({})
      stand(best)
      if (!saves) choose(best, 0)
    }
    sought = lister.typed
  }

  // Said once it takes a while, so that a folder read at once flashes nothing.
  property int waited: 0
  Timer {
    interval: win.waited === 0 ? 300 : 5000
    repeat: true
    running: lister.found === "" && win.waited < 2
    onTriggered: win.waited++
  }
  Connections {
    target: lister
    function onFoundChanged() { win.waited = 0 }
  }

  // nova-sessiond's memory of the last folder of each app.
  FileView {
    id: remembered
    path: Commons.Color.stateHome + "/nova/file-picker"
    printErrors: false
  }
  readonly property string place: (places[Model.placeFor(places, folder)] || { path: "" }).path
  readonly property var recent: Model.recent(remembered.loaded ? remembered.text() : "", places)

  // ---------------------------------------------------------------- the picture

  component Words: Text {
    textFormat: Text.PlainText
    color: Commons.Color.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.body
  }

  component Place: Entry {
    required property var modelData
    width: parent.width
    label: modelData.label
    glyph: Model.glyph(modelData.glyph)
    lit: modelData.glyph !== "recent" && modelData.path === win.place
    tooltipText: modelData.glyph === "recent" ? Model.shown(Model.tilde(modelData.path, win.home)) : ""
    onClicked: win.navigate(modelData.path)
  }

  // A button beside the path, as tall as the field there.
  component Tool: Button {
    required property string says
    property string keys: ""
    Layout.preferredWidth: findField.implicitHeight
    Layout.preferredHeight: findField.implicitHeight
    tabStop: true
    opacity: enabled ? 1 : 0.4
    tooltipText: says + (keys !== "" ? " (" + keys + ")" : "")
    Accessible.name: says
  }

  FocusScope {
    anchors.fill: parent
    focus: true
    Keys.onPressed: event => win.handleKey(event)

    RowLayout {
      anchors.fill: parent
      spacing: 0
      enabled: !sheet.asking

      Rectangle {
        Layout.fillHeight: true
        Layout.preferredWidth: Style.space(190)
        // A tile too narrow for both keeps the files.
        visible: win.width >= Style.space(600)
        color: Util.alpha(Commons.Color.foreground, 0.03)

        Flickable {
          id: side
          anchors.fill: parent
          anchors.margins: win.gap
          contentHeight: entries.implicitHeight
          boundsBehavior: Flickable.StopAtBounds
          clip: true

          TouchpadScroll { flickable: side }

          Column {
            id: entries
            width: parent.width
            spacing: Style.spacing.xxs

            Repeater {
              model: win.places
              Place {}
            }

            PanelSectionHeader {
              visible: win.recent.length > 0
              text: "RECENT"
              leftPadding: Style.spacing.md
              topPadding: win.gap
              bottomPadding: Style.spacing.xs
            }

            Repeater {
              model: win.recent
              Place {}
            }
          }
        }
      }

      ColumnLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.margins: win.gap
        spacing: Style.space(8)

        Words {
          Layout.fillWidth: true
          text: win.request ? win.title + (win.request.app !== "" ? "  ·  " + win.request.app : "") : ""
          elide: Text.ElideRight
          maximumLineCount: 1
          font.pixelSize: Style.font.title
          font.bold: true
        }

        // ---- where it is, and what to look for there
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(4)

          Tool {
            says: "Back"
            keys: "Alt+Left"
            iconText: Model.glyph("back")
            enabled: win.past.length > 0
            onClicked: win.goBack()
          }

          Tool {
            says: "Forward"
            keys: "Alt+Right"
            iconText: Model.glyph("forward")
            enabled: win.future.length > 0
            onClicked: win.goForward()
          }

          RowLayout {
            Layout.fillWidth: true
            visible: !win.locating
            spacing: 0

            Repeater {
              model: Model.crumbs(win.folder, win.home)

              Entry {
                required property var modelData
                required property int index
                Layout.fillWidth: true
                Layout.maximumWidth: implicitWidth
                Layout.minimumWidth: Math.min(implicitWidth, Style.space(32))
                label: modelData.label
                strong: modelData.path === win.folder
                quiet: !strong
                onClicked: win.navigate(modelData.path)
              }
            }

            Item { Layout.fillWidth: true; Layout.preferredWidth: 1 }
          }

          TextField {
            id: locationField
            Layout.fillWidth: true
            visible: win.locating
            placeholderText: "Type a path"
            Accessible.name: "Path"
            onAccepted: finder.look(Model.resolveLocation(text, win.home, win.folder), "location")
          }

          TextField {
            id: findField
            Layout.preferredWidth: Style.space(160)
            visible: !win.locating
            placeholderText: "Find here"
            Accessible.name: "Find in this folder"
            // With nothing found, not the folder itself.
            onAccepted: if (win.at >= 0) win.open(win.at)
          }

          Tool {
            says: "Hidden files"
            keys: "Ctrl+H"
            iconText: Model.glyph(win.hidden ? "shown" : "hidden")
            lit: win.hidden
            onClicked: win.hidden = !win.hidden
          }

          Tool {
            visible: win.saves || win.picksFolders
            says: "New folder"
            iconText: Model.glyph("plus")
            bordered: true
            onClicked: win.startNaming()
          }
        }

        RowLayout {
          Layout.fillWidth: true
          visible: win.naming
          spacing: Style.space(8)

          TextField {
            id: newField
            Layout.fillWidth: true
            Layout.maximumWidth: Style.space(320)
            Accessible.name: "The new folder's name"
            onAccepted: win.makeFolder()
          }

          Button {
            text: "Create"
            tabStop: true
            bordered: true
            onClicked: win.makeFolder()
          }
        }

        // ---- the files
        ColumnLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          spacing: 0

          // Narrow, the date goes first and the size after it.
          id: files
          readonly property bool sized: width >= Style.space(340)
          readonly property bool dated: width >= Style.space(480)

          RowLayout {
            Layout.fillWidth: true
            Layout.rightMargin: Style.space(8)
            spacing: 0

            component Heading: Entry {
              required property int field
              required property string title
              strong: win.sortField === field
              quiet: !strong
              label: title + (strong ? " " + Model.glyph(win.sortReversed ? "up" : "down") : "")
              Accessible.name: "Sort by " + title
              onClicked: win.sortBy(field)
            }

            Heading {
              Layout.fillWidth: true
              Layout.leftMargin: Style.space(8) + win.iconBox + Style.space(10) - Style.spacing.md
              field: Model.BY_NAME
              title: "Name"
            }

            Heading {
              Layout.preferredWidth: win.sizeWidth
              visible: files.sized
              field: Model.BY_SIZE
              title: "Size"
              align: Text.AlignRight
            }

            Heading {
              Layout.preferredWidth: win.dateWidth
              visible: files.dated
              field: Model.BY_TIME
              title: "Modified"
            }
          }

          PanelSeparator { Layout.fillWidth: true }

          ListView {
            id: list
            Layout.fillWidth: true
            Layout.fillHeight: true
            topMargin: Style.spacing.xxs
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            keyNavigationEnabled: false
            activeFocusOnTab: true
            reuseItems: true
            cacheBuffer: win.rowHeight * 6
            Controls.ScrollBar.vertical: Controls.ScrollBar {}
            TouchpadScroll { flickable: list }

            Accessible.role: Accessible.List
            Accessible.name: "Files in " + (Model.shown(Model.baseName(win.folder)) || "/")

            delegate: Item {
              id: row

              required property int index
              readonly property var file: Model.entry(lister.rows[index] || "")
              readonly property string path: Model.join(win.folder, file.name)
              readonly property string name: Model.shown(file.name)
              readonly property bool picked: win.chosen.hasOwnProperty(path)
              readonly property bool dim: win.picksFolders && !file.folder

              width: list.width
              height: win.rowHeight
              opacity: dim ? 0.45 : 1

              Accessible.role: Accessible.ListItem
              Accessible.name: name
              Accessible.selected: picked
              Accessible.focused: win.at === index
              Accessible.onPressAction: win.open(index)

              // The border is the keys', whatever is chosen.
              CursorSurface {
                anchors.fill: parent
                current: row.picked
                hasCursor: mouse.containsMouse && !row.picked && !row.dim
                edgeState: win.at === row.index && (list.activeFocus || findField.activeFocus) ? "focus" : ""
              }

              MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                onPressed: list.forceActiveFocus()
                onClicked: mouse => win.choose(row.index, mouse.modifiers)
                onDoubleClicked: if (win.selectable(row.index)) win.open(row.index)
              }

              Item {
                id: icon
                x: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                width: win.iconBox
                height: win.iconBox

                Words {
                  anchors.centerIn: parent
                  visible: thumb.status !== Image.Ready
                  text: Model.fileGlyph(row.file)
                  color: row.file.folder ? Commons.Color.accent : Commons.Color.foreground
                  font.pixelSize: Style.font.iconLarge
                }

                // From a copy: the file may be a link to a pipe, or an SVG that
                // names one, and Qt would wait on it.
                Image {
                  id: thumb
                  anchors.fill: parent
                  visible: status === Image.Ready
                  source: Pictures.safe(!row.file.folder && row.file.size > 0 && Model.IMAGES.includes(row.file.suffix) ? row.path : "",
                    row.file.time, { thumb: win.iconBox * 2 })
                  autoTransform: true
                  asynchronous: Util.loadsAsync(source)
                  cache: false
                  fillMode: Image.PreserveAspectCrop
                  sourceSize: Qt.size(win.iconBox * 2, win.iconBox * 2)
                }

                // A link: one out of its folder is asked about.
                Words {
                  anchors.right: parent.right
                  anchors.bottom: parent.bottom
                  anchors.margins: -Style.space(3)
                  visible: row.file.link
                  text: Model.glyph("link")
                  style: Text.Outline
                  styleColor: Commons.Color.background
                }
              }

              Words {
                anchors.left: icon.right
                anchors.leftMargin: Style.space(10)
                anchors.right: size.left
                anchors.verticalCenter: parent.verticalCenter
                text: row.name
                elide: Text.ElideMiddle
                maximumLineCount: 1
              }

              Words {
                id: size
                anchors.right: date.left
                anchors.verticalCenter: parent.verticalCenter
                width: files.sized ? win.sizeWidth : 0
                rightPadding: Style.spacing.md
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideRight
                text: row.file.folder ? "" : Model.sizeLabel(row.file.size)
                color: Commons.Color.mutedText
                font.pixelSize: Style.font.bodySmall
              }

              Words {
                id: date
                anchors.right: parent.right
                anchors.rightMargin: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                width: files.dated ? win.dateWidth : 0
                leftPadding: Style.spacing.md
                elide: Text.ElideRight
                text: Model.dateLabel(row.file.time, Date.now(), win.twentyFour)
                color: Commons.Color.mutedText
                font.pixelSize: Style.font.bodySmall
              }
            }

            Words {
              anchors.centerIn: parent
              width: Math.min(parent.width - 2 * win.gap, Style.space(360))
              visible: win.count() === 0 && text !== ""
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.WordWrap
              color: Commons.Color.mutedText
              text: {
                const filter = win.filters[win.filterIndex]
                switch (lister.found) {
                case "": return ["", "Opening…", "This folder does not answer. If it is on the network, check the connection, or choose another place."][win.waited]
                case "gone": return "This folder is no longer there. Choose another place."
                case "locked": return "You are not allowed to look in this folder. Choose another place."
                }
                if (lister.lines.length > 0) return "Nothing here is called “" + findField.text + "”."
                return filter && filter.globs.length > 0 && !filter.globs.includes("*") ? "Nothing here matches “" + filter.name + "”."
                  : win.saves || win.picksFolders ? "This folder is empty." : "This folder is empty. Choose another place."
              }
            }
          }
        }

        // ---- what the app asked for, and the answers
        Words {
          Layout.fillWidth: true
          visible: lister.cut && win.message === ""
          text: "This folder has more files than can be shown. Type a path with Ctrl+L to get to one that is missing."
          wrapMode: Text.WordWrap
          color: Commons.Color.mutedText
        }

        Words {
          Layout.fillWidth: true
          visible: win.message !== ""
          text: win.message
          wrapMode: Text.WordWrap
          color: Commons.Color.urgent
          Accessible.role: Accessible.AlertMessage
        }

        // Where a save goes, in full: the trail above leaves out the middle of
        // a long one, and the app chose where the window starts.
        Words {
          id: whereText
          Layout.fillWidth: true
          visible: win.saves || win.mode === "save-files"
          text: {
            const path = Model.shown(Model.tilde(win.target, win.home))
            return "Saves in " + (path.length > 240 ? "…" + path.slice(-240) : path)
          }
          wrapMode: Text.WrapAnywhere
          color: Commons.Color.mutedText
        }

        // Every name, as each is granted.
        Flickable {
          id: granted
          Layout.fillWidth: true
          Layout.preferredHeight: Math.min(savesText.implicitHeight, Style.space(96))
          visible: win.mode === "save-files"
          contentHeight: savesText.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          Controls.ScrollBar.vertical: Controls.ScrollBar {}
          TouchpadScroll { flickable: granted }

          Words {
            id: savesText
            width: parent.width
            text: win.request ? Model.savesLine(win.request.files) : ""
            wrapMode: Text.Wrap
            color: Commons.Color.mutedText
          }
        }

        RowLayout {
          Layout.fillWidth: true
          visible: win.saves
          spacing: Style.space(10)

          Words { text: "Name" }

          TextField {
            id: nameField
            Layout.fillWidth: true
            Accessible.name: "Name"
            onAccepted: win.accept()
            onTextChanged: win.message = ""
          }
        }

        RowLayout {
          id: foot
          Layout.fillWidth: true
          spacing: win.gap
          readonly property int line: Math.ceil(cancelButton.implicitHeight)

          Flow {
            Layout.fillWidth: true
            spacing: win.gap

            Repeater {
              model: win.choices

              Row {
                id: choice
                required property var modelData
                readonly property bool listed: modelData.options.length > 0
                spacing: Style.space(8)

                Words {
                  anchors.verticalCenter: parent.verticalCenter
                  visible: choice.listed
                  text: choice.modelData.label
                }

                Dropdown {
                  visible: choice.listed
                  width: Style.space(170)
                  rowHeight: foot.line
                  options: choice.modelData.options.map(o => ({ value: o.id, label: o.label }))
                  value: win.values[choice.modelData.id] ?? ""
                  onChanged: v => win.setChoice(choice.modelData.id, v)
                }

                Toggle {
                  visible: !choice.listed
                  width: Style.space(260)
                  height: foot.line
                  label: choice.modelData.label
                  checked: win.values[choice.modelData.id] === "true"
                  onClicked: win.setChoice(choice.modelData.id, checked ? "false" : "true")
                }
              }
            }

            Dropdown {
              visible: win.filters.length > 1
              width: Style.space(190)
              rowHeight: foot.line
              options: win.filters.map((f, i) => ({ value: String(i), label: f.name }))
              value: String(win.filterIndex)
              onChanged: v => win.chooseFilter(Number(v))
            }
          }

          Button {
            id: cancelButton
            Layout.alignment: Qt.AlignBottom
            Layout.preferredHeight: foot.line
            text: "Cancel"
            tabStop: true
            bordered: true
            onClicked: win.cancel()
          }

          Button {
            Layout.alignment: Qt.AlignBottom
            Layout.preferredHeight: foot.line
            text: win.request ? win.request.accept : ""
            tabStop: true
            bordered: true
            lit: true
            enabled: win.canAccept
            opacity: enabled ? 1 : 0.45
            onClicked: win.accept()
          }
        }
      }
    }

    ConfirmDialog {
      id: sheet
      anchors.fill: parent

      property var then: null
      // Return once too often keeps what there is.
      startOn: 0

      function ask(what, word, done) {
        question = what
        yes = word
        then = done
        asking = true
        forceActiveFocus()
      }

      onKept: {
        asking = false
        win.rest()
      }
      onConfirmed: {
        asking = false
        win.rest()
        then()
      }
    }
  }
}
