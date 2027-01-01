import QtQuick
import Quickshell
import "lib"
import "plugins/settings" as Settings

// Settings → Notifications: Do Not Disturb by hand and by the hour, and a way
// back while the notifications are switched off.
ShellRoot {
  id: root

  PageTest { id: test }

  property var ran: []
  function took() {
    const all = ran
    ran = []
    return all
  }

  QtObject {
    id: notifications
    property bool doNotDisturb: false
    function setDoNotDisturb(on) { doNotDisturb = on }
  }
  QtObject {
    id: nova
    property var service: null
    readonly property var shellConfig: ({})
    function serviceFor(id) { return id === "nova.notifications" ? service : null }
  }

  FloatingWindow {
    implicitWidth: 600
    implicitHeight: 400
    Settings.NotificationsView {
      id: page
      width: 560
      shell: nova
      info: ({ schedule: "off" })
      run: (argv, changes) => { root.ran = root.ran.concat([[argv.join(" "), changes]]) }
    }
  }

  Component.onCompleted: Qt.callLater(look)

  function look() {
    test.same([test.labels(page), test.buttons(page)], [["Notifications are switched off"], ["Turn On"]], "switched off, the page is not empty")
    test.button(page, "Turn On").clicked()
    test.same(took(), [["nova-shell shell setPluginEnabled nova.notifications true", null]], "and has them back")

    nova.service = notifications
    test.same(test.labels(page), ["Do Not Disturb", "Every day", "While the screen is shared"], "on, there is Do Not Disturb")
    test.row(page, "Do Not Disturb").clicked()
    test.same([notifications.doNotDisturb, test.row(page, "Do Not Disturb").checked], [true, true], "which the switch turns at once")

    page.info = { schedule: "hours", from: "22:00", to: "07:00" }
    test.same(test.rows(page).length, 4, "with hours set, they are there to change")
    test.row(page, "Hours").picked("from", "23:00")
    test.same(took(), [["nova-notification-schedule from 23:00", { from: "23:00" }]], "and the one picked shows at once")
    test.row(page, "While the screen is shared").clicked()
    test.same(took(), [["nova-notification-schedule automatic off", { automatic: false }]], "a shared screen quiets them, unless switched off")
    test.done()
  }
}
