import QtQuick
import QtTest

// Whether a window can be used with no pointer at all: walk() goes round it
// with Tab and says, a line each, which stop has no name for a screen reader
// or looks the same with the keys as without, and what can be clicked but is
// in no stop.
TestCase {
  id: keys
  name: "keys"
  when: false

  // Types that keys reach another way than by Tab.
  property var others: []

  function isKind(item, kinds) {
    return kinds.some(kind => String(item).startsWith(kind + "_") || String(item).startsWith("QQuick" + kind + "("))
  }

  function parents(item) {
    const found = []
    for (let up = item; up; up = up.parent) found.push(up)
    return found
  }

  function all(item, match) {
    if (!item.visible) return []
    return Array.from(item.children).reduce((found, child) => found.concat(all(child, match)), match(item) ? [item] : [])
  }

  // What a click on <item> would be taken by.
  function clickable(item) {
    if (!item.enabled || item.width <= 0 || item.height <= 0) return false
    return item.containsMouse !== undefined && item.cursorShape === Qt.PointingHandCursor
      || Array.from(item.resources).some(one => one.tapCount !== undefined && one.enabled)
  }

  function nameOf(item) {
    const named = parents(item).slice(0, 4).find(up => up.Accessible.name !== "")
    return named ? named.Accessible.name : ""
  }

  function words(item) {
    const text = all(item, one => typeof one.text === "string" && one.text !== "")[0]
    return String(item).replace(/_QML.*|\(.*/, "") + " “" + (nameOf(item) || (text ? text.text : "")) + "” in "
      + parents(item).slice(1, 6).map(up => String(up).replace(/_QML.*|\(.*/, "")).join(" < ")
  }

  // How <item> looks, as far as the keys on it can change that.
  function look(item) {
    return JSON.stringify(all(item, () => true).map(one => [one.edgeState, one.fillState, one.cursorVisible, one.opacity,
      String(one.color), one.border?.width, String(one.border?.color)]))
  }

  function walk(content) {
    const window = content.Window.window
    const first = window.activeFocusItem
    const stops = [], said = []
    let lit = ""
    for (let i = 0; i < 300; i++) {
      const last = stops[stops.length - 1]
      keyClick(Qt.Key_Tab)
      const at = window.activeFocusItem
      if (last && last !== at && look(last) === lit) said.push("nothing shows the keys on " + words(last))
      if (!at || stops.includes(at)) break
      stops.push(at)
      lit = look(at)
      // A field's role is Qt's, and there only for a screen reader.
      if (nameOf(at) === "" || at.cursorPosition === undefined && parents(at).slice(0, 4).every(up => up.Accessible.role === Accessible.NoRole))
        said.push("no name or role for " + words(at))
    }
    for (const item of all(content, clickable))
      if (!parents(item).some(up => stops.includes(up) || isKind(up, others)) && !stops.some(stop => parents(stop).includes(item)))
        said.push("no key gets to " + words(item))
    if (first) first.forceActiveFocus()
    console.info("keys: " + stops.length + " stops: " + stops.map(nameOf).join(", "))
    return said
  }
}
