import QtQuick
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The bar at the bottom of the screen while something is picked: what for, the
// whole screen at a click, a recording's sound, and under it what to do next.
// Each has a letter too (Capture.qml's key()), as the arrows and TAB go round the
// windows.
BorderSurface {
  id: tools

  required property var picker
  // The widest it may be.
  property real room: 0

  readonly property bool recording: picker.purpose === "record" && picker.can.recording

  padding: Style.spacing.popupPadding
  radius: Style.cornerRadius
  color: Commons.Color.popups.background
  frame: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.surfaceBorderWidth)
  width: sharp(inset.left + content.width + inset.right)
  height: sharp(inset.top + content.height + inset.bottom)

  Accessible.role: Accessible.ToolBar
  Accessible.name: hint.text

  // A click beside its buttons picks nothing.
  MouseArea {
    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.AllButtons
  }

  Column {
    id: content
    x: tools.sharp(tools.inset.left)
    y: tools.sharp(tools.inset.top)
    width: Math.max(buttons.width, Math.min(hint.implicitWidth, tools.room - tools.inset.left - tools.inset.right))
    spacing: Style.spacing.xl

    Flow {
      id: buttons
      readonly property real wanted: Array.prototype.reduce.call(children,
        (sum, item) => item.visible ? sum + item.implicitWidth + spacing : sum, 1 - spacing)
      x: tools.sharp((parent.width - width) / 2)
      width: Math.min(wanted, tools.room - tools.inset.left - tools.inset.right)
      spacing: Style.spacing.md

      ButtonGroup {
        id: purposes
        tabStop: false
        options: [{ value: "screenshot", label: "Screenshot" }, { value: "record", label: "Record" }, { value: "text", label: "Text" }]
        value: tools.picker.purpose
        onChanged: value => tools.picker.purpose = value
      }

      Button {
        visible: tools.picker.purpose === "record" && tools.picker.able
        iconText: tools.picker.sound ? "\u{F057E}" : "\u{F0581}"
        text: "Sound"
        tooltipText: "Record what the computer plays (D)"
        bordered: true
        height: purposes.height
        lit: tools.picker.sound
        onClicked: tools.picker.sound = !tools.picker.sound
      }

      Button {
        visible: tools.picker.purpose === "record" && tools.picker.able
        iconText: tools.picker.microphone ? "\u{F036C}" : "\u{F036D}"
        text: "Microphone"
        tooltipText: "Record the microphone (M)"
        bordered: true
        height: purposes.height
        lit: tools.picker.microphone
        onClicked: tools.picker.microphone = !tools.picker.microphone
      }

      Button {
        visible: tools.picker.able
        iconText: "\u{F0379}"
        text: "Whole screen"
        tooltipText: "Ctrl+Return"
        bordered: true
        height: purposes.height
        onClicked: tools.picker.take(tools.picker.focused)
      }

      Button {
        visible: !tools.picker.able && !tools.recording
        iconText: "\u{F01DA}"
        text: "Install…"
        bordered: true
        height: purposes.height
        onClicked: {
          const wanted = tools.picker.purpose === "record" ? ["gpu-screen-recorder", "The screen recorder"] : ["tesseract-data-eng", "Tesseract"]
          tools.picker.cancel()
          Quickshell.execDetached(["nova-apps-job", "install", wanted[0], wanted[1], "repo", wanted[0]])
        }
      }

      Button {
        visible: tools.recording
        iconText: "\u{F04DB}"
        text: "Stop recording"
        tooltipText: "Alt+Print"
        bordered: true
        height: purposes.height
        onClicked: {
          tools.picker.cancel()
          Quickshell.execDetached(["nova-capture-screenrecording", "--stop-recording"])
        }
      }
    }

    Text {
      id: hint
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.WordWrap
      text: {
        const c = tools.picker
        if (tools.recording) return "A recording is running."
        if (!c.able) return c.purpose === "record" ? "Recording needs gpu-screen-recorder." : "Copying text needs Tesseract, which reads it on this computer alone."
        if (c.purpose === "record") return "Click a window or drag an area to record it. Alt+Print stops the recording."
        return c.purpose === "text" ? "Drag over the words to copy." : "Click a window or drag an area. Esc cancels."
      }
      textFormat: Text.PlainText
      color: Commons.Color.quieter(Commons.Color.popups.text, Commons.Color.popups.background, 0.7)
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }
  }
}
