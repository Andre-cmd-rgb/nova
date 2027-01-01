// platform: wayland
// warns: PeerClosedError
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import "lib"
import "plugins/prompts" as Prompts
import "plugins/prompts/PromptsModel.js" as Model

// What nova-sessiond's duties and the card say to each other, over the
// socket: a passphrase asked, wrong, asked again and right; a second dialog
// that waits for the first; one its duty ends; and a choice, asked while the
// screen is shared.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  Prompts.Prompts { id: prompts }
  readonly property var card: prompts.card

  component Duty: Socket {
    property var heard: []
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/prompts.sock"
    parser: SplitParser { onRead: line => heard.push(line) }
    function say(object) {
      write(JSON.stringify(object) + "\n")
      flush()
    }
  }
  Duty { id: drive }
  Duty { id: phone }

  // Connects <duty>, again at each look until the card listens.
  function connected(duty) {
    if (!duty.connected) duty.connected = true
    return duty.connected
  }

  function when(ready, what, then) { waiter.when(ready, what, () => { check(true, what); then() }) }

  function field() { return card.surface.fields.itemAt(0).input }

  Component.onCompleted: {
    lines()
    waiter.when(() => connected(drive) && connected(phone), "the card listens", passphrase)
  }

  function lines() {
    const ask = raw => Model.parse(JSON.stringify(Object.assign({ type: "ask" }, raw))).question
    check([ "not json", "[1]", "null", '{"type":"later"}' ].every(line => Model.parse(line) === null), "a line that is none of the card's is passed over")
    check(ask({ fields: [{ id: "a" }, { id: "a" }, { id: "" }, { id: "b", secret: true }] }).fields.map(f => f.id + f.secret).join() === "afalse,btrue",
      "each field has an id of its own, and is secret only when it says so")
    check(ask({}).accept === "" && ask({ fields: [{ id: "a" }] }).accept === "OK" && ask({}).cancel === "Cancel", "a field can always be answered; a question without one may only wait")
    check(ask({ grants: true, fields: [{ id: "a" }] }).fields.length === 0, "a question that gives an app something has no field")
    check(ask({ choices: [{ id: "a" }, { id: "b" }], chosen: "z" }).chosen === "a" && ask({ choices: [{ id: "a" }, { id: "b" }], chosen: "b" }).chosen === "b",
      "what the duty chose is chosen, else the first")
    check(ask({ grants: true, choices: [{ id: "a" }, { id: "b" }], chosen: "b" }).chosen === "", "but none where an app is given it")
    check(ask({ choices: [{ id: "a", window: "55ab2c" }, { id: "b", window: "0x1; x" }, { id: "c" }] }).choices.map(c => c.window).join() === "55ab2c,,",
      "a window to choose is known by its address")
    check(ask({ from: "Firefox" }).from === "Asked by Firefox" && ask({}).from === "", "the card says who asks, where the duty does")
    check(ask({ title: "Pair with “K3”\n\u2028Asked by Nova“”" }).title === "Pair with “K3” Asked by Nova“”"
      && ask({ from: "a\tb\u202ec" }).from === "Asked by a bc", "a name makes no line of its own, and turns no letters round")
    check(Model.answerLine(ask({ fields: [{ id: "p" }], toggles: [{ id: "t" }] }), ['a "b"\n'], "c", [true])
      === '{"type":"answer","values":{"p":"a \\"b\\"\\n","choice":"c","t":"true"}}\n', "an answer is one line, whatever is typed")
  }

  function passphrase() {
    drive.say({ type: "ask", title: "Backup is encrypted", fields: [{ id: "passphrase", label: "Passphrase", secret: true }], accept: "Unlock" })
    waiter.when(() => card.surface !== null && card.surface.fields.count === 1 && !card.held, "the question is asked", () => {
      check(card.surface.WlrLayershell.namespace === "nova-prompts", "on a card that a picture of the screen has too")
      phone.say({ type: "ask", title: "Pair", code: "123456", accept: "Pair" })
      card.answer()
      check(!card.checking, "an empty field is no answer")
      field().text = "one two "
      card.answer()
      when(() => drive.heard.length === 1, "the duty hears it", () => {
        check(drive.heard[0] === '{"type":"answer","values":{"passphrase":"one two "}}', "the passphrase, as typed")
        check(card.checking && field().text === "", "the field is emptied while it is checked")
        drive.say({ type: "wrong", text: "It did not open Backup." })
        when(() => card.wrong === "It did not open Backup.", "the card says what was wrong", again)
      })
    })
  }

  function again() {
    check(prompts.dialogs.length === 2 && card.ask.title === "Backup is encrypted", "a second dialog waits for the first")
    field().text = "right"
    card.answer()
    when(() => drive.heard.length === 2, "the same card is answered again", () => {
      drive.say({ type: "done" })
      when(() => !drive.connected && card.ask.code === "123456", "done: the dialog closes, and the next one's turn comes", () => {
        phone.connected = false
        when(() => card.surface === null && prompts.dialogs.length === 0, "a dialog its duty closes is over, and the card goes", share)
      })
    })
  }

  function share() {
    waiter.when(() => connected(drive), "a duty connects again", () => {
      Privacy.shares = [{ name: "Meet", entry: "", nodes: [60] }]
      drive.say({ type: "ask", title: "Share Screen", accept: "Share", grants: true, chosen: "b",
        choices: [{ id: "a", label: "A" }, { id: "b", label: "B" }], toggles: [{ id: "remember", label: "Again", value: false }] })
      waiter.when(() => card.surface !== null && !card.held, "the list is asked", () => {
        check(card.surface.WlrLayershell.namespace === "nova-prompts-unseen", "while the screen is shared, on a card the others do not see")
        Privacy.shares = []
        card.flip(0)
        card.answer()
        check(!card.checking && card.chosenId === "", "a list for an app has no answer before one of it is picked")
        card.pick("b")
        card.answer()
        when(() => drive.heard.length === 3, "the duty hears the choice", () => {
          check(drive.heard[2] === '{"type":"answer","values":{"choice":"b","remember":"true"}}', "and how the switch is")
          card.cancel()
          when(() => drive.heard.length === 4 && !drive.connected, "Cancel tells the duty, and closes the dialog", () => {
            check(drive.heard[3] === '{"type":"cancel"}', "as a cancel")
            console.log("DONE")
            Qt.quit()
          })
        })
      })
    })
  }
}
