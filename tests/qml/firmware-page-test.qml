// stub: bin/nova-firmware-job answers
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/settings" as Settings

// Software Update's firmware: nothing while there is none, a question before
// one that a restart finishes, and how far it is, from the job's file.
ShellRoot {
  id: root

  PageTest { id: test }

  function device(more) {
    return Object.assign({ id: "a1", name: "System Firmware", current: "1.59", version: "1.60", summary: "Fixes the fan", needsReboot: true, status: "available", progress: 0 }, more)
  }
  readonly property var dock: ({ id: "b2", name: "Dock", current: "3", version: "4", summary: "", needsReboot: false, status: "available", progress: 0 })

  FileView { id: job; path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/firmware.json"; blockWrites: true; printErrors: false }
  FileView { id: calls; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  function called() {
    calls.reload()
    return (calls.text() || "").trim().split("\n")
  }
  Process {
    running: true
    command: ["mkdir", "-p", Quickshell.env("XDG_RUNTIME_DIR") + "/nova"]
    onExited: page.active = true
  }

  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 600
    Item { id: over; anchors.fill: parent }
    Loader {
      id: page
      width: 560
      active: false
      sourceComponent: Settings.FirmwareView { overlayParent: over }
      onLoaded: test.when(() => root.called().indexOf("nova-firmware-job check") >= 0, "the first look since the start", root.found)
    }
  }

  function found() {
    test.same(page.item.visible, false, "nothing shows while there is nothing")
    job.setText(JSON.stringify({ action: "check", running: false, checked: true, reboot: false, error: "", devices: [device(), dock] }))
    test.when(() => page.item.visible, "the job's file is heard", () => {
      test.same(test.rows(page).map(row => [row.label, row.detail]), [["System Firmware", "1.59 → 1.60\nFixes the fan"], ["Dock", "3 → 4"]], "a row for each")
      test.button(page, "Install").clicked()
      test.when(() => called().indexOf("nova-firmware-job install b2") >= 0, "one that needs no restart is installed at once", asked)
    })
  }

  function asked() {
    test.button(page, "Install…").clicked()
    test.same([test.words(over)[0], called().indexOf("nova-firmware-job install a1")], ["Install System Firmware 1.60?", -1], "one that does is asked about")
    test.button(over, "Install").clicked()
    test.when(() => called().indexOf("nova-firmware-job install a1") >= 0, "and then installed", () => {
      test.same(test.words(over), [], "the question gone")
      page.item.take(JSON.stringify({ running: true, devices: [device({ status: "installing", progress: 40 })] }))
      test.same([test.row(page, "System Firmware").detail, test.words(page).indexOf("40 %") >= 0, test.buttons(page)],
        ["Installing. Leave the computer on and plugged in.", true, []], "how far it is")
      const row = test.row(page, "System Firmware")
      page.item.take(JSON.stringify({ running: true, devices: [device({ status: "installing", progress: 41 })] }))
      test.same([test.row(page, "System Firmware") === row, test.words(page).indexOf("41 %") >= 0], [true, true], "the same row, further")
      page.item.take(JSON.stringify({ running: false, reboot: true, devices: [device({ status: "installed" })] }))
      test.same([test.labels(page), test.buttons(page)], [["System Firmware", "Restart to finish"], ["Restart Now"]], "a restart finishes it")
      page.item.take(JSON.stringify({ running: false, error: "The battery is too low.", devices: [device({ status: "failed" })] }))
      test.same([test.buttons(page), test.words(page).pop()], [["Try Again"], "The battery is too low."], "a failure, in fwupd's words")
      test.done()
    })
  }
}
