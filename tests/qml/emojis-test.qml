// platform: wayland
// warns: QWaylandTextInputv3
// stub: bin/nova-menu-emoji-insert record
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/emojis" as Emojis
import "plugins/emojis/EmojiSearch.js" as EmojiSearch

// The emoji picker: what a search finds, in Nova's own list too; those used
// last, first; and its grid, in the middle of the card.
ShellRoot {
  id: test

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter { id: waiter }

  FileView {
    id: installed
    path: Quickshell.env("TEST_PLUGINS") + "/emojis/emojis.json"
    blockLoading: true
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    const list = EmojiSearch.parse('[{"e":"🥴","k":"woozy face intoxicated"},{"e":"😺","k":"grinning cat"},{"e":"🙀","k":"Weary cat"},{"e":"🏷️","k":"label (category)"},{"e":"😍","k":"smiling face with heart-eyes"}]')
    const find = (query, used) => EmojiSearch.search(list, query, used || []).join("")
    check(find("") === "🥴😺🙀🏷️😍", "nothing typed: every emoji, in the list's order")
    check(find(" CAT ") === "😺🙀🏷️🥴", "a word that begins with what is typed comes before one with it inside")
    check(find("heart_eyes") === "😍" && find("heart-eyes") === "😍" && find("heart eyes") === "😍", "names joined by _, - or a space")
    check(find("cat", ["🙀", "😍"]) === "🙀😺🏷️🥴" && find("", ["😍"]) === "😍🥴😺🙀🏷️", "those used last come first, where they match")

    let used = EmojiSearch.parseUsed("broken")
    for (let i = 0; i < 30; i++) used = EmojiSearch.usedNow(used, String(i % 20))
    check(used.length === 18 && used[0] === "9" && new Set(used).size === 18, "18 are remembered, each once")
    check(EmojiSearch.parseUsed(JSON.stringify(used)).join() === used.join() && EmojiSearch.parseUsed("{}").length === 0, "and read back")

    const all = EmojiSearch.parse(installed.text())
    const first = query => EmojiSearch.search(all, query, [])[0]
    const wrong = [["cat", "😺"], ["lock", "🔒"], ["thumbs up", "👍"], ["partying_face", "🥳"], ["t-shirt", "👕"], ["italy", "🇮🇹"], ["face_with_tears_of_joy", "😂"], ["heart red", "❤️"], ["smile cat", "😺"]].filter(pair => first(pair[0]) !== pair[1])
    check(all.length > 1800 && wrong.length === 0, "Nova's list finds an emoji by its name (" + wrong.map(pair => pair[0] + " → " + first(pair[0])).join("; ") + ")")

    picker.all = all
    surface(picker).hyprland = { activeToplevel: { address: "a1" } }
    picker.open()
    waiter.when(() => grid() && grid().width > 0 && grid().count > 1000, "the picker opens", window)
  }

  Emojis.Emojis { id: picker }

  // The window the picker is drawn in.
  function surface(picker) {
    for (let i = 0; i < picker.data.length; i++) if (picker.data[i] && picker.data[i].surfaceName !== undefined) return picker.data[i]
    return null
  }

  function grid() {
    const walk = object => {
      for (let i = 0; object && object.data && i < object.data.length; i++) {
        const found = object.data[i].cellWidth !== undefined ? object.data[i] : walk(object.data[i])
        if (found) return found
      }
      return null
    }
    return walk(picker)
  }

  FileView { id: callsFile; path: Quickshell.env("HOME") + "/stub-calls"; blockAllReads: true; printErrors: false }
  function calls() {
    callsFile.reload()
    return callsFile.text().trim()
  }

  function press(key) { picker.stepKeys({ key: key, modifiers: Qt.NoModifier, accepted: false }) }

  function window() {
    const cells = grid()
    const rows = Math.floor(cells.height / cells.cellHeight)
    const peek = cells.height - rows * cells.cellHeight
    check(cells.contentY === cells.originY && picker.cursor === 0, "it opens at its top")
    const font = Array.from(cells.itemAtIndex(0).children).find(child => child.fontInfo).font.family
    check(font === "emoji", "each in the font for emoji (" + font + ")")
    const left = cells.x
    const right = cells.parent.width - cells.x - cells.width
    check(rows === 8 && peek > 10 && peek < cells.cellHeight / 2 + 2 && Math.abs(left - right) <= 1, "eight rows and a peek at the next, as far from the one side of the card as from the other (" + rows + " rows and " + peek + ", " + left + " and " + right + ")")
    press(Qt.Key_Down)
    press(Qt.Key_Right)
    check(picker.cursor === picker.columns + 1, "the arrows go by row and column")
    press(Qt.Key_Home)
    press(Qt.Key_Up)
    press(Qt.Key_Up)
    check(picker.cursor === 0, "and stop at the top")
    picker.search("cat")
    press(Qt.Key_Return)
    waiter.when(() => calls() !== "", "Return puts it into the window it was opened over", () => {
      check(calls() === "nova-menu-emoji-insert 😺 a1" && !picker.opened, "and the picker closes (" + calls() + ")")
      picker.open()
      check(picker.found[0] === "😺" && picker.found.length === picker.all.length, "the next time it is the first")
      console.log("DONE")
      Qt.quit()
    })
  }
}
