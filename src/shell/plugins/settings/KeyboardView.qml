import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Ui
import "KeyboardModel.js" as Model

// Keyboard & Mouse, over `nova input`. The first layout is the one each
// session starts with; one without Latin letters gets US ahead of it, so
// that Nova's keys work.
Column {
  id: root
  spacing: Style.space(22)

  // `nova input --json`.
  property var info: ({})
  property var run: null
  property Item overlayParent: null

  readonly property var layouts: sent || info.layouts || []
  readonly property var nonLatin: info.nonLatin || []
  readonly property var repeat: info.repeat || ({ delay: 250, rate: 40 })
  readonly property var mouse: info.mouse || ({})
  readonly property var touchpad: info.touchpad || ({})

  // xkb's layouts and their variants, by name.
  property var known: []

  // The layouts as last sent, which a second change before the state is read
  // back builds on. Dropped once the state has them, or after three seconds
  // without (a change refused).
  property var sent: null

  function setLayouts(list) {
    var next = Model.ahead(list, nonLatin)
    if (next.length === 0) return
    sent = next
    settle.restart()
    run(["nova-input", "layouts"].concat(next), null)
  }

  onInfoChanged: if (sent && JSON.stringify(info.layouts || []) === JSON.stringify(sent)) sent = null

  Timer {
    id: settle
    interval: 3000
    onTriggered: root.sent = null
  }

  FileView {
    path: "/usr/share/X11/xkb/rules/evdev.lst"
    printErrors: false
    onLoaded: root.known = Model.layouts(text())
  }

  // A switch: sets <path> as its command does.
  component Setting: Toggle {
    property var argv: []
    property string path: ""
    width: parent ? parent.width : 0
    onClicked: root.run(["nova-input"].concat(argv, checked ? "off" : "on"), { [path]: !checked })
  }

  component Speed: Line {
    id: speedLine
    property string device: ""
    property real speed: 0
    label: "Speed"
    detail: Model.speedText(slider.knobAt / 10)
    LevelSlider {
      id: slider
      width: Style.space(220)
      from: -10
      to: 10
      wheelStep: 1
      whole: true
      notches: 3
      value: Math.round(speedLine.speed * 10)
      onLetGo: at => root.run(["nova-input", "speed", speedLine.device, String(Math.round(at) / 10)], { [speedLine.device + ".speed"]: Math.round(at) / 10 })
    }
  }

  Section {
    title: "KEYBOARD LAYOUTS"

    Repeater {
      model: root.layouts
      delegate: Line {
        id: row
        required property string modelData
        required property int index
        label: Model.nameOf(root.known, modelData)

        Row {
          spacing: Style.space(8)
          visible: root.layouts.length > 1
          Button {
            anchors.verticalCenter: parent.verticalCenter
            iconText: "\u{F0143}"
            tooltipText: "Move up"
            bordered: true
            tabStop: true
            enabled: row.index > 0
            opacity: enabled ? 1 : 0.4
            onClicked: root.setLayouts(Model.moved(root.layouts, row.index, -1))
          }
          Button {
            anchors.verticalCenter: parent.verticalCenter
            iconText: "\u{F0140}"
            tooltipText: "Move down"
            bordered: true
            tabStop: true
            enabled: row.index < root.layouts.length - 1
            opacity: enabled ? 1 : 0.4
            onClicked: root.setLayouts(Model.moved(root.layouts, row.index, 1))
          }
          Button {
            anchors.verticalCenter: parent.verticalCenter
            text: "Remove"
            bordered: true
            tabStop: true
            onClicked: root.setLayouts(Model.moved(root.layouts, row.index, 0))
          }
        }
      }
    }

    Line {
      visible: root.layouts.length > 1
      label: "Next layout"
      Dropdown {
        options: Model.switches(root.info.switch)
        value: root.info.switch || "none"
        onChanged: value => { if (value !== "other" && value !== root.info.switch) root.run(["nova-input", "switch", value], { switch: value }) }
      }
    }

    // xkb takes four at most.
    footer: Button {
      anchors.right: parent.right
      text: "Add Layout…"
      bordered: true
      tabStop: true
      visible: Model.room(root.layouts, root.nonLatin) > 0
      onClicked: sheet.open()
    }
  }

  Section {
    title: "KEYS"

    Line {
      label: "Caps Lock key"
      Dropdown {
        options: Model.caps(root.info.caps)
        value: root.info.caps || "caps-lock"
        onChanged: value => { if (value !== "other" && value !== root.info.caps) root.run(["nova-input", "caps", value], { caps: value }) }
      }
    }

    // Each of the two sends the other where its knob is, not as the state
    // had it, which is read back only once every change has run.
    Line {
      label: "Delay until repeat"
      detail: delay.knobAt * 50 + " ms"
      LevelSlider {
        id: delay
        width: Style.space(220)
        from: 3
        to: 20
        wheelStep: 1
        whole: true
        value: Math.round(Number(root.repeat.delay) / 50)
        onLetGo: at => root.run(["nova-input", "repeat", String(Math.round(at) * 50), String(Math.round(rate.knobAt))],
          { "repeat.delay": Math.round(at) * 50, "repeat.rate": Math.round(rate.knobAt) })
      }
    }

    Line {
      label: "Repeat rate"
      detail: rate.knobAt + " per second"
      LevelSlider {
        id: rate
        width: Style.space(220)
        from: 10
        to: 60
        wheelStep: 5
        whole: true
        value: Number(root.repeat.rate)
        onLetGo: at => root.run(["nova-input", "repeat", String(delay.knobAt === delay.value ? root.repeat.delay : Math.round(delay.knobAt) * 50), String(Math.round(at))],
          { "repeat.rate": Math.round(at) })
      }
    }
  }

  Section {
    title: "MOUSE"

    Speed {
      device: "mouse"
      speed: root.mouse.speed || 0
    }

    Setting {
      label: "Pointer acceleration"
      checked: root.mouse.acceleration !== false
      argv: ["acceleration"]
      path: "mouse.acceleration"
    }

    Setting {
      label: "Natural scrolling"
      checked: root.mouse.natural === true
      argv: ["natural-scroll", "mouse"]
      path: "mouse.natural"
    }

    Line {
      label: "Primary button"
      ButtonGroup {
        options: [{ value: "left", label: "Left" }, { value: "right", label: "Right" }]
        value: root.mouse.leftHanded === true ? "right" : "left"
        onChanged: side => { if (side !== value) root.run(["nova-input", "primary-button", side], { "mouse.leftHanded": side === "right" }) }
      }
    }
  }

  Section {
    title: "TOUCHPAD"
    visible: !!root.info.touchpad

    Speed {
      device: "touchpad"
      speed: root.touchpad.speed || 0
    }

    Setting {
      label: "Natural scrolling"
      checked: root.touchpad.natural !== false
      argv: ["natural-scroll", "touchpad"]
      path: "touchpad.natural"
    }

    Setting {
      label: "Tap to click"
      checked: root.touchpad.tap !== false
      argv: ["tap-to-click"]
      path: "touchpad.tap"
    }

    Line {
      label: "Right click"
      ButtonGroup {
        options: [{ value: "two-fingers", label: "Two Fingers" }, { value: "corner", label: "Bottom Right Corner" }]
        value: root.touchpad.corner === true ? "corner" : "two-fingers"
        onChanged: way => { if (way !== value) root.run(["nova-input", "right-click", way], { "touchpad.corner": way === "corner" }) }
      }
    }

    Line {
      label: "Swipe between workspaces"
      visible: typeof root.touchpad.swipe === "number"
      ButtonGroup {
        options: [{ value: "3", label: "Three Fingers" }, { value: "4", label: "Four Fingers" }, { value: "off", label: "Off" }]
        value: root.touchpad.swipe ? String(root.touchpad.swipe) : "off"
        onChanged: fingers => { if (fingers !== value) root.run(["nova-input", "swipe", fingers], { "touchpad.swipe": Number(fingers) || 0 }) }
      }
    }
  }

  KeyboardSheet {
    id: sheet
    parent: root.overlayParent
    anchors.fill: parent
    z: 100
    known: root.known
    chosen: root.layouts
    onPicked: value => root.setLayouts(root.layouts.concat([value]))
  }
}
