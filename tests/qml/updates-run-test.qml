// stub: bin/systemctl systemctl
// stub: bin/nova-update-check nova-update-check
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/settings" as Settings

// Settings → Updates while an update runs, as nova update --status writes
// it: at rest nothing of a run shows under Nova's row; once one runs, its
// line shows, a piece sweeping while how far it is is not known, then
// filled to the share; a failed run says so on Nova's row, with nothing of
// it under the row until Details shows its output; a run done leaves
// nothing. The run's block once bound its visible to its own parts' and,
// hidden at rest, never showed again.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  readonly property string dir: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/update"

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  Waiter { id: waiter }

  // The run's service is up, as systemctl says.
  FileView { id: active; path: test.home + "/systemctl-active"; blockWrites: true; printErrors: false }
  FileView { id: status; path: test.dir + "/status.json"; blockWrites: true; printErrors: false }

  Process {
    id: folder
    command: ["mkdir", "-p", test.dir]
  }

  FloatingWindow {
    implicitWidth: 700
    implicitHeight: 600
    color: "black"

    Settings.UpdatesView {
      id: page
      width: 600
      version: "1.0.0"
    }
  }

  // The parts of the page's run, under Nova's row.
  function find(item, pred) {
    for (let i = 0; i < item.children.length; i++) {
      const c = item.children[i]
      if (pred(c)) return c
      const found = find(c, pred)
      if (found) return found
    }
    return null
  }
  function line() { return find(page, c => c.sweeping !== undefined && c.fraction !== undefined) }
  function block() { return line().parent }
  function log() { return find(block(), c => c.follow !== undefined) }

  function write(state) {
    status.setText(JSON.stringify(state))
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(start)

  function start() {
    active.setText("active\n")
    folder.running = true
    waiter.when(() => !folder.running && line() !== null, "the page is made, with its run's line", () => {
      check(!block().visible && !line().visible, "at rest, nothing of a run shows")
      write({ state: "running", progress: -1 })
      waiter.when(() => page.running && block().visible, "a run that starts shows its block", () => {
        check(true, "a run that starts shows its block")
        check(line().visible && line().sweeping, "its line, a piece sweeping while how far it is is not known")
        write({ state: "running", progress: 40 })
        waiter.when(() => line().visible && !line().sweeping && Math.abs(line().fraction - 0.4) < 0.001,
          "then filled to the share", failed)
      })
    })
  }

  function failed() {
    check(true, "then filled to the share")
    write({ state: "failed", error: "the download stopped" })
    waiter.when(() => !page.running && page.ended, "a failed run ends", () => {
      check(page.summary.action === "retry" && page.summary.detail === "The update did not finish: the download stopped.", "a failed run says so on Nova's row, with Try Again")
      check(!block().visible, "with nothing of the run under the row")
      page.details = true
      waiter.when(() => block().visible && log().visible, "Details shows its output", () => {
        check(!line().visible, "Details shows its output, with no line")
        page.details = false
        write({ state: "done" })
        waiter.when(() => page.runState === "done" && !block().visible, "a run done leaves nothing of it", () => {
          check(true, "a run done leaves nothing of it")
          write({ state: "running", progress: 10 })
          waiter.when(() => block().visible && line().visible, "and the next run shows again", () => {
            check(true, "and the next run shows again")
            console.log("DONE")
            Qt.quit()
          })
        })
      })
    })
  }
}
