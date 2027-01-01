import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "DisplaysModel.js" as Model

// Displays, over `nova monitor`: the arrangement, dragged into place, and the
// settings of the display chosen in it. A change that could leave a display
// black goes back by itself unless it is kept.
Column {
  id: root
  spacing: Style.space(22)

  // `nova monitor list --json`.
  property var info: ({})
  property var run: null
  property Item overlayParent: null

  readonly property var displays: info.displays || []
  readonly property var pending: info.pending || null
  readonly property var labels: Model.labels(displays)
  readonly property var boxes: Model.arranged(displays)
  // Whether `nova monitor` takes a display anywhere, or only in line with
  // another's edge.
  readonly property bool free: info.arrange === true

  // The display whose settings show.
  property string chosen: ""
  readonly property var d: Model.pick(displays, chosen) || ({})
  readonly property bool on: d.enabled === true
  readonly property int onCount: displays.filter(one => one.enabled).length

  function set(setting, values, changes) {
    run(["nova-monitor", "set", d.name, setting].concat(values || []), changes || null)
  }

  // A change that leaves every display readable: kept, with no question.
  function setKept(setting, values, changes) {
    set(setting, values, changes)
    keep()
  }

  function keep() {
    if (pending === null) run(["nova-monitor", "keep"], null)
  }

  // Settings reads the page again after each command. Its own reread() fails
  // a view that asks for it, as long as there is an OldViews.js.
  function look() {
    run(["true"], null)
  }

  // Display <name> where <landing> has it (DisplaysModel.land).
  function place(name, landing) {
    if (!landing || !landing.places) return
    const changes = {}
    displays.forEach((one, i) => {
      if (!landing.places[one.name]) return
      changes["displays." + i + ".x"] = landing.places[one.name].x
      changes["displays." + i + ".y"] = landing.places[one.name].y
    })
    run(free ? ["nova-monitor", "arrange"].concat(Object.keys(landing.places).map(one => one + "=" + landing.places[one].x + "x" + landing.places[one].y))
      : ["nova-monitor", "set", name, "position", landing.where, landing.other], changes)
    keep()
  }

  // Hyprland never leaves one display over another: a listing that has them
  // so was read between two, and is read again before it is drawn.
  readonly property bool clash: Model.anyOver(boxes)
  property int looks: 0
  onClashChanged: looks = 0
  Timer {
    interval: 1000
    repeat: true
    running: root.clash && root.looks < 2
    onTriggered: {
      root.looks += 1
      if (root.looks === 1) root.look()
    }
  }

  // ---- "Keep these display settings?"

  property real now: Date.now()
  onPendingChanged: now = Date.now()
  Timer {
    interval: 1000
    repeat: true
    running: root.pending !== null
    onTriggered: {
      const was = root.now
      root.now = Date.now()
      // It went back by itself, and its reload of Hyprland is over.
      const over = root.pending.until * 1000 + 1000
      if (was <= over && root.now > over) root.look()
    }
  }

  SettingsSheet {
    id: question
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    opened: root.visible && root.pending !== null
    onOpenedChanged: if (opened) goBack.forceActiveFocus()
    onCanceled: root.run(["nova-monitor", "revert"], { pending: null })

    Text {
      width: parent.width
      text: "Keep these display settings?"
      textFormat: Text.PlainText
      wrapMode: Text.WordWrap
      color: Commons.Color.foreground
      font.family: Style.font.family
      font.pixelSize: Style.font.title
    }
    Caption {
      width: parent.width
      text: root.pending ? Model.countdown(Model.secondsLeft(root.pending.until, root.now)) : ""
    }
    Row {
      anchors.right: parent.right
      spacing: Style.space(8)
      Button { id: goBack; text: "Go back"; bordered: true; tabStop: true; onClicked: question.canceled() }
      Button { text: "Keep"; bordered: true; tabStop: true; onClicked: root.run(["nova-monitor", "keep"], { pending: null }) }
    }
  }

  // ---- the lid: what closing it does, "" where there is none to close

  property string lid: ""
  onInfoChanged: if ((info.displays || []).some(one => one.internal)) lidReader.running = true
  Process {
    id: lidReader
    command: ["nova-power-lid"]
    stdout: StdioCollector { onStreamFinished: root.lid = text.trim() }
  }

  // ---- what shows

  Caption {
    width: parent.width
    // Not where they could not be read, which the page says.
    visible: root.info.displays !== undefined && root.displays.length === 0
    text: "No displays found"
  }

  Section {
    title: "ARRANGEMENT"
    visible: root.boxes.length > 1

    Item {
      id: desk

      // The display under the hand, where it is, and where it would land.
      property string held: ""
      property var landing: null
      // How the boxes are drawn: still while one is held.
      property var still: null
      readonly property var view: still || Model.fit(root.boxes, width, height)
      readonly property bool drawn: !root.clash || root.looks > 1

      function hold(name) {
        still = name === "" ? null : Model.fit(root.boxes, width, height, name)
        held = name
        landing = null
      }

      // Unplugged with the hand on it.
      Connections {
        target: root
        function onBoxesChanged() { if (!root.boxes.some(one => one.name === desk.held)) desk.hold("") }
      }

      width: parent.width
      height: Style.space(240)

      Caption {
        anchors.centerIn: parent
        visible: !desk.drawn
        text: "Loading the displays…"
      }

      Repeater {
        model: ScriptModel { values: desk.drawn ? root.boxes.map(one => one.name) : [] }

        delegate: CursorSurface {
          id: box
          required property string modelData
          readonly property var at: root.boxes.find(one => one.name === modelData) || ({ x: 0, y: 0, w: 0, h: 0 })
          readonly property var display: root.displays.find(one => one.name === modelData) || ({})
          readonly property string port: " (" + modelData + ")"
          readonly property string title: root.labels[modelData] || ""
          readonly property bool isHeld: desk.held === modelData
          readonly property bool isChosen: root.d.name === modelData
          // Where in it the hand took hold, as a share of it, and where the
          // hand is.
          property point grip: Qt.point(0, 0)
          property point hand: Qt.point(0, 0)
          // It glides to a new place and size, but not to its first, nor
          // behind the hand.
          property bool shown: false
          property bool glides: false
          Timer { running: true; interval: 50; onTriggered: box.shown = box.glides = true }

          // A hair apart, so that two edge to edge read as two.
          x: isHeld ? Math.max(0, Math.min(desk.width - width, hand.x - grip.x * width)) : desk.view.x + at.x * desk.view.scale + 1
          y: isHeld ? Math.max(0, Math.min(desk.height - height, hand.y - grip.y * height)) : desk.view.y + at.y * desk.view.scale + 1
          z: isHeld ? 2 : 1
          width: Math.max(2, at.w * desk.view.scale - 2)
          height: Math.max(2, at.h * desk.view.scale - 2)
          radius: Style.smallRadius
          opacity: isHeld ? 0.8 : 1
          restColor: Qt.alpha(Commons.Color.foreground, 0.08)
          fillState: activeFocus ? "focus" : isChosen ? "selected" : pointer.containsMouse ? "hover-cursor" : ""
          edgeState: activeFocus ? "focus" : isChosen ? "selected" : "normal"
          fade: Style.motion.quick
          Behavior on x { enabled: box.glides; NumberAnimation { duration: Style.motion.pop; easing.type: Easing.OutCubic } }
          Behavior on y { enabled: box.glides; NumberAnimation { duration: Style.motion.pop; easing.type: Easing.OutCubic } }
          Behavior on width { enabled: box.shown; NumberAnimation { duration: Style.motion.pop; easing.type: Easing.OutCubic } }
          Behavior on height { enabled: box.shown; NumberAnimation { duration: Style.motion.pop; easing.type: Easing.OutCubic } }

          activeFocusOnTab: true
          Accessible.role: Accessible.Button
          Accessible.name: title + (isChosen ? ", chosen" : "")
          Accessible.description: "The arrow keys move it"
          Keys.onPressed: event => {
            const where = { [Qt.Key_Left]: "left-of", [Qt.Key_Right]: "right-of", [Qt.Key_Up]: "above", [Qt.Key_Down]: "below" }[event.key]
            if (where) root.place(modelData, Model.moved(root.boxes, modelData, where, root.free))
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) root.chosen = modelData
            else return
            event.accepted = true
          }

          Column {
            anchors.centerIn: parent
            width: parent.width - Style.space(8)
            spacing: Style.space(2)
            Text {
              width: parent.width
              text: box.title.replace(box.port, "")
              textFormat: Text.PlainText
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.Wrap
              maximumLineCount: box.height < Style.space(46) ? 1 : 2
              elide: Text.ElideRight
              color: Commons.Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
            }
            Caption {
              width: parent.width
              visible: text !== ""
              text: [box.title.endsWith(box.port) ? box.modelData : "", box.display.main === true ? "Main" : ""].filter(Boolean).join("  ·  ")
              horizontalAlignment: Text.AlignHCenter
            }
          }

          MouseArea {
            id: pointer
            anchors.fill: parent
            hoverEnabled: true
            preventStealing: true
            cursorShape: box.isHeld ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            onPressed: mouse => box.grip = Qt.point(mouse.x / width, mouse.y / height)
            onPositionChanged: mouse => {
              if (!pressed) return
              if (!box.isHeld && Math.abs(mouse.x - box.grip.x * width) + Math.abs(mouse.y - box.grip.y * height) < Style.space(6)) return
              box.hand = mapToItem(desk, mouse.x, mouse.y)
              if (!box.isHeld) {
                box.glides = false
                desk.hold(box.modelData)
              }
              desk.landing = Model.land(root.boxes, box.modelData, (box.hand.x - desk.view.x) / desk.view.scale - box.grip.x * box.at.w,
                (box.hand.y - desk.view.y) / desk.view.scale - box.grip.y * box.at.h, root.free)
            }
            onReleased: {
              root.chosen = box.modelData
              box.forceActiveFocus()
              letGo(desk.landing)
            }
            onCanceled: letGo(null)

            function letGo(landing) {
              if (!box.isHeld) return
              box.glides = true
              root.place(box.modelData, landing)
              desk.hold("")
            }
          }
        }
      }

      // Where the one held lands.
      Rectangle {
        readonly property var at: root.boxes.find(one => one.name === desk.held) || null
        visible: desk.landing !== null && at !== null
        x: visible ? desk.view.x + desk.landing.x * desk.view.scale + 1 : 0
        y: visible ? desk.view.y + desk.landing.y * desk.view.scale + 1 : 0
        width: at ? at.w * desk.view.scale - 2 : 0
        height: at ? at.h * desk.view.scale - 2 : 0
        radius: Style.smallRadius
        color: Qt.alpha(Commons.Color.accent, 0.12)
        border.width: 1
        border.color: Qt.alpha(Commons.Color.accent, 0.6)
      }
    }
  }

  Section {
    title: root.displays.length > 1 ? "SETTINGS" : (root.labels[root.d.name] || "").toUpperCase()
    visible: root.displays.length > 0

    ListRow {
      label: "Display"
      visible: root.displays.length > 1
      Dropdown {
        options: root.displays.map(one => ({ value: one.name, label: root.labels[one.name] }))
        value: root.d.name || ""
        onChanged: value => root.chosen = value
      }
    }

    Toggle {
      width: parent.width
      // Never the only one on.
      visible: root.displays.length > 1 && !(root.on && root.onCount === 1)
      label: "Use this display"
      checked: root.on
      onClicked: root.set(checked ? "off" : "on")
    }

    ListRow {
      label: "Use as"
      visible: root.on && root.onCount > 1 && typeof root.d.mirror === "string"
      Dropdown {
        options: Model.uses(root.displays, root.d, root.labels)
        value: root.d.mirror || (root.d.main ? "main" : "off")
        onChanged: use => {
          if (use === value) return
          if (use !== "main" || root.d.main) root.set("mirror", [use === "main" ? "off" : use])
          else root.set("main", [], root.displays.reduce((all, one, i) => Object.assign(all, { ["displays." + i + ".main"]: one === root.d }), {}))
        }
      }
    }

    ListRow {
      label: "Resolution"
      visible: root.on
      Dropdown {
        options: Model.resolutions(root.d.modes)
        value: root.d.width + "x" + root.d.height
        onChanged: value => {
          const mode = Model.modeAt(root.d.modes, value, root.d.refresh)
          if (mode !== "" && value !== root.d.width + "x" + root.d.height) root.set("mode", [mode])
        }
      }
    }

    ListRow {
      id: rate
      readonly property var rates: Model.rates(root.d.modes, root.d.width + "x" + root.d.height)
      label: "Refresh rate"
      visible: root.on
      detail: rates.length < 2 ? Model.hz(root.d.refresh || 0) : ""
      Dropdown {
        visible: rate.rates.length > 1
        options: rate.rates
        value: Model.rateValue(root.d.modes, root.d.width + "x" + root.d.height, root.d.refresh)
        onChanged: mode => { if (mode !== value) root.set("mode", [mode]) }
      }
    }

    ListRow {
      label: "Variable refresh rate"
      visible: root.on && typeof root.d.vrr === "string"
      ButtonGroup {
        options: Model.vrrs
        value: root.d.vrr || ""
        onChanged: when => { if (when !== value) root.set("vrr", [when]) }
      }
    }

    ListRow {
      label: "Scale"
      visible: root.on && !root.d.mirrorOf
      detail: "Looks like " + root.d.logicalWidth + "\u00a0×\u00a0" + root.d.logicalHeight
      ButtonGroup {
        options: Model.scaleOptions(root.d.scales, root.d.scale)
        value: Model.scaleValue(root.d.scales, root.d.scale)
        onChanged: scale => { if (scale !== value) root.setKept("scale", [scale], { ["displays." + root.displays.indexOf(root.d) + ".scale"]: Number(scale) }) }
      }
    }

    ListRow {
      label: "Rotation"
      visible: root.on
      ButtonGroup {
        options: Model.rotations
        value: Model.rotation(root.d.transform)
        onChanged: turn => { if (turn !== value) root.set("rotate", [turn]) }
      }
    }

    ListRow {
      label: "Closing the lid, plugged in"
      visible: root.d.internal === true && (root.lid === "sleep" || root.lid === "lock")
      ButtonGroup {
        options: [{ value: "sleep", label: "Sleep" }, { value: "lock", label: "Lock, keep running" }]
        value: root.lid
        onChanged: does => {
          if (does === value) return
          root.lid = does
          root.run(["nova-power-lid", does], null)
        }
      }
    }

    footer: Button {
      anchors.right: parent.right
      visible: root.d.saved === true
      text: "Restore defaults"
      bordered: true
      tabStop: true
      onClicked: root.run(["nova-monitor", "reset", root.d.name], null)
    }
  }
}
