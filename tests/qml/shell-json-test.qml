// warns: shell.json parse failed
// warns: shell.json not saved
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "services"
import "services/Layout.js" as Layout

// shell.json as the shell works it out (ShellJson): a user's config with no
// bar has Nova's, so that a change starts from the bar that is drawn and does
// not empty it; a file changed from outside is read, also just after a save;
// one that is no config is never written over; and a change that cannot be
// saved is taken back.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property var novaBar: ({ transparent: false, layout: { left: [{ id: "nova.menu" }], center: [], right: [] } })
  property var json: null

  Component {
    id: maker
    ShellJson { defaultsPath: test.home + "/nova-shell.json" }
  }

  // Nova's file, then the user's, then the ShellJson that reads them.
  FileView {
    id: nova
    path: test.home + "/nova-shell.json"
    preload: false
    printErrors: false
    onSaved: user.setText('{ "version": 1, "idle": { "lock": 600 } }\n')
  }

  FileView {
    id: user
    path: test.home + "/.config/nova/shell.json"
    preload: false
    printErrors: false
    onSaved: {
      if (test.json) return
      test.json = maker.createObject(test)
      waiter.when(() => test.json.ready, "both files are read", test.begin)
    }
  }

  // What is on disk, read as it is now.
  FileView {
    id: onDisk
    path: test.home + "/.config/nova/shell.json"
    blockAllReads: true
    printErrors: false
  }

  Waiter { id: waiter; seconds: 6 }

  function check(name, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + name + (same ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function saved() {
    onDisk.reload()
    return onDisk.text()
  }

  Component.onCompleted: nova.setText(JSON.stringify({ version: 1, bar: novaBar }) + "\n")

  function begin() {
    check("the user's config is the one in effect", json.current.idle.lock, 600)
    check("  with Nova's bar, as it has none", json.current.bar, novaBar)
    check("a change saves", json.edit(config => { config.bar.transparent = true }), true)
    check("  the change made, and Nova's widgets kept", json.current.bar, { transparent: true, layout: novaBar.layout })
    check("  Nova's bar itself untouched", json.defaults.bar.transparent, false)
    check("a change that answers false saves nothing", json.edit(config => false), false)
    writes()
    waiter.when(() => saved().includes('"transparent": true'), "the change is on disk", outside)
  }

  // Right after the shell's own save, as a `nova bar` write may land.
  function outside() {
    user.setText('{ "version": 1, "idle": { "lock": 60 }, "plugins": [] }\n')
    waiter.when(() => json.current.idle.lock === 60, "a file written from outside is read", broken)
  }

  function writes() {
    const config = { version: 1, bar: { layout: { left: ["nova.clock"], right: [{ id: "nova.clock", off: true, old: 1 }] } }, plugins: [{ id: "nova.idle" }] }
    check("a widget's settings go to each of its entries, and one switched off stays so",
      [Layout.writeSettings(config, "nova.clock", { hours: 12 }), config.bar.layout.left, config.bar.layout.right],
      [true, [{ id: "nova.clock", hours: 12 }], [{ id: "nova.clock", hours: 12, off: true }]])
    check("  the same again changes nothing", Layout.writeSettings(config, "nova.clock", { hours: 12 }), false)
    check("a plugin's, off the bar, go to plugins", [Layout.writeSettings(config, "nova.idle", { lock: 5 }), config.plugins], [true, [{ id: "nova.idle", lock: 5 }]])
  }

  function broken() {
    check("a file written from outside is read", true, true)
    user.setText('{ "version": 1, }\n')
    waiter.when(() => json.userBroken, "a file with a comma too many is seen", () => {
      check("a file that is no config: the shell runs on Nova's", json.current.bar, novaBar)
      check("  and a change is refused", json.edit(config => { config.bar.transparent = true }), false)
      check("  the file left as it was", saved(), '{ "version": 1, }\n')
      user.setText('{ "version": 1, "idle": { "lock": 90 } }\n')
      waiter.when(() => !json.userBroken && json.current.idle?.lock === 90, "mended, it is read", () => {
        check("mended, it is read, and a change is saved", json.edit(config => { config.idle.lock = 30 }), true)
        waiter.when(() => saved().includes('"lock": 30'), "the change is on disk", () => { readOnly.running = true })
      })
    })
  }

  Process {
    id: readOnly
    command: ["chmod", "444", user.path]
    onExited: {
      test.json.edit(config => { config.idle.lock = 20 })
      waiter.when(() => test.json.current.idle.lock === 30, "a change to a file that is read-only is taken back", () => {
        test.check("  the file left as it was", test.saved().includes('"lock": 30'), true)
        console.log("DONE")
        Qt.quit()
      })
    }
  }
}
