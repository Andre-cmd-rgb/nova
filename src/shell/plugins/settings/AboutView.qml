import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Settings' About: this computer, and the versions of what runs on it.
// Copy details puts them on the clipboard for a bug report, without the
// computer's name or anything else of the user's.
Column {
  id: root

  property var info: ({})

  readonly property var packages: info.packages || ({})
  // A release's own name: 2.0.0rc.1 is 2.0.0-rc.1.
  readonly property string nova: String(info.version || "").replace(/(\d)([a-z])/, "$1-$2")
  readonly property string system: [info.system, info.updated ? "updated " + day(info.updated) : ""].filter(Boolean).join(", ")
  readonly property string graphics: (info.gpu || []).join(", ")

  spacing: Style.spacing.huge

  function day(date) {
    return new Date(date + "T12:00").toLocaleDateString(Qt.locale(), "d MMMM yyyy")
  }

  // Memory as the box says it: 31 GiB there on a computer of 32 GB.
  function memory(bytes) {
    const gib = Number(bytes || 0) / 1073741824
    if (gib <= 0) return ""
    const whole = Math.pow(2, Math.round(Math.log2(gib)))
    return (Math.abs(gib - whole) / whole < 0.1 ? whole : Math.round(gib)) + " GB"
  }

  // A disk as its maker counts, in powers of ten.
  function disk(bytes) {
    const gb = Number(bytes || 0) / 1e9
    return gb >= 1000 ? (gb / 1000).toFixed(1) + " TB" : Math.round(gb) + " GB"
  }

  function details() {
    return [
      "Nova: " + nova,
      "System: " + [info.system, info.updated ? "updated " + info.updated : "", "Linux " + info.kernel].filter(Boolean).join(", "),
      "Desktop: " + Object.keys(packages).map(name => name + " " + packages[name]).join(", "),
      "Computer: " + info.computer,
      "Processor: " + info.cpu,
      "Graphics: " + graphics,
      "Memory: " + memory(info.memory)
    ].join("\n")
  }

  component Fact: ListRow {
    id: fact
    property string value: ""
    visible: value !== ""
    Text {
      // On its own line where it is long, and more than one where it must.
      width: Math.min(implicitWidth, fact.width - 2 * Style.spacing.rowPaddingX)
      wrapMode: Text.Wrap
      horizontalAlignment: Text.AlignRight
      text: fact.value
      color: Commons.Color.quieter(Commons.Color.foreground, Commons.Color.background, 0.75)
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      textFormat: Text.PlainText
    }
  }

  Section {
    title: "THIS COMPUTER"
    Fact { label: "Computer"; value: root.info.computer || "" }
    Fact { label: "Processor"; value: root.info.cpu || "" }
    Fact { label: "Graphics"; value: root.graphics }
    Fact { label: "Memory"; value: root.memory(root.info.memory) }
    Fact { label: "Storage"; value: root.info.disk ? root.disk(root.info.disk.size) + ", " + root.disk(root.info.disk.free) + " free" : "" }
    Fact { label: "Name"; value: root.info.hostname || "" }
  }

  Section {
    title: "SOFTWARE"
    Fact { label: "Nova"; value: root.nova }
    Fact { label: "System"; value: root.system }
    Fact { label: "Kernel"; value: root.info.kernel || "" }
    Fact { label: "Hyprland"; value: root.packages.hyprland || "" }
    footer: Button {
      anchors.right: parent.right
      text: copied.running ? "Copied" : "Copy details"
      bordered: true
      tabStop: true
      onClicked: {
        Util.execArgv(["wl-copy", "--", root.details()])
        copied.restart()
      }
      Timer { id: copied; interval: 2000 }
    }
  }
}
