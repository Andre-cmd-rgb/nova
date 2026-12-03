import QtQuick
import qs.Commons
import qs.Ui

// What uses the camera, the microphone and the screen, as macOS shows it: an
// icon for each of them that an app uses now, in the bar's urgent colour,
// and nothing at all while none is in use. Its tooltip names the apps
// ("Camera: Firefox"), and a click opens Settings → Privacy. What is in use
// is Commons/Privacy.qml's, which the Microphone widget's light and
// Settings go by too; this holds it while it is on the bar. With the
// Microphone widget on the bar and lit, the microphone is that widget's to
// show; a recording it does not light for (a muted one, or another
// microphone's while the default one is muted) shows here.
BarWidget {
  id: widget
  widgetId: "nova.privacy"

  // The Microphone widget, where it is on this bar and lit, shows the
  // recording itself and names the app: the microphone is shown once, there.
  readonly property bool micWidget: !!bar?.shell?.registry && bar.shell.registry.inBar("nova.microphone")
  readonly property bool micShownThere: micWidget && Privacy.microphoneLit
  // The kinds in use, in a fixed order, so that one coming or going moves
  // the others as little as it can.
  readonly property var kinds: ["camera", "microphone", "screen"]
    .filter(kind => (kind !== "microphone" || !micShownThere) && (Privacy.using[kind] || []).length > 0)
  readonly property var glyphs: ({ camera: "\u{F0567}", microphone: "\u{F036C}", screen: "\u{F1483}" })

  ServiceHold {
    service: Privacy
    holder: widget
  }

  visible: kinds.length > 0
  implicitWidth: visible ? icons.implicitWidth : 0
  implicitHeight: thickness

  Row {
    id: icons
    anchors.verticalCenter: parent.verticalCenter

    Repeater {
      model: widget.kinds

      BarIcon {
        required property string modelData
        bar: widget.bar
        urgent: true
        glyph: widget.glyphs[modelData]
        tip: Privacy.title(modelData) + ": " + Privacy.names(modelData)
        onClicked: widget.bar?.run("nova-settings privacy")
      }
    }
  }
}
