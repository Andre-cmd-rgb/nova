import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "BarModel.js" as BarModel

// One widget's place on a screen's bar. It makes the widget (a plugin's, a
// user's command or QML file, or nothing for an id that is none of these),
// hands it the bar, its id and its settings, and marks it while its panel is
// open. Dragged along the bar, it is put elsewhere (Sections).
//
// The section gives it its width: what the widget asks for, or less for one
// that says how little it can do with (`leastWidth`), or 0 where there is no
// room for it at all, the `vital` ones last.
Item {
  id: slot

  required property Item bar
  required property Item sections
  required property string section
  required property string key

  readonly property string widgetId: key.slice(0, key.lastIndexOf("#"))
  readonly property var entry: bar.entries[key] ?? ({})
  // As text, so that a shell.json saved with the same settings changes
  // nothing here.
  readonly property string settings: JSON.stringify(BarModel.settingsOf(entry))
  readonly property Item widget: holder.item
  readonly property string screenName: sections.screenName

  readonly property bool shows: !!widget && widget.visible
  readonly property real wants: shows ? BarModel.pixels(widget.implicitWidth) : 0
  readonly property real least: shows ? Math.min(wants, BarModel.pixels(widget.leastWidth ?? wants)) : 0
  readonly property bool vital: shows && widget.vital === true
  readonly property bool drawn: shows && visible && width > 0 && height > 0

  // What it is made from, apart from the entry: each save of shell.json has
  // new ones, which would make the widget anew.
  readonly property bool runs: !!entry.exec
  readonly property string file: entry.source ? Util.fileUrl(BarModel.userFile(entry.source, Quickshell.env("HOME"))) : ""
  readonly property Component source: runs ? command
    : file !== "" ? Qt.createComponent(file, Component.PreferSynchronous, slot) : bar.widgets[widgetId]?.component ?? null

  width: sections.fitted.widths[key] ?? 0
  implicitHeight: shows ? widget.implicitHeight : 0
  anchors.verticalCenter: parent?.verticalCenter
  z: drag.active ? 1 : 0
  transform: Translate { x: drag.active ? drag.activeTranslation.x : 0 }

  Component.onCompleted: bar.listSlot(slot, true)
  Component.onDestruction: bar.listSlot(slot, false)
  onSettingsChanged: if (widget && "settings" in widget) widget.settings = JSON.parse(settings)

  Component {
    id: command
    CommandWidget { widgetKey: slot.key }
  }

  Loader {
    id: holder
    anchors.fill: parent
    opacity: slot.width === 0 ? 0 : drag.active ? 0.6 : 1
    enabled: slot.width > 0
    sourceComponent: slot.source
    onLoaded: {
      const given = { bar: slot.bar, widgetId: slot.widgetId, settings: JSON.parse(slot.settings) }
      for (const name in given) {
        if (name in item) item[name] = given[name]
      }
    }
  }

  // The mark of an open panel, under the widget or the part of it that it
  // names (`markUnder`): as wide as the widget says (`markLength`, its words'
  // width) or a little over half of it.
  Rectangle {
    readonly property bool shown: !!slot.widget && slot.bar.popup === slot.widget
    readonly property Item under: slot.widget?.markUnder ?? slot

    x: under && (shown || opacity > 0) ? Math.round(slot.mapFromItem(under, (under.width - width) / 2, 0).x) : 0
    y: parent.height - 2 * height
    width: Math.round(slot.widget?.markLength || Math.max(Style.space(10), (under?.width ?? 0) * 0.55))
    height: Style.space(2)
    radius: height / 2
    color: Commons.Color.accent
    opacity: shown ? 0.9 : 0
    visible: opacity > 0

    Behavior on opacity {
      NumberAnimation { duration: Style.motion.quick; easing.type: Easing.OutCubic }
    }
  }

  // Takes the pointer from the widget only once it has moved as far as a
  // drag does, so that a click stays the widget's.
  DragHandler {
    id: drag
    target: null
    enabled: slot.sections.movable
    acceptedButtons: Qt.LeftButton
    yAxis.enabled: false
    onActiveChanged: active ? slot.sections.take(slot) : slot.sections.drop(slot)
    onCentroidChanged: if (active) slot.sections.follow(centroid.scenePosition)
  }
}
