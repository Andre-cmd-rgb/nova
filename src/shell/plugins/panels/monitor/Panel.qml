import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Ui
import "../audio/menu"
import "Model.js" as Model

// The displays on the bar: one screen or two as its icon, and the wheel over
// it steps the brightness. A click opens the menu: the focused display's
// brightness, the size of text everywhere, the focused display's scale, and,
// with two displays or more, each one to turn on or off.
Panel {
  id: display
  widgetId: "nova.monitor"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // ------------------------------------------------------------ the displays

  property var outputs: []
  readonly property var focused: outputs.find(output => output.focused) || null
  readonly property int lightCount: outputs.filter(output => output.enabled).length

  // Asked as the menu opens, and as Hyprland says something changed.
  Process {
    id: probe
    property bool again: false
    command: ["hyprctl", "monitors", "all", "-j"]
    stdout: StdioCollector { onStreamFinished: display.take(text) }
    onExited: {
      if (!again) return
      again = false
      Qt.callLater(display.refresh)
    }
  }

  function refresh() {
    if (probe.running) probe.again = true
    else probe.running = true
  }

  function take(text) {
    const found = Model.readDisplays(text)
    if (found.length > 0) outputs = found
    findLight()
  }

  Connections {
    target: Hyprland
    enabled: display.opened
    function onRawEvent(event) {
      if (/^(monitoradded|monitorremoved|focusedmon|configreloaded)$/.test(event.name)) display.refresh()
    }
  }

  // One change at a time, and the displays read again after it.
  Process {
    id: changer
    onRunningChanged: if (!running) display.refresh()
  }

  function change(command) {
    if (!changer.running) changer.exec(command)
  }

  // Hyprland's Lua config turns `hyprctl keyword` away, so a display goes on
  // or off through a call of its own. The last one on stays on.
  function flip(output) {
    if (output && !(output.enabled && lightCount <= 1)) change(["hyprctl", "eval", Model.displayCall(output.name, output.enabled)])
  }

  // ----------------------------------------------------------- the brightness

  // The focused display's light: the laptop panel's, or a monitor's, which
  // the keys' service has (Backlight.qml, DdcDisplay.qml).
  readonly property var keysService: bar && bar.shell ? bar.shell.serviceFor("nova.keys") : null
  property var light: null
  readonly property int level: light ? light.level : -1
  readonly property bool dimmable: !!light && light.reachable

  function findLight() {
    light = focused && keysService ? keysService.light(focused.name) : null
    if (opened && light) light.read()
  }

  // A monitor whose last change was lost is asked where it is, or the slider
  // would wait for a key to ask it.
  onLevelChanged: if (opened && level < 0 && light) Qt.callLater(() => light?.read())

  function setLevel(percent) {
    if (light) light.set(Math.max(1, Math.min(100, Math.round(percent))))
  }

  property real wheelLeft: 0

  function wheeled(delta) {
    const turn = Util.wheelSteps(wheelLeft, delta)
    wheelLeft = turn.remainder
    for (let i = 0; keysService && i < Math.abs(turn.steps); i++) keysService.stepBrightness(turn.steps > 0 ? "up" : "down")
  }

  // `nova-shell nova.monitor brightness <percent>` and `state`.
  function brightnessIpc(value) {
    const percent = parseInt(value, 10)
    if (isNaN(percent)) return "error: not a number: " + value
    // The display focused now: the menu's was found when it was last open.
    light = keysService ? keysService.light(keysService.target()) : null
    if (!light) return "error: this display's brightness is set with its own buttons"
    setLevel(percent)
    return "ok"
  }

  function stateIpc() {
    return JSON.stringify({ brightness: level, displays: outputs })
  }

  // ------------------------------------------------------------ the text size

  // The slider's stops, in pixels; nova-display-text-size takes any size from
  // 9 to 20.
  readonly property var sizes: [9, 10, 11, 12, 14, 16, 20]
  // The size asked for, shown until Style has it from the file the command
  // writes; 0 while it follows Style.
  property int sizeAsked: 0
  readonly property int size: sizeAsked || Style.fontBaseSize

  function setSize(stop) {
    const asked = sizes[Math.max(0, Math.min(sizes.length - 1, stop))]
    if (asked === size) return
    sizeAsked = asked
    if (!sizer.running) sizer.exec(["nova-display-text-size", String(sizeAsked)])
    else sizer.again = true
    holdPointer()
  }

  Process {
    id: sizer
    property bool again: false
    onExited: code => { if (code !== 0 && !again) display.sizeAsked = 0 }
    onRunningChanged: {
      if (running || !again) return
      again = false
      exec(["nova-display-text-size", String(display.sizeAsked)])
    }
  }

  // A new size moves the rows under a still pointer, which must not take the
  // cursor off the slider.
  function holdPointer() {
    cursor.still = true
    pointerBack.restart()
  }

  readonly property int baseSize: Style.fontBaseSize
  onBaseSizeChanged: {
    holdPointer()
    // One still on its way stands until it is there.
    if (baseSize === sizeAsked || !sizer.running) sizeAsked = 0
  }

  Timer { id: pointerBack; interval: 300; onTriggered: cursor.still = false }

  // ---------------------------------------------------------------- the scale

  // The scales offered, as the focused display takes them: Settings →
  // Displays' list and the scale keys', which a test holds to the same.
  readonly property var presets: ["1", "1.25", "1.5", "1.6", "2", "2.5", "3"]
  readonly property var scales: focused ? Model.scalesFor(Model.roomyScales(presets, focused.width, focused.height), focused.width, focused.height) : []

  function scaleLabel(scale) {
    return Math.round(Model.snapScale(scale, focused.width, focused.height) * 100) + "%"
  }

  // ------------------------------------------------------------- the cursor

  MenuCursor {
    id: cursor
    stops: [].concat(dimmable ? "brightness" : [], "text", display.scales.length > 1 ? "scale" : [],
      display.outputs.length > 1 ? display.outputs.map((output, i) => "display " + i) : [])
  }

  onOpenedChanged: {
    if (!opened) return
    refresh()
    findLight()
    scaleGrid.start()
    cursor.start("brightness")
  }

  // ----------------------------------------------------------------- the bar

  BarIcon {
    id: button
    anchors.fill: parent
    bar: display.bar
    glyph: Model.screensIcon(Quickshell.screens.length)
    onClicked: display.toggle()
    onScrolled: delta => display.wheeled(delta)
    Accessible.name: "Displays"
  }

  // ---------------------------------------------------------------- the menu

  QuickMenu {
    id: card
    widget: button
    host: display
    cursor: cursor
    onMoved: dx => {
      if (cursor.at === "brightness" && display.level >= 0) display.setLevel(display.level + dx * 5)
      else if (cursor.at === "text") display.setSize(Model.nearestStop(display.sizes, display.size) + dx)
      else if (cursor.at === "scale") scaleGrid.step(dx)
    }
    onPressed: {
      if (cursor.at === "scale") scaleGrid.picked(scaleGrid.at)
      else if (cursor.at.startsWith("display")) display.flip(display.outputs[Number(cursor.at.split(" ")[1])])
    }

    PanelHeader {
      glyph: Model.screensIcon(display.outputs.length)
      title: display.outputs.length > 1 ? "Displays" : "Display"
      note: !display.focused ? "" : display.light && !display.light.reachable ? "Set its brightness with its own buttons" : display.focused.label
      ink: display.ink
    }

    MenuSection {
      visible: display.dimmable
      title: "Brightness"
      reading: lightRow.held ? Math.round(lightRow.knobAt) + "%" : display.level >= 0 ? display.level + "%" : "Asking the display…"

      SliderRow {
        id: lightRow
        menu: card
        place: "brightness"
        label: "Brightness"
        enabled: display.level >= 0
        quiet: !enabled
        from: 1
        to: 100
        wheelStep: 5
        whole: true
        value: Math.max(1, display.level)
        onDragged: at => display.setLevel(at)
      }
    }

    MenuSection {
      title: "Text size"
      reading: (sizeRow.held ? display.sizes[Math.round(sizeRow.knobAt)] : display.size) + " px"

      SliderRow {
        id: sizeRow
        menu: card
        place: "text"
        label: "Text size"
        from: 0
        to: display.sizes.length - 1
        notches: display.sizes.length
        wheelStep: 1
        whole: true
        value: Model.nearestStop(display.sizes, display.size)
        onLetGo: at => display.setSize(Math.round(at))
      }
    }

    // The focused display's, named when there are more.
    MenuSection {
      visible: display.scales.length > 1
      title: "Scale"
      reading: display.lightCount > 1 && display.focused ? display.focused.label : ""

      ChoiceGrid {
        id: scaleGrid
        menu: card
        place: "scale"
        choices: display.scales.map(scale => ({ text: display.scaleLabel(scale) }))
        chosen: display.focused ? Model.scaleIndex(display.scales, display.focused.scale, display.focused.width, display.focused.height) : -1
        onPicked: index => display.change(["nova-hyprland-monitor-scaling", display.scales[index]])
      }
    }

    MenuSection {
      visible: display.outputs.length > 1
      title: "Turn on or off"

      Repeater {
        model: display.outputs.length > 1 ? display.outputs : []

        ChoiceRow {
          required property var modelData
          required property int index
          menu: card
          place: "display " + index
          several: true
          icon: Model.screensIcon(1)
          text: modelData.label
          note: modelData.label === modelData.name ? "" : modelData.name
          chosen: modelData.enabled
          // The last one on stays on.
          enabled: !modelData.enabled || display.lightCount > 1
          opacity: enabled ? 1 : Style.disabledOpacity
          onClicked: display.flip(modelData)
        }
      }
    }
  }
}
