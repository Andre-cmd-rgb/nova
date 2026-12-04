import QtQuick
import Quickshell
import Quickshell.Io

// Nova's polkit rules, as installed, run as polkit runs them: each file calls
// polkit.addRule with a function of an action and a subject, and the first
// rule to answer decides. Here polkit is a stand-in, and the answers are
// asked for actions and subjects of the test's own: what each rule lets
// through, and what it leaves to polkit's defaults (no answer).
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  // The installed tree's rules.d, beside the shell's plugins.
  readonly property string rules: Quickshell.env("TEST_PLUGINS") + "/../../../polkit-1/rules.d/"

  FileView { id: critical; path: test.rules + "50-nova-battery-critical.rules"; blockLoading: true; printErrors: false }
  FileView { id: fwupd; path: test.rules + "50-nova-fwupd-quit.rules"; blockLoading: true; printErrors: false }
  FileView { id: time; path: test.rules + "50-nova-time.rules"; blockLoading: true; printErrors: false }

  // The rules one file adds, each a function(action, subject).
  function load(file) {
    const added = []
    const polkit = {
      Result: { YES: "yes", NO: "no", AUTH_ADMIN: "auth_admin", AUTH_SELF: "auth_self" },
      addRule: rule => added.push(rule),
      log: () => {}
    }
    new Function("polkit", file.text())(polkit)
    return added
  }

  // The first answer of <rules>, or "" for none.
  function answer(rules, id, details, subject) {
    const action = { id: id, lookup: key => details[key] }
    const whom = Object.assign({ user: "andre", active: true, local: true, groups: ["wheel"] }, subject)
    whom.isInGroup = group => whom.groups.indexOf(group) >= 0
    for (const rule of rules) {
      const result = rule(action, whom)
      if (result !== undefined && result !== null) return result
    }
    return ""
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(test.run)

  function run() {
    const units = "org.freedesktop.systemd1.manage-units"
    const hibernate = load(critical)
    test.check(hibernate.length === 1, "the hibernate's file adds one rule")
    const start = { unit: "nova-battery-critical.service", verb: "start" }
    test.check(answer(hibernate, units, start, {}) === "yes", "the person at the computer may start the hibernate's unit")
    test.check(answer(hibernate, units, start, { groups: [] }) === "yes", "an account outside wheel too: the battery is everyone's")
    test.check(answer(hibernate, units, start, { active: false }) === "", "not from a session in the background")
    test.check(answer(hibernate, units, start, { local: false }) === "", "not from far away")
    for (const verb of ["stop", "restart", "reload", "try-restart", "reload-or-restart"])
      test.check(answer(hibernate, units, { unit: "nova-battery-critical.service", verb: verb }, {}) === "", "not to " + verb + " it")
    for (const unit of ["nova-battery-limit.service", "nova-battery-critical.service.d", "systemd-hibernate.service", "hibernate.target", ""])
      test.check(answer(hibernate, units, { unit: unit, verb: "start" }, {}) === "", "no other unit: " + (unit || "none named"))
    test.check(answer(hibernate, "org.freedesktop.login1.hibernate-ignore-inhibit", {}, {}) === "", "nothing of logind's: past a lock only through the unit")
    test.check(answer(hibernate, "org.freedesktop.systemd1.manage-unit-files", start, {}) === "", "no unit files")

    const quit = load(fwupd)
    test.check(answer(quit, "org.freedesktop.fwupd.quit", {}, {}) === "yes", "an administrator at the computer may tell fwupd to quit")
    test.check(answer(quit, "org.freedesktop.fwupd.quit", {}, { groups: [] }) === "", "an account outside wheel may not")
    test.check(answer(quit, "org.freedesktop.fwupd.quit", {}, { active: false }) === "", "nor one in the background")
    test.check(answer(quit, "org.freedesktop.fwupd.update-internal", {}, {}) === "", "nothing else of fwupd's")

    const clock = load(time)
    test.check(clock.length === 1, "the time's file adds one rule")
    for (const id of ["org.freedesktop.timedate1.set-timezone", "org.freedesktop.timedate1.set-ntp"]) {
      test.check(answer(clock, id, {}, {}) === "yes", "an administrator at the computer may " + id.split(".").pop())
      test.check(answer(clock, id, {}, { groups: [] }) === "", "an account outside wheel may not " + id.split(".").pop())
      test.check(answer(clock, id, {}, { active: false }) === "", "nor one in the background: " + id.split(".").pop())
      test.check(answer(clock, id, {}, { local: false }) === "", "nor one from far away: " + id.split(".").pop())
    }
    test.check(answer(clock, "org.freedesktop.timedate1.set-time", {}, {}) === "auth_admin",
      "the clock set by hand asks for the password, each time")
    test.check(answer(clock, "org.freedesktop.timedate1.set-time", {}, { groups: [], active: false }) === "auth_admin", "whoever asks")
    for (const id of ["org.freedesktop.timedate1.set-local-rtc", "org.freedesktop.locale1.set-locale"])
      test.check(answer(clock, id, {}, {}) === "", "not " + id)

    console.log("DONE")
    Qt.quit()
  }
}
