import QtQuick
import Quickshell
import qs.Commons
import qs.Ui

// A tooltip is one card wherever it shows (Ui/ToolTipFace.qml): a panel's
// (PanelToolTip) and the bar's, which is the card alone in a window of its
// own. The card is as big as its words, the controls' padding and the
// tooltip's border round them; a panel's tooltip adds nothing to it.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  Item {
    PanelToolTip { id: tip; text: "Forget network" }
    PanelToolTip { id: square; text: "Forget network"; square: true }
    ToolTipFace { id: face; text: "Forget network" }
    Text { id: words; text: "Forget network"; font.family: Style.font.family; font.pixelSize: Style.font.bodySmall }
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    check(face.implicitWidth === face.edge.left + Style.spacing.controlPaddingX + words.implicitWidth + Style.spacing.controlPaddingX + face.edge.right
      && face.implicitHeight === face.edge.top + Style.spacing.controlPaddingY + words.implicitHeight + Style.spacing.controlPaddingY + face.edge.bottom,
      "the card: the words, the controls' padding and the border round them")
    check(tip.implicitWidth === face.implicitWidth && tip.implicitHeight === face.implicitHeight,
      "a panel's tooltip is the card's size")
    check(face.radius === Style.cornerRadius && square.contentItem.radius === 0 && square.contentItem.edge.left >= 1,
      "the theme's corners; a square one none, and a border of a pixel at least")
    console.log("DONE")
    Qt.quit()
  }
}
