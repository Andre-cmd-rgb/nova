import QtQuick
import Quickshell
import qs.Commons
import qs.Ui

// An icon for each of the camera, the microphone and the screen that an app
// uses now, in the bar's urgent colour, and nothing while none is. Its
// tooltip names the apps, and a click opens Settings on Privacy. A recording
// that lights the Microphone widget on this bar shows there alone.
BarWidget {
  id: widget
  widgetId: "nova.privacy"

  readonly property bool micShownThere: Privacy.microphoneLit && bar?.shell?.registry?.inBar("nova.microphone") === true
  readonly property var kinds: ["camera", "microphone", "screen"]
    .filter(kind => (Privacy.using[kind] || []).length > 0 && !(kind === "microphone" && micShownThere))
  readonly property var glyphs: ({ camera: "\u{F0567}", microphone: "\u{F036C}", screen: "\u{F1483}" })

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

        bar: widget.bar
        urgent: true
        glyph: widget.glyphs[modelData]
        tip: Privacy.title(modelData) + ": " + Privacy.names(modelData)

        Accessible.role: Accessible.Button
        Accessible.name: tip

        onClicked: widget.bar.run("nova-settings privacy")
      }
    }
  }
}
