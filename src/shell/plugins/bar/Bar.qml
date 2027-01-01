import QtQuick
import QtQml.Models
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "BarModel.js" as BarModel

// Nova's bar: one along the top of every screen, with the widgets of
// shell.json's layout in three sections. Every widget is handed this item as
// its `bar`; README.md lists what it may use of it.
//
//   ScreenBar   one screen's bar: its window, its tooltip and its shade
//   Sections    the three sections, fitted to the screen, and moving a widget
//   WidgetSlot  one widget's place
//   SeeThrough  the text colour of a see-through bar, and its shade
//   Tip         the tooltip
//   BarKeys     the bar without a pointer
//   BarIpc      what a command can ask of the widgets
Item {
  id: root

  // ---------------------------------------------------- from the shell

  // { id: { component } }, a widget for each bar-widget plugin that is on.
  property var widgets: ({})
  // The bar's part of shell.json.
  property var config: ({})
  property var shell: null
  // Whether it is on the screens yet.
  property bool shown: true

  // ----------------------------------------------------------- the look

  readonly property int thickness: Style.bar.sizeHorizontal
  // The room between the outermost widgets and the screen's edges.
  readonly property int edge: Style.space(8)
  property string fontFamily: Style.font.family
  property color foreground: Commons.Color.bar.text
  property color background: Commons.Color.bar.background
  property color urgent: Commons.Color.bar.active
  // The text as drawn: in the theme's colour, or on a see-through bar in the
  // one that reads on the background there, over as much shade as it needs.
  property color textColour: seeThrough.shown ? seeThrough.colour : foreground
  readonly property bool textFades: seeThrough.fades
  readonly property bool transparent: seeThrough.shown
  property color shadeColour: seeThrough.shade
  property real shadeStrength: seeThrough.shown ? seeThrough.strength : 0

  component Fade: ColorAnimation { duration: Style.motion.fade; easing.type: Easing.InOutCubic }

  Behavior on textColour { enabled: root.textFades; Fade {} }
  Behavior on shadeColour { enabled: root.textFades; Fade {} }
  Behavior on shadeStrength {
    enabled: root.textFades
    NumberAnimation { duration: Style.motion.fade; easing.type: Easing.InOutCubic }
  }
  Behavior on background { Fade {} }
  Behavior on urgent { Fade {} }

  // The background behind the bar, which a screen may have its own of.
  readonly property var desktops: shell?.serviceFor?.("nova.background") ?? null

  readonly property SeeThrough seeThrough: SeeThrough {
    wanted: root.config?.transparent === true
    thickness: root.thickness
    screens: Array.from(new Set(Quickshell.screens.map(screen => {
      const own = root.desktops ? root.desktops.own[root.desktops.keyOf(screen)] : ""
      return screen.width + "x" + screen.height + (own ? "=" + own : "")
    })))
    text: root.foreground
    backdrop: Commons.Color.background
    early: root.desktops?.reading === true
  }

  // --------------------------------------------------------- the layout

  // { left, center, right }, each a list of { key, entry }; the entries by
  // their keys; and the widget the centre is centred on.
  readonly property var layout: BarModel.keyed(Util.normalizeLayout(config?.layout))
  readonly property var entries: BarModel.byKey(layout)
  readonly property string anchor: BarModel.anchorOf(config?.centerAnchor, layout.center)

  // Runs <command> with bash, and does not wait for it.
  function run(command) {
    if (command) Util.execDetached(command)
  }

  // What the users' own commands last printed, by their widgets' keys: each
  // runs once, whatever the number of screens.
  property var printed: ({})

  Instantiator {
    model: ScriptModel { values: BarModel.commands(root.layout) }

    CommandRun {
      required property string modelData
      job: modelData
      onPrinted: (key, line) => root.printed = Object.assign({}, root.printed, { [key]: line })
    }
  }

  // ------------------------------------------------------------- tucked

  // nova-toggle-bar sets the flag bar-off and says so here. A tucked bar is
  // moved past the screen's edge rather than unmapped: it is back at once,
  // not as a new surface.
  property bool tucked: false

  FileView {
    id: tuckedFlag
    path: Commons.Color.stateHome + "/nova/toggles/bar-off"
    printErrors: false
    onLoaded: root.tucked = true
    onLoadFailed: root.tucked = false
    // Known before the first frame.
    Component.onCompleted: waitForJob()
  }

  IpcHandler {
    target: "nova.bar"

    // A reading under way may have begun before the flag was set.
    function syncHidden(): void {
      tuckedFlag.waitForJob()
      tuckedFlag.reload()
    }

    function keys(): void { root.keys.toggle() }
  }

  BarIpc {
    bar: root
  }

  // ---------------------------------------------------- slots and buttons

  // Every widget's slot on every screen's bar; and every button that takes a
  // click (BarButton lists itself), for a click on the bar under an open
  // panel's surface.
  property var slots: []
  property var buttons: []

  function _listed(list, item, on) {
    const others = list.filter(other => other !== item)
    return on ? others.concat([item]) : others
  }

  function listSlot(slot, on) { slots = _listed(slots, slot, on) }
  function listButton(button, on) { buttons = _listed(buttons, button, on) }

  function inWindow(item, window) {
    return !!item && !!window && item.QsWindow.window === window
  }

  // The button at <x>, <y> of a bar's <window>. The room past the outermost
  // ones is theirs: a corner of the screen is the easiest place to hit.
  function buttonAt(window, x, y) {
    const spot = Math.max(edge, Math.min(window.width - edge - 1, x))
    return buttons.filter(button => button.visible && button.enabled && button.pressable && inWindow(button, window)
      && button.contains(button.mapFromItem(window.contentItem, spot, y))).pop() ?? null
  }

  // A press on <button>, or for null on the bar where there is no widget: an
  // open card of another widget's closes, as it does for a press off the bar.
  // A panel, which can hand over to the next, sees to that itself.
  function pressed(button) {
    if (!popup || "handOver" in popup || !("close" in popup)) return
    for (let at = button; at; at = at.parent) if (at === popup) return
    popup.close()
  }

  // The screen whose copy of a widget a key or a command reaches.
  property string focusedScreen: Hyprland.focusedMonitor?.name ?? ""

  function slotsOf(id) {
    return slots.filter(slot => slot.widgetId === id && slot.widget)
  }

  // Every live copy of a widget, and the one a call reaches.
  function copiesOf(id) {
    return slotsOf(id).map(slot => slot.widget)
  }

  function reached(id) {
    return BarModel.reached(slotsOf(id), focusedScreen)?.widget ?? null
  }

  // ------------------------------------------------------------- panels

  function isPanel(widget) {
    return typeof widget?.open === "function" && typeof widget.close === "function" && widget.opened !== undefined
  }

  // The slots of the panels a section shows, in its order: on one screen's
  // bar, <sections>, or on any.
  function panelsIn(section, sections) {
    return (layout[section] || []).map(item => slots.find(slot => slot.key === item.key && slot.drawn
      && isPanel(slot.widget) && (!sections || slot.sections === sections))).filter(slot => !!slot)
  }

  // The id of a section's <n>th panel, from one, as the keys count them.
  function panelAt(section, n) {
    return panelsIn(section, null)[Math.round(Number(n)) - 1]?.widgetId ?? ""
  }

  // Opens the panel before (<step> below 0) or after <owner>'s on its bar,
  // from the last round to the first. Whether one opened.
  function nextPanel(owner, step) {
    const from = slots.find(slot => slot.widget === owner)
    const panels = from ? panelsIn(from.section, from.sections) : []
    const at = panels.indexOf(from)
    if (at === -1 || panels.length < 2) return false
    panels[(at + panels.length + (step < 0 ? -1 : 1)) % panels.length].widget.open()
    return true
  }

  function panelOf(id) {
    const widget = reached(id)
    return isPanel(widget) ? widget : null
  }

  // The shell's summon, hide and toggle, for the panels that are the bar's.
  // A widget with nothing to show, as the battery's without one, opens none.
  function openPanel(id) {
    const panel = panelOf(id)
    if (!panel?.visible) return false
    panel.open()
    return true
  }

  function closePanel(id) {
    const panel = panelOf(id)
    panel?.close()
    return !!panel
  }

  function panelOpen(id) {
    return panelOf(id)?.opened === true
  }

  // The one card or panel open: one that opens takes the place, and the one
  // there closes. And its PanelSurface: the one there has the keyboard until
  // that has, and passes on to it what is pressed.
  property var popup: null
  property var popupSurface: null

  function claimPopup(key, open, surface) {
    if (!open) {
      if (popup === key) popup = popupSurface = null
      return
    }
    const before = popup
    popup = key
    popupSurface = surface ?? null
    if (!before || before === key) return
    if ("handOver" in before) before.handOver()
    else if ("close" in before) before.close()
  }

  // ------------------------------------------- the pointer and the keys

  readonly property Tip tip: Tip {}
  readonly property BarKeys keys: BarKeys { bar: root }

  // The centre section the pointer is on. Widgets there show what they
  // otherwise hide (the indicators that are off), but not under a card that
  // opens over it (its widget says so with `hidesPeek`). So they do while the
  // keys are on the bar.
  property Item pointedCentre: null

  function peeks(widget) {
    const on = keys.lit ?? pointedCentre
    return !!on && popup?.hidesPeek !== true && inWindow(on, widget.QsWindow.window)
  }

  // ------------------------------------------------------------ screens

  Variants {
    model: Quickshell.screens

    ScreenBar {
      bar: root
    }
  }
}
