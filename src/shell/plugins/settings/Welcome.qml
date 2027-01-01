import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "WelcomeModel.js" as Model

// The welcome, which an account's first login opens, once (nova-welcome): a
// look to pick, which the whole desktop takes at once; five keys, each marked
// as it is pressed, since they work here as everywhere; and where the rest
// is. Escape, Skip and the key that closes any window leave it at any page;
// where that key is taught, its first press only marks it.
//
//   nova-shell shell summon nova.welcome '{"page":"keys"}'
Item {
  id: root

  // Injected by the shell.
  property var shell: null
  property var manifest: null

  readonly property string pluginId: "nova.welcome"

  property bool closingFromHost: false
  property string page: Model.pages[0]
  readonly property var pages: Model.pages.map(id => ({ id: id }))
  readonly property int step: Math.max(0, Model.pages.indexOf(page))
  readonly property bool last: step === Model.pages.length - 1
  // Which way the page comes in from: 1 the right, -1 the left.
  property int way: 1

  // ---- the window's comings and goings ------------------------------------

  function open(payloadJson) {
    closingFromHost = false
    let asked = ""
    try {
      asked = JSON.parse(String(payloadJson || "{}")).page
    } catch (e) {
      // An unparseable payload asks for nothing.
    }
    way = 1
    page = Model.pages.indexOf(asked) >= 0 ? asked : Model.pages[0]
    tried = ({})
    failure = ""
    if (!window.visible) measureRoom()
    window.visible = true
    reading.running = true
    shortcuts.running = true
    others.running = true
    Commons.Backgrounds.read()
    Qt.callLater(() => pageLoader.forceActiveFocus())
  }

  function close() {
    closingFromHost = true
    window.visible = false
    closingFromHost = false
  }

  function requestClose() {
    if (shell && typeof shell.hide === "function") shell.hide(root.pluginId)
    else close()
  }

  function go(by) {
    if (by > 0 && last) return requestClose()
    way = by
    page = Model.pages[Math.max(0, step + by)]
    pageLoader.forceActiveFocus()
  }

  // A window of Nova's takes the welcome's place.
  function goTo(plugin) {
    requestClose()
    if (shell && typeof shell.summon === "function") shell.summon(plugin, "{}")
  }

  // Hyprland's to tell, and asked only where there is one: without,
  // Quickshell warns that it has no Hyprland to connect to. <events> is what
  // sends them (rawEvent): Hyprland, or a test's own.
  readonly property bool hyprland: !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
  property QtObject events: hyprland ? Hyprland : null

  // The room on the focused screen, its bar and its gaps left out. At a first
  // login Hyprland may not have said yet which that is.
  property size room: Qt.size(Style.space(720), Style.space(640))

  function measureRoom() {
    if (!hyprland) return
    const screen = Model.screen(Array.from(Quickshell.screens), Hyprland.focusedMonitor)
    if (screen) room = Qt.size(screen.width - Style.space(48), screen.height - Style.space(80))
  }

  // ---- the look -----------------------------------------------------------

  // The themes there are, {name, background, foreground, accent}, and the one
  // in use, or picked and on its way.
  property var themes: []
  property string theme: ""
  property string failure: ""

  // Picks a theme: a click's at once, an arrow's once the arrows rest, as a
  // held one would set every theme on its way.
  function pick(name, now) {
    if (!name || name === theme) return
    theme = name
    failure = ""
    if (now) setTheme()
    else resting.restart()
  }

  function setTheme() {
    resting.stop()
    if (setting.running) return
    setting.name = theme
    setting.command = ["nova-theme", "set", theme]
    setting.running = true
  }

  Timer {
    id: resting
    interval: Style.motion.pop
    onTriggered: root.setTheme()
  }

  Process {
    id: setting
    property string name: ""
    stderr: StdioCollector { id: settingSaid }
    onExited: function (code) {
      if (name !== root.theme) {
        if (!resting.running) root.setTheme()
      } else if (code !== 0) {
        root.failure = Util.failureText(settingSaid.text, "Could not change the look. Try again.")
        reading.running = true
      }
    }
  }

  Process {
    id: reading
    command: ["nova-settings", "state", "appearance"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          const look = JSON.parse(text).appearance
          root.themes = look.themes || []
          if (!setting.running && !resting.running) root.theme = look.theme
        } catch (e) {
          root.failure = "The looks could not be read. Choose one in Settings later."
        }
      }
    }
  }

  // ---- the keys -----------------------------------------------------------

  property var caps: Model.usual
  // The keys pressed here so far, by id.
  property var tried: ({})
  readonly property string nextKey: (Model.keys.find(key => !tried[key.id]) || { id: "" }).id

  function press(id) {
    if (id && page === "keys" && window.visible && !tried[id]) tried = Object.assign({}, tried, { [id]: true })
  }

  Process {
    id: shortcuts
    command: ["nova-shortcuts", "--json"]
    stdout: StdioCollector { onStreamFinished: root.caps = Model.caps(text) }
  }

  Connections {
    target: root.events
    enabled: window.visible
    function onRawEvent(event) { root.press(Model.tried(event.name, event.data)) }
  }

  // The lock covers the welcome, which then shows its key marked.
  readonly property var lock: shell && typeof shell.serviceFor === "function" ? shell.serviceFor("nova.lock") : null
  readonly property bool locked: !!lock && lock.locked === true
  onLockedChanged: if (locked) press("lock-screen")

  // The computer's other desktops, for the line that says how to get back.
  property string elsewhere: ""

  Process {
    id: others
    command: ["nova-welcome", "others"]
    stdout: StdioCollector { onStreamFinished: root.elsewhere = Model.listed(text.split("\n").filter(name => name !== "")) }
  }

  // ---- window -------------------------------------------------------------

  FloatingWindow {
    id: window
    title: "Welcome to Nova"
    visible: false
    color: Commons.Color.background
    implicitWidth: Math.min(Style.space(720), root.room.width)
    implicitHeight: Math.min(Style.space(640), root.room.height)
    minimumSize: Qt.size(Math.min(Style.space(400), root.room.width), Math.min(Style.space(320), root.room.height))

    // Closed by its key, or by Hyprland.
    onVisibleChanged: {
      if (visible || root.closingFromHost) return
      if (root.page !== "keys" || root.tried["close-window"]) return root.requestClose()
      root.tried = Object.assign({}, root.tried, { "close-window": true })
      Qt.callLater(() => {
        window.visible = true
        pageLoader.forceActiveFocus()
      })
    }

    FocusScope {
      anchors.fill: parent
      focus: true

      // Return goes on wherever no button takes it.
      Keys.onPressed: function (event) {
        if (event.key === Qt.Key_Escape) root.requestClose()
        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) root.go(1)
        else return
        event.accepted = true
      }

      // The page, in the middle of the room above the buttons, or from its
      // top, to scroll, where it is taller.
      Flickable {
        id: view
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: footer.top
        contentHeight: Math.max(height, pageLoader.height + 2 * Style.space(24))
        clip: true

        TouchpadScroll {
          anchors.fill: parent
          z: -1
          flickable: view
        }

        // Made only while the window is open.
        Loader {
          id: pageLoader
          objectName: "welcome-page"
          focus: true
          active: window.visible
          width: Math.min(Style.space(616), view.width - 2 * Style.space(24))
          x: Math.round((view.width - width) / 2)
          y: Math.round((view.contentHeight - height) / 2)
          sourceComponent: root.page === "keys" ? keysPage : root.page === "done" ? donePage : lookPage
          transform: Translate { id: slide }
          onLoaded: {
            view.contentY = 0
            entering.restart()
          }
        }

        ParallelAnimation {
          id: entering
          NumberAnimation {
            target: pageLoader
            property: "opacity"
            from: 0
            to: 1
            duration: Style.motion.pop
          }
          NumberAnimation {
            target: slide
            property: "x"
            from: root.way * Style.space(24)
            to: 0
            duration: Style.motion.pop
            easing.type: Easing.OutCubic
          }
        }
      }

      Item {
        id: footer
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: forward.height + 2 * Style.space(20)

        Button {
          id: backward
          objectName: "back"
          x: pageLoader.x
          anchors.verticalCenter: parent.verticalCenter
          text: root.step === 0 ? "Skip" : "Back"
          bordered: true
          tabStop: true
          onClicked: root.step === 0 ? root.requestClose() : root.go(-1)
        }

        Row {
          anchors.centerIn: parent
          visible: root.failure === ""
          spacing: Style.space(6)
          Repeater {
            model: Model.pages
            delegate: Rectangle {
              required property int index
              width: Style.space(index === root.step ? 18 : 6)
              height: Style.space(6)
              radius: height / 2
              color: index === root.step ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.25)
              Behavior on width { NumberAnimation { duration: Style.motion.quick } }
            }
          }
        }

        Caption {
          objectName: "failure"
          anchors.left: backward.right
          anchors.right: forward.left
          anchors.margins: Style.space(16)
          anchors.verticalCenter: parent.verticalCenter
          visible: text !== ""
          text: root.failure
          horizontalAlignment: Text.AlignHCenter
          color: Commons.Color.urgent
        }

        Button {
          id: forward
          objectName: "forward"
          x: pageLoader.x + pageLoader.width - width
          anchors.verticalCenter: parent.verticalCenter
          text: root.last ? "Done" : "Continue"
          bordered: true
          selected: true
          tabStop: true
          onClicked: root.go(1)
        }
      }
    }
  }

  // ---- pages --------------------------------------------------------------

  component Page: Column {
    id: body
    property string title: ""
    property string words: ""
    width: parent ? parent.width : 0
    spacing: Style.space(24)

    Column {
      width: parent.width
      spacing: Style.space(6)
      Text {
        width: parent.width
        text: body.title
        color: Commons.Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.display
        font.bold: true
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        Accessible.role: Accessible.Heading
        Accessible.name: text
      }
      Caption {
        width: parent.width
        text: body.words
        font.pixelSize: Style.font.subtitle
        horizontalAlignment: Text.AlignHCenter
      }
    }
  }

  component Caps: Row {
    id: combo
    property string shortcut: ""
    property bool lit: false
    spacing: Style.space(4)
    Repeater {
      model: root.caps[combo.shortcut]
      delegate: Keycap {
        required property string modelData
        text: modelData
        lit: combo.lit
      }
    }
  }

  Component {
    id: lookPage
    Column {
      width: parent ? parent.width : 0
      spacing: Style.space(20)
      Wordmark { anchors.horizontalCenter: parent.horizontalCenter }
      Page {
        title: "Pick a look"
        words: "The whole desktop changes with it, now and whenever you like."
        Looks { width: parent.width }
      }
    }
  }

  Component {
    id: keysPage
    Page {
      title: "Five keys to know"
      words: root.nextKey === "" ? "You know them all." : "Try them now. They work everywhere."
      Section {
        width: parent.width
        Repeater {
          model: Model.keys
          delegate: ListRow {
            id: row
            required property var modelData
            readonly property bool tried: root.tried[modelData.id] === true
            objectName: "key"
            label: modelData.label
            detail: modelData.detail
            Accessible.role: Accessible.ListItem
            Accessible.name: modelData.label + ": " + root.caps[modelData.id].join(" ") + (tried ? ", tried" : "")
            Row {
              spacing: Style.space(12)
              Caps {
                anchors.verticalCenter: parent.verticalCenter
                shortcut: row.modelData.id
                lit: root.nextKey === row.modelData.id
              }
              CentredGlyph {
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(16)
                height: width
                text: row.tried ? "󰗠" : "󰄰"
                fontSize: Style.font.iconLarge
                color: row.tried ? Commons.Color.accent : Qt.alpha(Commons.Color.foreground, 0.25)
                Behavior on color { ColorAnimation { duration: Style.motion.quick } }
              }
            }
          }
        }
      }
    }
  }

  Component {
    id: donePage
    Page {
      title: "That is all"
      words: "The rest is easy to find."
      Section {
        width: parent.width
        ListRow {
          label: "Every other key"
          detail: "Search them, and press Return to run one"
          Caps { shortcut: "search-shortcuts" }
        }
        ListRow {
          label: "Settings"
          detail: "Displays, sound, keys, the look"
          Button {
            text: "Open"
            bordered: true
            tabStop: true
            onClicked: root.goTo("nova.settings")
          }
        }
        ListRow {
          label: "App Center"
          detail: "Find apps and install them"
          Button {
            text: "Open"
            bordered: true
            tabStop: true
            onClicked: root.goTo("nova.store")
          }
        }
        ListRow {
          objectName: "elsewhere"
          visible: root.elsewhere !== ""
          label: "Back to " + root.elsewhere
          detail: "Log out, then choose it on the login screen. It is as you left it."
          Caps { shortcut: "system-menu" }
        }
      }
    }
  }

  // ---- the looks ----------------------------------------------------------

  // A tile for each theme, one choice among them: an arrow goes to the next
  // and picks it, as among radio buttons.
  component Looks: Grid {
    id: looks
    readonly property int gap: Style.space(16)
    readonly property int cell: Math.floor((width - (columns - 1) * gap) / columns)

    function move(by) {
      const at = root.themes.findIndex(look => look.name === root.theme)
      const to = at < 0 ? 0 : at + by
      if (to >= 0 && to < root.themes.length) root.pick(root.themes[to].name, false)
    }

    objectName: "looks"
    columns: Model.across(width, Style.space(120), gap, root.themes.length)
    columnSpacing: gap
    rowSpacing: gap
    focus: true
    activeFocusOnTab: true
    Accessible.role: Accessible.Grouping
    Accessible.name: "Looks"
    Keys.onPressed: function (event) {
      if (event.key === Qt.Key_Left) move(-1)
      else if (event.key === Qt.Key_Right) move(1)
      else if (event.key === Qt.Key_Up) move(-columns)
      else if (event.key === Qt.Key_Down) move(columns)
      else return
      event.accepted = true
    }

    Repeater {
      model: root.themes
      delegate: Look { width: looks.cell; focused: looks.activeFocus }
    }
  }

  // A theme as it will look: its wallpaper, a window in its colours and its
  // accent, and its name.
  component Look: Column {
    id: look
    required property var modelData
    property bool focused: false
    readonly property bool chosen: root.theme === modelData.name
    readonly property string picture: Model.picture(Commons.Backgrounds.rows, modelData.name)

    objectName: "look"
    spacing: Style.space(8)
    Accessible.role: Accessible.RadioButton
    Accessible.name: Model.title(modelData.name)
    Accessible.checkable: true
    Accessible.checked: chosen
    Accessible.onPressAction: root.pick(modelData.name, true)

    Rectangle {
      id: face
      width: parent.width
      height: Math.round(width * 10 / 16)
      radius: Style.cornerRadius
      color: look.modelData.background || Commons.Color.background

      Image {
        anchors.fill: parent
        // picture-paths: nova-theme's thumbnail for a tile, which it made in
        // its own state folder (Commons/Backgrounds.qml)
        source: look.picture !== "" ? Util.fileUrl(look.picture) : ""
        sourceSize: Qt.size(Math.round(width * 2), Math.round(height * 2))
        fillMode: Image.PreserveAspectCrop
        asynchronous: Util.loadsAsync(source)
        mipmap: true
      }

      Rectangle {
        x: Math.round(face.width * 0.1)
        y: Math.round(face.height * 0.24)
        width: Math.round(face.width * 0.5)
        height: Math.round(face.height * 0.56)
        radius: Style.smallRadius
        color: look.modelData.background || Commons.Color.background
        border.width: 1
        border.color: look.modelData.accent || Commons.Color.accent

        Column {
          id: lines
          anchors.verticalCenter: parent.verticalCenter
          x: Style.space(8)
          width: parent.width - 2 * x
          spacing: Style.space(5)
          Repeater {
            model: [0.45, 0.9, 0.7]
            delegate: Rectangle {
              required property int index
              required property real modelData
              width: Math.round(lines.width * modelData)
              height: Style.space(3)
              radius: height / 2
              color: index === 0 ? look.modelData.accent || Commons.Color.accent
                : Qt.alpha(look.modelData.foreground || Commons.Color.foreground, 0.6)
            }
          }
        }
      }

      // The picture's corners, painted over in the page's ground, so that no
      // layer is needed to cut them. From one pixel further out, as an edge on
      // half a pixel is the picture's too, and a clip may leave it out.
      Item {
        anchors.fill: parent
        anchors.margins: -1
        visible: face.radius > 0
        clip: true
        Rectangle {
          anchors.fill: parent
          anchors.margins: 1 - border.width
          radius: face.radius + border.width
          color: "transparent"
          border.width: Math.ceil(face.radius)
          border.color: Commons.Color.background
        }
      }
      Rectangle {
        anchors.fill: parent
        radius: face.radius
        color: "transparent"
        border.width: 1
        border.color: Qt.alpha(Commons.Color.foreground, pointer.hovered ? 0.4 : 0.15)
      }
      // The one in use has the accent's ring a little way out, and the
      // keyboard's place a wider, fainter one round that.
      Repeater {
        model: look.chosen ? (look.focused ? 2 : 1) : 0
        delegate: Rectangle {
          required property int index
          readonly property int out: Style.space(3) + (index + 1) * Style.chosenBorderWidth
          objectName: "ring"
          anchors.fill: parent
          anchors.margins: -out
          radius: Style.cornerRadius > 0 ? Style.cornerRadius + out : 0
          color: "transparent"
          border.width: Style.chosenBorderWidth
          border.color: index === 0 ? Commons.Color.accent : Qt.alpha(Commons.Color.accent, 0.35)
        }
      }
    }

    Text {
      width: parent.width
      text: Model.title(look.modelData.name)
      color: look.chosen ? Commons.Color.foreground : Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.7)
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
      font.bold: look.chosen
      horizontalAlignment: Text.AlignHCenter
      elide: Text.ElideRight
      textFormat: Text.PlainText
    }

    HoverHandler {
      id: pointer
      cursorShape: Qt.PointingHandCursor
    }
    TapHandler {
      onTapped: {
        look.parent.forceActiveFocus()
        root.pick(look.modelData.name, true)
      }
    }
  }

  // The wordmark, its letters in the text's colour and its spark the accent's.
  component Wordmark: Item {
    id: mark
    readonly property int pixel: Style.space(3)
    property var art: Model.wordmark("")
    width: art.columns * pixel
    height: art.rows * pixel
    Accessible.role: Accessible.Graphic
    Accessible.name: "Nova"

    FileView {
      path: (Quickshell.env("NOVA_PATH") || "/usr/share/nova") + "/wordmark/nova.txt"
      printErrors: false
      onLoaded: mark.art = Model.wordmark(text())
    }
    Repeater {
      model: mark.art.runs
      delegate: Rectangle {
        required property var modelData
        x: modelData.x * mark.pixel
        y: modelData.y * mark.pixel
        width: modelData.length * mark.pixel
        height: mark.pixel
        color: modelData.spark ? Commons.Color.accent : Commons.Color.foreground
      }
    }
  }
}
