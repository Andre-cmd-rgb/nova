import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "UpdatesModel.js" as Model

// Software Update: everything that waits, from Nova to CachyOS's packages
// and Flathub's apps, and the one update that installs it all (`nova
// update`). The update is a unit of the system's: this page only follows it,
// finds it again when it is opened later, and ends nothing by closing.
//
// What waits is read from the file the bar's mark goes by, so that the two
// never disagree.
Column {
  id: root
  spacing: Style.space(22)

  property var info: ({})
  // An update is through: what Settings shows may be older than it.
  signal finished()
  // Check Now was pressed: the page's firmware is looked for too.
  signal checking()

  // The updates found, and the last line of the update followed.
  property var found: null
  property var progress: null
  property bool began: false
  property bool versions: false
  readonly property bool running: progress !== null && !Model.ended(progress)
  readonly property var summary: Model.summary(found, progress, began, checkProc.running, info.version, clock.date.getTime() / 1000)
  // pacman's own words of a failure, and how to go back; before an update,
  // what is wrong with those that wait.
  readonly property string trouble: running ? "" : progress ? [progress.detail, progress.back].filter(Boolean).join("\n\n")
    : Model.waiting(found).length > 0 && found.error || ""

  Component.onCompleted: {
    look([])
    follow(["--if-running"])
  }

  function look(how) {
    if (checkProc.running) return
    checkProc.command = ["nova-update-check", "--json"].concat(how)
    checkProc.running = true
  }

  function take(text) {
    found = Model.found(text) || found
  }

  function follow(how) {
    if (runProc.running) return
    runProc.command = ["nova-update-run", "--json-progress"].concat(how)
    runProc.running = true
  }

  function hear(line) {
    const said = Model.read(line)
    if (!said || !said.phase) return
    if (!Model.ended(said) && said.phase !== "password") began = true
    progress = said.phase === "cancelled" ? null : said
    if (said.phase !== "done") return
    // What is left is counted again, a moment after.
    found = null
    finished()
  }

  function act(action) {
    if (action === "restart") Util.execArgv(["nova-system-reboot"])
    else if (action === "update") {
      progress = null
      began = false
      follow([])
    } else if (action === "check") {
      look(["--refresh"])
      checking()
    }
  }

  SystemClock { id: clock; precision: SystemClock.Minutes }

  WatchedFile {
    path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/nova/updates.json"
    onLoaded: root.take(text())
  }
  Process {
    id: checkProc
    stdout: StdioCollector { onStreamFinished: root.take(text) }
  }
  Process {
    id: runProc
    stdout: SplitParser { onRead: line => root.hear(line) }
    // Its last line says how the update ended, unless it was killed.
    onRunningChanged: if (!running && root.running) root.progress = { phase: "failed", text: "Its progress can no longer be read." }
  }
  // A small file of each, which says that it is set up.
  FileView { id: snapshots; path: "/usr/share/libalpm/hooks/05-snap-pac-pre.hook"; printErrors: false }
  FileView { id: bootMenu; path: "/usr/share/libalpm/hooks/10-limine-snapper-lock.hook"; printErrors: false }

  Section {
    Line {
      label: root.summary.label
      detail: root.summary.detail
      Button {
        visible: root.summary.action !== ""
        text: root.summary.button || ""
        bordered: true
        tabStop: true
        selected: root.summary.action !== "check"
        enabled: root.summary.action !== "check" || !checkProc.running
        opacity: enabled ? 1 : 0.5
        onClicked: root.act(root.summary.action)
      }
      Caption {
        visible: root.running && root.progress.percent > 0
        text: visible ? root.progress.percent + " %" : ""
      }
    }
    Block {
      joined: true
      visible: root.running
      ProgressLine {
        width: parent.width
        fraction: root.running && root.progress.percent > 0 ? root.progress.percent / 100 : -1
      }
    }
    Block {
      visible: root.trouble !== ""
      Caption {
        width: parent.width
        text: root.trouble
      }
    }
    Line {
      readonly property var files: root.progress && root.progress.pacnew || []
      visible: files.length > 0
      label: "New versions of settings you changed"
      detail: files.join("\n") + "\nYours are in use. To compare them, run sudo pacdiff in a terminal."
    }
    footer: Caption {
      width: parent.width
      visible: text !== ""
      text: root.running ? "You can close this window: the update goes on."
        : root.summary.action !== "update" || !snapshots.loaded ? ""
        : bootMenu.loaded ? "A snapshot of the system is taken first. To go back to it, restart and open Snapshots in the boot menu."
        : "A snapshot of the system is taken first."
    }
  }

  Section {
    title: "READ BEFORE YOU UPDATE"
    visible: !root.running && news.count > 0
    Repeater {
      id: news
      model: Model.news(root.found)
      Line {
        id: story
        required property var modelData
        label: "Arch Linux, " + Model.day(modelData.date)
        detail: modelData.title
        Button {
          text: "Read"
          bordered: true
          tabStop: true
          onClicked: Util.execArgv(["nova-launch-browser", story.modelData.url])
        }
      }
    }
  }

  Section {
    title: "WHAT IS NEW"
    visible: !root.running && groups.count > 0
    Repeater {
      id: groups
      model: Model.groups(root.found)
      Block {
        id: group
        required property var modelData
        Line {
          label: group.modelData.label
          detail: root.versions ? "" : group.modelData.detail
          Caption {
            visible: text !== ""
            text: group.modelData.size
          }
          Button {
            visible: group.modelData.kind === "aur"
            text: "Update in a Terminal…"
            bordered: true
            tabStop: true
            onClicked: Util.execArgv(["nova-launch-tui", "--app-id=org.nova.update", "bash", "-c",
              "nova-update; echo; read -rsn1 -p 'Press any key to close.'"])
          }
        }
        Caption {
          width: parent.width
          visible: root.versions
          topPadding: Style.space(4)
          lineHeight: 1.3
          text: root.versions ? group.modelData.all : ""
        }
      }
    }
    footer: Button {
      anchors.right: parent.right
      text: root.versions ? "Hide Versions" : "Show Versions"
      bordered: true
      tabStop: true
      onClicked: root.versions = !root.versions
    }
  }
}
