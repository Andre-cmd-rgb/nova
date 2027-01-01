import QtQuick
import qs.Commons

// What everything the bar places is built on. The bar hands each:
//   bar       the Bar it sits in, with its colours and run()
//   widgetId  its id in the layout
//   settings  its own entry in the layout in shell.json
//
// Each screen's bar has a copy of every widget, so the work behind one is a
// service's: the widget names it in <sharedId>, finds it as <shared>, and holds
// it while the copy lives. A service rests while none holds it.
Item {
  id: widget

  property QtObject bar: null
  property string widgetId: ""
  property var settings: ({})

  readonly property int thickness: bar?.thickness ?? Style.bar.sizeHorizontal

  // The entry's <name>, or <fallback> where it has none or null.
  function setting(name, fallback) {
    return settings?.[name] ?? fallback
  }

  property string sharedId: ""
  readonly property var shared: sharedId !== "" && bar && bar.shell && typeof bar.shell.serviceFor === "function"
    ? bar.shell.serviceFor(sharedId) : null

  property ServiceHold sharedHold: ServiceHold {
    service: widget.shared
    holder: widget
  }
}
