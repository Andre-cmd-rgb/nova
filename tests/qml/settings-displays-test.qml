// stub: bin/nova-settings nova-settings-wait
// stub: bin/nova-monitor nova-monitor-list
import QtQuick
import Quickshell
import Quickshell.Io
import "plugins/settings" as Settings
import "lib"

// Settings reads the displays alone again (SettingsState.loadDisplays, which
// DisplaysWatch asks for as Hyprland says they changed): what it shows of
// them is the new read, the rest of the state as it was; between a read of
// the displays and one of the whole, the read begun last wins, whichever
// ends first; one asked while another runs is read once more after it; and
// one that gives nothing usable keeps what is shown.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    console.log((ok ? "ok   " : "FAIL ") + what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  function finish() {
    console.log("DONE")
    Qt.quit()
  }

  Waiter { id: waiter }

  FileView { id: stateFile; path: test.home + "/settings-state.json"; printErrors: false; blockWrites: true }
  FileView { id: stateWait; path: test.home + "/state-wait"; printErrors: false; blockWrites: true }
  FileView { id: listFile; path: test.home + "/monitor-list.json"; printErrors: false; blockWrites: true }
  FileView { id: listWait; path: test.home + "/monitor-wait"; printErrors: false; blockWrites: true }
  FileView { id: calls; path: test.home + "/monitor-calls"; printErrors: false; blockAllReads: true }

  Settings.SettingsState { id: state }

  // A listing with one display, <name>.
  function listing(name) {
    return { displays: [{ name: name, enabled: true, x: 0, y: 0, logicalWidth: 1920, logicalHeight: 1200 }], pending: null }
  }

  function whole(name) {
    return JSON.stringify({ bar: { transparent: false }, displays: listing(name) })
  }

  function shown() {
    const displays = state.info.displays
    return displays && displays.displays ? displays.displays.map(d => d.name) : []
  }

  function idle() {
    return !state.stateProc.running && !state.displaysProc.running && !state.displaysProc.owed
  }

  function callCount() {
    calls.reload()
    return calls.text().split("\n").filter(l => l !== "").length
  }

  function begin() {
    stateFile.setText(whole("eDP-1"))
    state.load()
    waiter.when(() => state.loaded && idle(), "the state is read", alone)
  }

  function alone() {
    same(shown(), ["eDP-1"], "read whole: the panel")
    const bar = state.read.bar
    listFile.setText(JSON.stringify(listing("DP-5")))
    state.loadDisplays()
    waiter.when(() => idle() && shown()[0] === "DP-5", "the displays alone are read", () => {
      same(callCount(), 1, "with `nova-monitor list --json`, once")
      same(calls.text().trim(), "list --json", "asked as the page reads it")
      same(state.read.bar === bar, true, "the rest of the state is the very object read")
      laterWins()
    })
  }

  // A read of the displays begun while a read of the whole runs, and done
  // first: its displays are the newer.
  function laterWins() {
    stateWait.setText("0.6")
    stateFile.setText(whole("HDMI-A-1"))
    state.load()
    listFile.setText(JSON.stringify(listing("DP-6")))
    state.loadDisplays()
    waiter.when(() => idle(), "both reads end", () => {
      same(shown(), ["DP-6"], "the read of the displays begun after the read of the whole wins")
      stateWait.setText("")
      earlierLoses()
    })
  }

  // A read of the displays begun before a read of the whole, and done last:
  // the whole's displays are the newer.
  function earlierLoses() {
    listWait.setText("0.6")
    listFile.setText(JSON.stringify(listing("DP-7")))
    state.loadDisplays()
    stateFile.setText(whole("DP-8"))
    state.load()
    waiter.when(() => idle() && callCount() === 3, "both reads end", () => {
      same(shown(), ["DP-8"], "the read of the whole begun after the read of the displays wins")
      owed()
    })
  }

  // Asked twice while one runs: one more read after it, not two.
  function owed() {
    listFile.setText(JSON.stringify(listing("DP-9")))
    state.loadDisplays()
    state.loadDisplays()
    state.loadDisplays()
    waiter.when(() => idle() && callCount() === 5, "the reads asked for while one ran end", () => {
      waiter.stays(() => idle() && callCount() === 5, "one more read after the one running, not one each", () => {
        same(shown(), ["DP-9"], "and the displays are the last read")
        listWait.setText("")
        broken()
      })
    })
  }

  function broken() {
    listFile.setText("{broken")
    state.loadDisplays()
    waiter.when(() => idle() && callCount() === 6, "a broken read ends", () => {
      same(shown(), ["DP-9"], "a read that gives nothing usable keeps what is shown")
      same(state.failure, "", "and says nothing: the next read has them")
      finish()
    })
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(begin)
}
