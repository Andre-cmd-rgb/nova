import QtQuick
import Quickshell
import qs.Commons
import qs.Ui

// A tooltip is one card wherever it shows: a panel's (PanelToolTip) is as big
// as the bar's (ToolTipFace, in a window of its own), and both as big as
// their words and the card's padding.
ShellRoot {
  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Item {
    PanelToolTip { id: tip; text: "Forget network" }
    ToolTipFace { id: face; text: "Forget network" }
    Text { id: words; text: "Forget network"; font.family: Style.font.family; font.pixelSize: Style.font.bodySmall }
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    check(face.implicitWidth === 2 * (face.edge.left + Style.spacing.md) + words.implicitWidth
      && face.implicitHeight === 2 * (face.edge.top + Style.spacing.xs) + words.implicitHeight,
      "the card: its words, the padding and the border round them")
    check(tip.implicitWidth === face.implicitWidth && tip.implicitHeight === face.implicitHeight, "a panel's tooltip is the card's size")
    console.log("DONE")
    Qt.quit()
  }
}
