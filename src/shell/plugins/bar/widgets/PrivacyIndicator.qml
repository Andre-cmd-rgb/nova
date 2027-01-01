import QtQuick
import Quickshell
import qs.Commons
import qs.Ui

// An icon for each of the camera, the microphone and the screen that an app
// uses now, in the bar's urgent colour, and nothing while none is. Its
// tooltip names the apps, and a click opens Settings on Privacy; on the
// screen's it stops the sharing, and a right click opens Settings. A recording
// that lights the Microphone widget on this bar shows there alone.
BarWidget {
  id: widget
  widgetId: "nova.privacy"

  readonly property bool micShownThere: Privacy.microphoneLit && bar?.shell?.registry?.inBar("nova.microphone") === true
  readonly property var kinds: ["camera", "microphone", "screen"]
    .filter(kind => (Privacy.using[kind] || []).length > 0 && !(kind === "microphone" && micShownThere))
  readonly property var glyphs: ({ camera: "\u{F0567}", microphone: "\u{F036C}", screen: "\u{F1483}" })

  // nova-sessiond tells the app, which then shows that it shares no more.
  readonly property string stop: "busctl --user call org.freedesktop.impl.portal.desktop.nova.sharing"
    + " /org/freedesktop/portal/desktop org.nova.Sharing Stop"

  ServiceHold {
    service: Privacy
    holder: widget
  }

  // An app that looks or listens is shown whatever else has to go.
  readonly property bool vital: true

  visible: kinds.length > 0
  implicitWidth: icons.implicitWidth
  implicitHeight: thickness

  Row {
    id: icons

    Repeater {
      model: ScriptModel { values: widget.kinds }

      BarIcon {
        required property string modelData
        // One that came past nova-sessiond is its app's own to stop.
        readonly property bool stops: modelData === "screen" && Privacy.shares.length > 0

        bar: widget.bar
        urgent: true
        glyph: widget.glyphs[modelData]
        tip: Privacy.title(modelData) + ": " + Privacy.names(modelData) + (stops ? "\nClick to stop" : "")

        Accessible.role: Accessible.Button
        Accessible.name: tip

        onClicked: which => widget.bar.run(stops && which === Qt.LeftButton ? widget.stop : "nova-settings privacy")
      }
    }
  }
}
