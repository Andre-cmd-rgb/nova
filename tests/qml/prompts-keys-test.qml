// platform: wayland
import QtQuick
import QtTest
import Quickshell
import Quickshell.Wayland
import "lib"
import "plugins/prompts" as Prompts
import "plugins/prompts/PromptsModel.js" as Model

// The card's keys and clicks. An app can ask just before a key or a click it
// foresees in its own window, so until a question has been on screen 0.8 s,
// and 0.8 s from the last key or click, nothing answers it but Cancel; a
// question that gives an app something starts on Cancel even then. The keys
// and clicks are QtTest's, to the card's window.
ShellRoot {
  id: test

  property var heard: []
  property double freedAt: 0

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  Prompts.PromptCard {
    id: card
    onAnswered: texts => test.heard.push(texts.join(","))
    onCancelled: test.heard.push("cancel")
    onHeldChanged: if (!held) test.freedAt = Date.now()
  }

  // Its presses go to the window it is in.
  TestCase {
    id: input
    name: "input"
    when: false
  }

  function press(...keys) { for (const key of keys) input.keyClick(key) }

  // <raw> asked; then <then>, with its card up.
  function asked(raw, then) {
    heard = []
    card.show(Model.question(raw))
    waiter.when(() => card.surface !== null && card.surface.fields.count === (raw.fields || []).length, "the card comes", () => {
      input.parent = card.surface.contentItem
      then(card.surface)
    })
  }

  // As asked(), once it can be answered.
  function open(raw, then) {
    asked(raw, surface => waiter.when(() => !card.held, "the question is let go", () => then(surface)))
  }

  readonly property var background: ({ title: "Set as wallpaper", text: "Photos asks.", accept: "Set wallpaper", grants: true })
  readonly property var pair: ({ title: "Pair", code: "123456", accept: "Pair" })
  readonly property var signIn: ({ title: "Sign in", accept: "Print", fields: [{ id: "user", label: "User", value: "" }, { id: "password", label: "Password", secret: true }] })
  readonly property var share: ({ title: "Share", accept: "Share", grants: true, toggles: [{ id: "again", label: "Again" }],
    choices: [{ id: "a", label: "A" }, { id: "b", label: "B" }, { id: "c", label: "C" }] })

  Component.onCompleted: Qt.callLater(foreseen)

  function foreseen() {
    asked(background, surface => {
      check(card.held && !surface.acceptButton.enabled, "a question is held as it comes, its answer switched off")
      waiter.when(() => card.held && card.drawn, "it is drawn", () => {
        press(Qt.Key_Right, Qt.Key_Tab, Qt.Key_Space, Qt.Key_Return, Qt.Key_Enter)
        check(heard.length === 0, "the keys an app foresaw answer nothing")
        check(surface.cancelButton.primary && !surface.acceptButton.primary, "Cancel is the one Return gives")
        clicked(surface, Date.now())
      })
    })
  }

  // Well after the keys, so that the click is seen to count on its own; the
  // slow frame before it makes a Timer early.
  function clicked(surface, keys) {
    waiter.when(() => Date.now() - keys > 300, "a while passes", () => {
      check(card.held, "the question is still held")
      for (const from = Date.now(); Date.now() - from < 150;);
      const last = Date.now()
      input.mouseClick(surface.acceptButton)
      check(heard.length === 0, "nor does a click")
      waiter.when(() => !card.held, "the question is let go", () => {
        check(freedAt - last >= 800, "0.8 s after the last of them (" + (freedAt - last) + " ms)")
        check(surface.cancelButton.activeFocus, "one that gives an app something starts on Cancel")
        press(Qt.Key_Return)
        check(heard.join() === "cancel", "so Return says no")
        press(Qt.Key_Right, Qt.Key_Return)
        check(heard.join() === "cancel,", "and the arrows go to its answer")
        yes()
      })
    })
  }

  function yes() {
    open(pair, surface => {
      check(surface.acceptButton.activeFocus, "one that gives nothing starts on its answer")
      check(card.key(Qt.Key_Return, true) && card.key(Qt.Key_Space, true), "a key held down answers nothing as it repeats")
      press(Qt.Key_Return)
      check(heard.length === 1 && card.checking && !surface.acceptButton.enabled, "Return answers, once")
      press(Qt.Key_Return)
      check(heard.length === 1, "and not again while it is checked")
      card.refuse("No")
      waiter.when(() => surface.acceptButton.activeFocus, "a wrong answer can be given again", () => {
        input.mouseClick(surface.acceptButton)
        check(heard.length === 2, "with a click too")
        pressedBefore()
      })
    })
  }

  // A button pressed as the question comes, or on the one before it, and let
  // go once it can be answered.
  function pressedBefore() {
    asked(pair, surface => {
      input.mousePress(surface.acceptButton)
      waiter.when(() => !card.held, "the pressed card is let go", () => {
        input.mouseRelease(surface.acceptButton)
        check(heard.length === 0, "a press made while a question is held answers nothing when let go")
        input.mousePress(surface.acceptButton)
        asked(pair, () => waiter.when(() => !card.held, "the next question is let go", () => {
          input.mouseRelease(surface.acceptButton)
          check(heard.length === 0, "nor does one made on the question before it")
          covered(surface)
        }))
      })
    })
  }

  function covered(surface) {
    card.keysMoved(true)
    waiter.when(() => !card.held, "the card with the keys is let go", () => {
      card.keysMoved(false)
      check(!card.held, "a card that loses the keys to another is as it was")
      card.keysMoved(true)
      press(Qt.Key_Return)
      check(card.held && heard.length === 0, "and is held anew as they come back")
      press(Qt.Key_Escape)
      check(heard.join() === "cancel", "Escape cancels, held or not")
      unplugged()
    })
  }

  // The compositor closes a window whose screen goes, as this does.
  function unplugged() {
    open({ title: "Unlock", fields: [{ id: "p", label: "Password", secret: true }] }, surface => {
      press("o", "n")
      surface.contentItem.Window.window.close()
      check(!surface.visible && card.ask !== null, "its screen unplugged, the card's window is gone, and the question is not")
      waiter.when(() => surface.visible && card.held, "the card is up again, held anew", () => {
        input.parent = surface.contentItem
        waiter.when(() => !card.held && surface.fields.itemAt(0).input.activeFocus, "it can be answered", () => {
          press("e", Qt.Key_Return)
          check(heard.join() === "one", "with what was typed, and the keys")
          fields()
        })
      })
    })
  }

  function fields() {
    asked(signIn, surface => {
      const user = surface.fields.itemAt(0).input, password = surface.fields.itemAt(1).input
      waiter.when(() => user.activeFocus, "the first field has the keys", () => {
        press("m", "e", Qt.Key_Return, "p", "W")
        check(user.text === "me" && password.activeFocus && password.text === "pW", "fields take what is typed while held, and Return goes to the next")
        check(card.capsLock, "a capital without Shift: Caps Lock is on")
        press("w")
        check(!card.capsLock, "a small letter: it is off")
        press(Qt.Key_Return)
        check(heard.length === 0 && password.text === "pWw", "but Return does not answer yet")
        waiter.when(() => !card.held, "the fields can be answered", () => {
          check(password.activeFocus, "the keys stay where they were")
          press(Qt.Key_Return)
          check(heard.join() === "me,pWw" && password.text === "" && user.text === "me", "then it does, and the secret is gone from its field")
          list()
        })
      })
    })
  }

  function list() {
    open(share, surface => {
      const line = surface.choices.itemAtIndex(1)
      const row = Array.from(line.children).find(child => child.hasCursor !== undefined)
      input.mouseMove(line, 100, 10)
      check(!row.hasCursor, "a pointer at rest where the list came up lights nothing of it")
      input.mouseMove(line, 104, 10)
      check(row.hasCursor && row.edgeState === "" && !row.current, "one that moves does, with no edge, which would look picked")
      check(card.chosenId === "" && !surface.acceptButton.enabled && surface.cancelButton.activeFocus, "nothing of a list for an app is picked at first: there is Cancel alone")
      input.keyClick(Qt.Key_Backtab, Qt.ShiftModifier)
      check(!surface.cancelButton.activeFocus && surface.cancelButton.primary && !surface.acceptButton.primary, "nor does its answer look picked from the switch")
      press(Qt.Key_Down)
      check(card.chosenId === "a" && surface.acceptButton.activeFocus, "the first is picked, and Return gives it")
      check(!row.hasCursor, "the pointer's light goes as the keys take over")
      press(Qt.Key_Down, Qt.Key_Down, Qt.Key_Down, Qt.Key_Up)
      check(card.chosenId === "b", "the arrows go down the list, stop at its end, and come back")
      press(Qt.Key_Left)
      input.mouseClick(surface.choices.itemAtIndex(2))
      check(card.chosenId === "c" && surface.acceptButton.activeFocus, "a click picks too, and goes to the answer from Cancel")
      input.keyClick(Qt.Key_Backtab, Qt.ShiftModifier)
      input.keyClick(Qt.Key_Backtab, Qt.ShiftModifier)
      press(Qt.Key_Space)
      check(card.toggleStates[0] === true && heard.length === 0, "Tab reaches the switch, and Space turns it")
      press(Qt.Key_Tab, Qt.Key_Tab, Qt.Key_Return)
      check(heard.length === 1 && heard[0] === "", "Return gives what is picked")
      check(surface.WlrLayershell.keyboardFocus === WlrKeyboardFocus.Exclusive, "the card has the keys while it is up")
      card.leave()
      check(surface.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None, "and none as it fades: an app it let open may have them")
      waiter.when(() => card.surface === null, "the card goes", () => {
        check(card.ask === null, "the card goes, and nothing of the question stays")
        cancelledAfterWrong()
      })
    })
  }

  // The card's owner takes it away as it hears of the cancel.
  function cancelledAfterWrong() {
    card.capsLock = true
    asked(signIn, () => {
      check(!card.capsLock, "Caps Lock is not said to be on before a letter shows it")
      card.refuse("No")
      const from = Date.now()
      press(Qt.Key_Escape)
      card.leave()
      waiter.when(() => card.surface === null, "the cancelled card goes", () => {
        check(Date.now() - from < 1000, "cancelled after a wrong answer, it goes at once (" + (Date.now() - from) + " ms)")
        waits()
      })
    })
  }

  function waits() {
    open({ title: "Pair", text: "Type this code on “K3”, then Return.", code: "123456" }, surface => {
      press("1", Qt.Key_Return, Qt.Key_Space)
      check(heard.length === 0, "a card that only waits is not cancelled by Return")
      press(Qt.Key_Tab, Qt.Key_Return)
      check(surface.cancelButton.activeFocus && heard.join() === "cancel", "but by Cancel, which Tab reaches")
      console.log("DONE")
      Qt.quit()
    })
  }
}
