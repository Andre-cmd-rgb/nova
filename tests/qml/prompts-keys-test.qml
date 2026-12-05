// platform: wayland
// warns: PeerClosedError
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/prompts" as Prompts

// The prompts card's keys, clicks and pointer as a question comes. An app can
// time Set as Background, or a screen to share, just before a key or a click
// it can foresee (Return, as the person types in its window; a click on a
// Next of its own, under the card). Both start on Cancel, and on them the
// pointer chooses no answer. The moment the card is up, Return and Space
// answer nothing and turn no switch, nor does a click on the duty's answer
// or a double click in the list, and the duty's answer is faint; on these
// two, which grant an app something, neither the arrows, Tab nor a click in
// the list choose either (a Right foreseen would have the Return after the
// hold grant). They answer once the question has been on screen 0.8 s from
// its first frame drawn, and 0.8 s from the last key or click before then.
// A click is taken as it is pressed: a mouse button or a finger pressed on
// the duty's answer or a switch while the question is held does nothing
// when let go after (as on a "hold to talk" of the app's, under the card).
// Nor does a press count for any question but the one it was pressed on:
// kept down as the same dialog asks again, as the next dialog's question
// comes when the first ends, or as the card is held anew with the keys
// back, and let go after the hold, it answers nothing and chooses nothing.
// A key held down answers nothing and turns no switch as it repeats. A card
// that gets the keys, first or back from another overlay, is held anew. A
// question that grants nothing starts on the duty's answer, and the pointer
// chooses there.
//
// The presses, clicks, touches and moves are QtTest's, to the card's
// window. QtTest has no key that repeats, so the card's key() is given one;
// and headless sway gives no window the keys (none is ever active), so the
// card is told of them coming and going (keysMoved()). The wiring from Qt's
// own events to both is pinned in tests/unit/shell/prompts-wiring.bats.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  Prompts.Prompts { id: prompts }

  Waiter {
    id: waiter
  }

  // Key presses and clicks to the card's window (the window this TestCase
  // is in); its helpers only, run by no test runner.
  TestCase {
    id: input
    name: "input"
    when: false
  }

  readonly property string socket: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/prompts.sock"
  property var heard: []
  property var heardOther: []

  Socket {
    id: duty
    path: test.socket
    parser: SplitParser { onRead: data => test.heard = test.heard.concat([data]) }
  }

  // A second dialog, whose question waits its turn behind the first's.
  Socket {
    id: other
    path: test.socket
    parser: SplitParser { onRead: data => test.heardOther = test.heardOther.concat([data]) }
  }

  // When the question on the card was held, and when it was let go.
  property double heldAt: 0
  property double freedAt: 0
  // How many questions' first frames were drawn while they were held, and
  // of those how many had their 0.8 s counted already as it was.
  property int drawn: 0
  property int early: 0

  Connections {
    target: prompts
    function onHeldChanged() {
      if (prompts.held) test.heldAt = Date.now()
      else test.freedAt = Date.now()
    }
    function onSyncedChanged() {
      if (!prompts.synced || !prompts.held) return
      test.drawn++
      if (prompts.counting) test.early++
    }
  }

  function say(object) {
    duty.write(JSON.stringify(object) + "\n")
    duty.flush()
  }

  function sayOther(object) {
    other.write(JSON.stringify(object) + "\n")
    other.flush()
  }

  function window() {
    return prompts.surface ? prompts.surface.contentItem : null
  }

  // Presses each key (a Qt.Key_ value), and lets it go.
  function press(...keys) {
    if (input.parent !== window()) input.parent = window()
    for (const key of keys) input.keyClick(key)
  }

  // The pointer moved onto <item>'s middle, no button pressed.
  function point(item) {
    if (input.parent !== window()) input.parent = window()
    input.mouseMove(item, item.width / 2, item.height / 2)
  }

  function click(item) {
    if (input.parent !== window()) input.parent = window()
    input.mouseClick(item)
  }

  // The card is up, and has the keys.
  function up() {
    return prompts.surface !== null && prompts.surface.visible && prompts.surface.keyCatcher.activeFocus
  }

  // The item that shows <text>, or null.
  function shownItem(text) {
    let found = null
    function walk(item) {
      if (!item || !item.visible || found) return
      if (item.text === text) found = item
      for (let i = 0; i < item.children.length; i++) walk(item.children[i])
    }
    walk(window())
    return found
  }

  // How opaque <item> is drawn: its opacity and that of all it is in.
  function shade(item) {
    let o = 1
    for (let i = item; i; i = i.parent) o *= i.opacity
    return o
  }

  // The duty's answer chosen, with the arrows.
  function chooseAnswer() {
    if (prompts.choice !== 1) press(Qt.Key_Right)
  }

  // Connects to the card, again at each look until it listens (its folder
  // is made first).
  function connected() {
    if (!duty.connected) duty.connected = true
    return duty.connected
  }

  // The dialog the card is on ends (the duty says done, unless the card
  // ended it), and the card listens again; then <then>.
  function end(then, done) {
    if (done) say({ type: "done" })
    waiter.when(() => !duty.connected && prompts.current === null, "the dialog ends",
      () => waiter.when(connected, "the card listens again", then))
  }

  function background(name) {
    say({ type: "ask", glyph: "picture", title: "Set as Background",
      text: "“Photos” asks to use a picture in ~/Pictures as the background: “" + (name || "sea.jpg") + "”.",
      accept: "Set Background", grants: true })
  }

  // A screen to share, asked in <words>.
  function shareQuestion(words) {
    return { type: "ask", glyph: "share", title: "Share Screen", text: words || "Choose what the app will see.", accept: "Share", grants: true,
      choices: [{ id: "screen:eDP-1", label: "Built-in display", glyph: "monitor", section: "Screens" },
                { id: "window:93", label: "Notes", glyph: "window", section: "Windows" }] }
  }

  Component.onCompleted: waiter.when(connected, "the card listens", firstCard)

  function firstCard() {
    background()
    waiter.when(up, "the card comes up with the keys", () => {
      check(prompts.held, "a question is held as it comes")
      check(shade(shownItem("Set Background")) <= 0.5 && shade(shownItem("Cancel")) === 1,
        "its duty's answer faint (" + shade(shownItem("Set Background")) + "), Cancel not")
      check(prompts.choice === 0, "one that grants the app something starts on Cancel")
      point(shownItem("Set Background"))
      check(prompts.choice === 0, "and the pointer on its duty's answer does not choose it")
      press(Qt.Key_Right, Qt.Key_Tab, Qt.Key_Return, Qt.Key_Enter)
      check(prompts.choice === 0 && !prompts.checking && prompts.current !== null,
        "at once, neither Right nor Tab chooses, and Return answers nothing")
      press(Qt.Key_Right)
      check(prompts.choice === 0, "nor does Right pressed once more")
      const yes = shownItem("Set Background")
      click(yes)
      check(yes !== null && !prompts.checking && prompts.current !== null, "nor does a click on the duty's answer")
      waiter.when(() => !prompts.held, "the question is let go", () => {
        check(test.freedAt - test.heldAt >= 750, "once it has been on screen 0.8 s (held " + (test.freedAt - test.heldAt) + " ms)")
        check(test.drawn === 1 && test.early === 0 && !prompts.counting,
          "the 0.8 s were counted from its first frame drawn, not from when it came")
        check(test.heard.length === 0, "nothing was answered while it was held")
        check(shade(shownItem("Set Background")) === 1, "and once it is let go its duty's answer is no longer faint")
        check(prompts.choice === 0, "so Right pressed while it was held leaves it on Cancel for the Return after (recheck134's P3)")
        chooseAnswer()
        press(Qt.Key_Return)
        check(prompts.checking, "then Return answers")
        waiter.when(() => test.heard.length === 1, "the duty hears the answer", () => {
          check(test.heard[0] === '{"type":"answer","values":{}}', "with the duty's answer, and nothing before it")
          end(resting, true)
        })
      })
    })
  }

  // recheck134's W1: the card maps under a pointer resting where the app's
  // own button was, and the person presses Return after the hold.
  function resting() {
    background()
    waiter.when(() => up() && shownItem("Set Background") !== null, "the second card comes up", () => {
      check(prompts.held && prompts.choice === 0, "it is held, on Cancel")
      point(shownItem("Set Background"))
      waiter.when(() => !prompts.held, "the second card is let go", () => {
        point(shownItem("Cancel"))
        point(shownItem("Set Background"))
        check(prompts.choice === 0, "the pointer resting on the duty's answer, or moved onto it after the hold, chooses nothing")
        const n = test.heard.length
        press(Qt.Key_Return)
        waiter.when(() => test.heard.length === n + 1, "the duty hears the Return", () => {
          check(test.heard[n] === '{"type":"cancel"}', "so Return after the hold cancels")
          end(covered, false)
        })
      })
    })
  }

  // recheck158: a card let go, its answer chosen, loses the keys to another
  // overlay (the polkit card, the lock) and has them back.
  property double backAt: 0

  function covered() {
    background()
    waiter.when(() => up() && shownItem("Set Background") !== null && !prompts.held, "a card to cover comes up, and is let go", () => {
      // A card that came up while another overlay had the keys.
      prompts.keysMoved(true)
      check(prompts.held, "the keys coming to it the first time, it is held anew")
      waiter.when(() => !prompts.held, "the card is let go once it has the keys", () => {
        chooseAnswer()
        prompts.keysMoved(true)
        check(!prompts.held, "the keys coming to a card that has them already hold nothing")
        prompts.keysMoved(false)
        check(!prompts.held, "nor do they going")
        prompts.keysMoved(true)
        test.backAt = Date.now()
        check(prompts.held && prompts.choice === 1, "back, it is held anew, on the answer chosen")
        coming()
      })
    })
  }

  // The card covered has its keys back.
  function coming() {
    const n = test.heard.length
    press(Qt.Key_Return)
    check(!prompts.checking && test.heard.length === n, "so Return at once answers nothing")
    waiter.when(() => !prompts.held, "the card is let go again", () => {
      check(test.freedAt - test.backAt >= 750, "0.8 s after it had the keys back (" + (test.freedAt - test.backAt) + " ms)")
      press(Qt.Key_Return)
      waiter.when(() => test.heard.length === n + 1, "the duty hears the Return", () => {
        check(test.heard[n] === '{"type":"answer","values":{}}', "then Return answers")
        end(clicks, true)
      })
    })
  }

  // recheck134's W2: clicks every 150 ms on the duty's answer, as on a
  // "Next, Next" the app laid out under the card.
  property int clicked: 0
  property double clickedAt: 0

  Timer {
    id: clicker
    interval: 150
    repeat: true
    onTriggered: {
      const yes = test.shownItem("Set Background")
      if (!yes || test.clicked >= 14) {
        stop()
        return
      }
      test.click(yes)
      test.clicked++
      test.clickedAt = Date.now()
    }
  }

  function clicks() {
    background()
    waiter.when(() => up() && shownItem("Set Background") !== null, "the third card comes up", () => {
      const n = test.heard.length
      clicker.start()
      waiter.seconds = 5
      waiter.when(() => !clicker.running, "the clicks end", () => {
        waiter.seconds = 3
        check(test.clicked === 14 && test.heard.length === n && prompts.held,
          "14 clicks on the duty's answer, 150 ms apart, answer nothing, and it is held still")
        waiter.when(() => !prompts.held, "the clicked card is let go", () => {
          check(test.freedAt - test.clickedAt >= 750, "0.8 s after the last click (" + (test.freedAt - test.clickedAt) + " ms)")
          check(test.heard.length === n, "nothing was answered while it was held")
          const yes = shownItem("Set Background")
          if (yes) click(yes)
          waiter.when(() => test.heard.length === n + 1, "the duty hears the click", () => {
            check(test.heard[n] === '{"type":"answer","values":{}}', "then a click on the duty's answer answers")
            end(pressed, true)
          })
        })
      })
    })
  }

  property double keyAt: 0

  // The point in the card's window at <item>'s middle.
  function middle(item) {
    return item.mapToItem(window(), item.width / 2, item.height / 2)
  }

  // recheck158's P4: the mouse pressed on the duty's answer while the
  // question is held, kept down until the hold is over (as the app asked),
  // and let go.
  function pressed() {
    background()
    waiter.when(() => up() && prompts.counting && shownItem("Set Background") !== null, "a card to press on comes up", () => {
      const yes = shownItem("Set Background")
      const n = test.heard.length
      if (input.parent !== window()) input.parent = window()
      input.mousePress(yes, yes.width / 2, yes.height / 2)
      test.keyAt = Date.now()
      waiter.when(() => !prompts.held, "the pressed card is let go", () => {
        check(test.freedAt - test.keyAt >= 750, "0.8 s after the press (" + (test.freedAt - test.keyAt) + " ms)")
        input.mouseRelease(yes, yes.width / 2, yes.height / 2)
        waiter.stays(() => test.heard.length === n && !prompts.checking && prompts.current !== null,
          "the mouse pressed on the duty's answer while held and let go after answers nothing", () => end(touched, true))
      })
    })
  }

  // recheck158's P7: the same with a finger; then a tap once the question is
  // let go answers.
  function touched() {
    background()
    waiter.when(() => up() && prompts.counting && shownItem("Set Background") !== null, "a card to touch comes up", () => {
      const at = middle(shownItem("Set Background"))
      const n = test.heard.length
      if (input.parent !== window()) input.parent = window()
      const finger = input.touchEvent(window())
      finger.press(0, window(), at.x, at.y).commit()
      waiter.when(() => !prompts.held, "the touched card is let go", () => {
        finger.release(0, window(), at.x, at.y).commit()
        waiter.stays(() => test.heard.length === n && !prompts.checking && prompts.current !== null,
          "a finger pressed on the duty's answer while held and lifted after answers nothing", () => {
          const tap = input.touchEvent(window())
          tap.press(0, window(), at.x, at.y).commit()
          tap.release(0, window(), at.x, at.y).commit()
          waiter.when(() => test.heard.length === n + 1, "the duty hears the tap", () => {
            check(test.heard[n] === '{"type":"answer","values":{}}', "then a tap on the duty's answer answers")
            end(switched, true)
          })
        })
      })
    })
  }

  function switchCard() {
    say({ type: "ask", glyph: "share", title: "Share Screen", text: "Choose what the app will see.", accept: "Share", grants: true,
      choices: [{ id: "screen:eDP-1", label: "Built-in display", glyph: "monitor", section: "Screens" }],
      toggles: [{ id: "remember", label: "Let the app share it again without asking", value: false }] })
  }

  // recheck158's P9: the mouse pressed on a switch's words while the
  // question is held, and let go after; then on the switch itself.
  function switched() {
    switchCard()
    waiter.when(() => up() && prompts.counting && shownItem("Let the app share it again without asking") !== null, "a card with a switch comes up", () => {
      const words = shownItem("Let the app share it again without asking")
      if (input.parent !== window()) input.parent = window()
      input.mousePress(words, words.width / 2, words.height / 2)
      waiter.when(() => !prompts.held, "the card with a switch is let go", () => {
        input.mouseRelease(words, words.width / 2, words.height / 2)
        waiter.stays(() => prompts.toggleStates[0] === false,
          "the switch's words pressed while held and let go after turn nothing", () => end(knob, true))
      })
    })
  }

  function knob() {
    switchCard()
    waiter.when(() => up() && prompts.counting && shownItem("Let the app share it again without asking") !== null, "the card with a switch comes up again", () => {
      const line = shownItem("Let the app share it again without asking").parent
      if (input.parent !== window()) input.parent = window()
      input.mousePress(line, 10, line.height / 2)
      waiter.when(() => !prompts.held, "the card with a switch is let go again", () => {
        input.mouseRelease(line, 10, line.height / 2)
        waiter.stays(() => prompts.toggleStates[0] === false,
          "nor does the switch itself, pressed while held and let go after", () => {
          input.mouseClick(line, 10, line.height / 2)
          check(prompts.toggleStates[0] === true, "then a click on it turns it")
          end(listed, true)
        })
      })
    })
  }

  // recheck183's P15: an entry in the list of a question that grants an app
  // something, pressed while it is held and let go after, chooses nothing;
  // nor does one pressed once it is let go, kept down as the dialog asks
  // again, and let go after the new question's hold.
  function listed() {
    say(shareQuestion())
    waiter.when(() => up() && prompts.counting && shownItem("Notes") !== null, "a list to press in comes up", () => {
      const entry = shownItem("Notes")
      if (input.parent !== window()) input.parent = window()
      input.mousePress(entry, entry.width / 2, entry.height / 2)
      waiter.when(() => !prompts.held, "the list pressed in is let go", () => {
        input.mouseRelease(entry, entry.width / 2, entry.height / 2)
        waiter.stays(() => prompts.chosenId === "screen:eDP-1",
          "an entry pressed while held and let go after chooses nothing", () => {
          const at = middle(shownItem("Notes"))
          input.mousePress(window(), at.x, at.y)
          say(shareQuestion("Choose what the app will see, again."))
          waiter.when(() => prompts.held && prompts.ask.text.indexOf("again") >= 0, "the list's new question is held", () => {
            waiter.when(() => !prompts.held, "the list's new question is let go", () => {
              input.mouseRelease(window(), at.x, at.y)
              waiter.stays(() => prompts.chosenId === "screen:eDP-1",
                "nor does an entry pressed on the question before, let go after the new one's hold", () => end(again, true))
            })
          })
        })
      })
    })
  }

  // recheck183's P10: the duty's answer pressed once the question is let
  // go, and kept down as the same dialog asks a new question, laid out the
  // same; let go after the new question's hold, it answers nothing.
  function again() {
    background()
    waiter.when(() => up() && !prompts.held && shownItem("Set Background") !== null, "a card to press on as it asks again comes up, and is let go", () => {
      const at = middle(shownItem("Set Background"))
      const n = test.heard.length
      if (input.parent !== window()) input.parent = window()
      input.mousePress(window(), at.x, at.y)
      background("sky.jpg")
      waiter.when(() => prompts.held && prompts.ask.text.indexOf("sky") >= 0, "the new question is held", () => {
        waiter.when(() => !prompts.held, "the new question is let go", () => {
          input.mouseRelease(window(), at.x, at.y)
          waiter.stays(() => test.heard.length === n && !prompts.checking && prompts.current !== null,
            "the duty's answer pressed on a question, let go after the next one's hold, answers nothing", () => end(closed, true))
        })
      })
    })
  }

  // recheck183's P11: the duty's answer pressed once the question is let
  // go; the app ends its request under it, and the next dialog's question,
  // a screen to share, comes up on the card. Let go after its hold, the
  // press answers nothing.
  function closed() {
    background()
    waiter.when(() => up() && !prompts.held && shownItem("Set Background") !== null, "a card to end under a press comes up, and is let go", () => {
      other.connected = true
      waiter.when(() => other.connected, "a second dialog connects", () => {
        sayOther(shareQuestion())
        waiter.when(() => prompts.dialogs.length === 2, "its question waits its turn", () => {
          const at = middle(shownItem("Set Background"))
          const n = test.heardOther.length
          if (input.parent !== window()) input.parent = window()
          input.mousePress(window(), at.x, at.y)
          say({ type: "done" })
          waiter.when(() => prompts.held && prompts.ask.title === "Share Screen", "the second dialog's question is held", () => {
            waiter.when(() => !prompts.held, "the second dialog's question is let go", () => {
              input.mouseRelease(window(), at.x, at.y)
              waiter.stays(() => test.heardOther.length === n && !prompts.checking && prompts.current !== null,
                "the duty's answer pressed on a question that ended, let go after the next dialog's hold, answers nothing", () => {
                sayOther({ type: "done" })
                waiter.when(() => !other.connected, "the second dialog ends", () => end(keysBack, false))
              })
            })
          })
        })
      })
    })
  }

  // recheck183's P13: the duty's answer pressed once the question is let
  // go, and kept down as the keys go to another overlay and come back,
  // which holds it anew; let go after, it answers nothing.
  function keysBack() {
    background()
    waiter.when(() => up() && !prompts.held && shownItem("Set Background") !== null, "a card to press on as its keys go comes up, and is let go", () => {
      const yes = shownItem("Set Background")
      const n = test.heard.length
      if (input.parent !== window()) input.parent = window()
      input.mousePress(yes, yes.width / 2, yes.height / 2)
      prompts.keysMoved(false)
      prompts.keysMoved(true)
      check(prompts.held, "the keys back, the pressed card is held anew")
      waiter.when(() => !prompts.held, "the card held anew is let go", () => {
        input.mouseRelease(yes, yes.width / 2, yes.height / 2)
        waiter.stays(() => test.heard.length === n && !prompts.checking && prompts.current !== null,
          "the duty's answer pressed before the keys went and came back, let go after, answers nothing", () => end(share, true))
      })
    })
  }

  function share() {
    say({ type: "ask", glyph: "share", title: "Share Screen", text: "Choose what the app will see.", accept: "Share", grants: true,
      choices: [{ id: "screen:eDP-1", label: "Built-in display", glyph: "monitor", section: "Screens" },
                { id: "window:93", label: "Notes", glyph: "window", section: "Windows" }],
      toggles: [{ id: "remember", label: "Let the app share it again without asking", value: false }] })
    waiter.when(() => up() && shownItem("Notes") !== null && prompts.synced, "the share card comes up with the keys", () => {
      const n = test.heard.length
      check(prompts.held && prompts.choice === 0, "the next question is held as it comes too, on Cancel")
      press(Qt.Key_Space, Qt.Key_Return)
      check(prompts.toggleStates[0] === false && !prompts.checking, "at once, Space turns no switch and Return answers nothing")
      if (input.parent !== window()) input.parent = window()
      input.mouseDoubleClickSequence(shownItem("Notes"))
      test.keyAt = Date.now()
      check(prompts.chosenId === "screen:eDP-1" && !prompts.checking, "a double click in the list chooses nothing, and answers nothing")
      press(Qt.Key_Down)
      check(prompts.chosenId === "screen:eDP-1", "nor does the arrow down")
      // recheck134's W2: Right late in the hold, and Return 0.6 s after
      // it, once a hold from the last click would have ended.
      waiter.when(() => Date.now() - test.keyAt >= 400, "0.4 s after the double click", () => {
        check(prompts.held, "the share card is held still")
        press(Qt.Key_Right)
        test.keyAt = Date.now()
        waiter.when(() => Date.now() - test.keyAt >= 600, "0.6 s after Right", () => {
          press(Qt.Key_Return)
          test.keyAt = Date.now()
          check(prompts.choice === 0 && prompts.held && !prompts.checking && test.heard.length === n,
            "Right chose nothing and held it longer: Return 0.6 s after it answers nothing")
          waiter.when(() => !prompts.held, "the share question is let go", () => {
            check(test.freedAt - test.keyAt >= 750, "0.8 s after the last key (" + (test.freedAt - test.keyAt) + " ms)")
            check(test.heard.length === n, "nothing was answered while it was held")
            prompts.key(Qt.Key_Space, true, -1)
            check(prompts.toggleStates[0] === false, "Space held down, repeating, turns no switch")
            press(Qt.Key_Space, Qt.Key_Down)
            chooseAnswer()
            prompts.key(Qt.Key_Return, true, -1)
            prompts.key(Qt.Key_Enter, true, -1)
            check(!prompts.checking && test.heard.length === n, "nor does Return or Enter held down answer")
            press(Qt.Key_Return)
            waiter.when(() => test.heard.length === n + 1, "the duty hears the share's answer", () => {
              check(test.heard[n] === '{"type":"answer","values":{"choice":"window:93","remember":"true"}}',
                "then Space turns the switch, the arrows choose, and Return answers")
              end(plain, true)
            })
          })
        })
      })
    })
  }

  // A question that grants nothing: the pointer chooses there. The pointer
  // leaves the list first, so that the card does not come up under it.
  function plain() {
    if (window()) {
      input.parent = window()
      input.mouseMove(window(), 2, 2)
    }
    say({ type: "ask", glyph: "drive", title: "Unlock", text: "Mount the drive “Backup”?", accept: "Mount" })
    waiter.when(() => up() && shownItem("Mount") !== null, "a question that grants nothing comes up", () => {
      check(prompts.choice === 1, "it starts on the duty's answer")
      check(shade(shownItem("Mount")) <= 0.5, "faint while it is held, there too")
      point(shownItem("Cancel"))
      check(prompts.choice === 0, "and the pointer on Cancel chooses it")
      point(shownItem("Mount"))
      const n = test.heard.length
      press(Qt.Key_Left)
      check(prompts.choice === 0, "the arrows choose on it while it is held")
      press(Qt.Key_Right, Qt.Key_Return)
      check(prompts.choice === 1 && !prompts.checking && test.heard.length === n, "but Return answers nothing")
      waiter.when(() => !prompts.held, "the question that grants nothing is let go", () => {
        // recheck158: kept down from then, Return would answer at its first
        // repeat, where keys repeat after a long while.
        prompts.key(Qt.Key_Return, true, -1)
        check(prompts.choice === 1 && !prompts.checking && test.heard.length === n,
          "nor, once it is let go, does Return held down, repeating, on its duty's answer")
        press(Qt.Key_Escape)
        waiter.when(() => test.heard.length === n + 1, "the duty hears Escape", () => {
          check(test.heard[n] === '{"type":"cancel"}', "Escape cancels")
          end(typed, false)
        })
      })
    })
  }

  // A passphrase: Return in its field answers, but not held down.
  function typed() {
    say({ type: "ask", glyph: "drive", title: "Unlock", text: "“Backup” is encrypted.", fields: [{ id: "pass", label: "Passphrase", secret: true }], accept: "Unlock" })
    waiter.when(() => window() !== null && shownItem("Passphrase") !== null && !prompts.held, "a question with a field comes up, and is let go", () => {
      const n = test.heard.length
      if (input.parent !== window()) input.parent = window()
      input.keyClick("p")
      input.keyClick("w")
      prompts.key(Qt.Key_Return, true, 0)
      check(!prompts.checking && test.heard.length === n, "Return held down in a field answers nothing")
      press(Qt.Key_Return)
      waiter.when(() => test.heard.length === n + 1, "the duty hears the passphrase", () => {
        check(test.heard[n] === '{"type":"answer","values":{"pass":"pw"}}', "Return pressed in it answers, with what was typed")
        check(test.drawn === 21 && test.early === 0,
          "each of the eighteen questions' 0.8 s, and the three held anew, were counted from a frame drawn (" + test.early + " of " + test.drawn + " before)")
        console.log("DONE")
        Qt.quit()
      })
    })
  }
}
