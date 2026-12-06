// platform: wayland
import QtQuick
import Quickshell
import qs.Commons
import "lib"
import "plugins/dictation"
import "plugins/osd"

// The bottom of the screen has room for one pop-up at a time
// (Commons/Bottom.qml). The dictation's pill is up, a message of the OSD
// comes: the pill is hidden for the message's time, though dictation goes on
// in its phase, and is drawn again once the message is gone. The newest of
// the same rank holds the place; a message holds it over a pill that comes
// meanwhile, and the pill is back after it.
// Each step waits for what it checks, up to three seconds: a fade's time
// is the card's own, and a machine under load runs it late. That nothing
// changes is watched for a beat (lib/Waiter.qml's stays), so that a change
// a turn or a timer later is seen; the message lasts long enough for it.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Osd { id: osd }
  Dictation { id: dictation }

  // A window is no Item: it is among the plugin's data, not its children.
  function windowOf(plugin) {
    for (let i = 0; i < plugin.data.length; i++) {
      const o = plugin.data[i]
      if (o && o.contentItem !== undefined && o.implicitWidth !== undefined) return o
    }
    return null
  }

  function card(plugin) { return windowOf(plugin).contentItem.children[0] }
  // How far the card's lower edge is from the screen's.
  function foot(plugin) {
    const w = windowOf(plugin), c = card(plugin)
    return w.margins.bottom + w.implicitHeight - c.y - c.height
  }

  Waiter { id: waiter }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(start)

  function start() {
    check(Bottom.holder === "", "nobody holds the place at first")
    dictation.pressedAt = Date.now()
    dictation.phase = "listening"
    waiter.when(() => Bottom.holder === "dictation" && dictation.seen, "the pill holds the place while it listens", () => {
      check(true, "the pill holds the place while it listens")
      waiter.when(() => windowOf(dictation).visible && card(dictation).opacity === 1, "and is drawn", messageComes)
    })
  }

  function messageComes() {
    check(true, "and is drawn")
    osd.open(JSON.stringify({ icon: "system-run", message: "Launching Files…", duration: "2000" }))
    waiter.when(() => Bottom.holder === "osd" && osd.seen && !dictation.seen, "a message takes the place from the pill", () => {
      check(true, "a message takes the place from the pill")
      check(dictation.phase === "listening" && dictation.shown, "dictation carries on, only its pill is out of sight")
      waiter.when(() => windowOf(osd).visible && card(osd).opacity === 1, "the message's card is drawn", () => {
        check(true, "the message's card is drawn")
        waiter.when(() => card(dictation).opacity === 0, "the pill's card is faded out", messageHolds)
      })
    })
  }

  function messageHolds() {
    check(true, "the pill's card is faded out")
    check([osd, dictation].every(p => Math.abs(foot(p) - Bottom.foot) < 0.5), "the card's foot is the pill's")
    // The pill claims and lets go of the place as its phase changes
    // (Dictation.qml's onShownChanged): had it taken it back, it would hold
    // it as the phase is set, or soon after.
    dictation.phase = "transcribing"
    waiter.stays(() => Bottom.holder === "osd" && osd.opened && dictation.phase === "transcribing",
      "the pill's phase changing meanwhile takes nothing back", messageEnds)
  }

  function messageEnds() {
    waiter.when(() => !osd.opened && Bottom.holder === "dictation" && dictation.seen, "the pill is back once the message's time is over", () => {
      check(true, "the pill is back once the message's time is over")
      waiter.when(() => dictation.look === "transcribing" && card(dictation).opacity === 1, "still current, and drawn", levelComes)
    })
  }

  function levelComes() {
    check(true, "still current, and drawn")
    dictation.phase = "message"
    osd.open(JSON.stringify({ value: "40", max: "100", progressText: "40%", duration: "0" }))
    waiter.when(() => Bottom.holder === "osd", "a level's card takes it too", () => {
      check(true, "a level's card takes it too")
      dictation.phase = "idle"
      waiter.stays(() => Bottom.holder === "osd" && !dictation.seen, "the pill ending out of sight does not give the place away", () => {
        osd.close()
        waiter.when(() => Bottom.holder === "", "nobody holds it once both are done", claims)
      })
    })
  }

  function claims() {
    check(true, "nobody holds it once both are done")
    Bottom.claim("a", 0)
    Bottom.claim("b", 0)
    check(Bottom.holder === "b", "of the same rank the newest holds")
    Bottom.claim("c", 1)
    Bottom.claim("d", 0)
    check(Bottom.holder === "c", "a higher rank holds over a newer, lower one")
    Bottom.release("c")
    check(Bottom.holder === "d", "and the newest of the rest after it")
    Bottom.release("d"); Bottom.release("b"); Bottom.release("a"); Bottom.release("a")
    check(Bottom.holder === "", "released claims are gone")
    console.log("DONE")
    Qt.quit()
  }
}
