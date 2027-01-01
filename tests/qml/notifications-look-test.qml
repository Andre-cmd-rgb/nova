// platform: wayland
// scale: 1.6
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "lib"
import "plugins/notifications" as Notifications
import "plugins/osd" as Osd

// Toasts, their list and the volume's display at their worst: at a scale of
// 1.6, in a dark and a light theme, at twice the text's size, with words in
// other scripts, words without a space, and buttons longer than the card.
// Nothing is drawn past a card's edge, nor cut without a mark, and a toast's
// edges are on whole pixels. Pictures go to /tmp/nova-shots, for a look.
ShellRoot {
  id: test

  Component { id: sent; SentNotification { expireTimeout: 30000 } }

  // A bar with one thing on it, as far as a panel asks of one.
  PanelWindow {
    id: strip
    anchors { top: true; left: true; right: true }
    implicitHeight: 28
    color: Commons.Color.background
    Item { id: thing; x: 20; width: 20; height: 28 }
  }
  property Item bar: Item {
    readonly property int thickness: 28
    readonly property bool tucked: false
    readonly property string fontFamily: "monospace"
    readonly property color textColour: "white"
    readonly property string focusedOutput: ""
    readonly property var slots: [thing]
    readonly property var buttons: []
    property var popup: null
    function slotsOf(id) { return [] }
    function screenOf(slot) { return strip.screen.name }
    function windowOf(slot) { return strip }
    function inWindow(item, window) { return window === strip }
    function claimPopup(key, open) { popup = open ? key : null }
  }
  Notifications.Service {
    id: service
    shell: QtObject {
      property var shellConfig: ({})
      property var bar: test.bar
      function serviceFor(id) { return null }
    }
  }
  Osd.Osd { id: osd }

  readonly property string icons: "file://" + Quickshell.env("TEST_PLUGINS") + "/../../../icons/hicolor/scalable/apps/"
  readonly property var messages: [
    { appName: "Banking", summary: "Überweisungsbestätigung erforderlich", body: "Donaudampfschifffahrtsgesellschaftskapitänswitwenrentenauszahlung https://example.com/a/very/long/address/without/a/single/space/in/it/at/all.html", urgency: 2,
      actions: [{ identifier: "a", text: "Ohne weitere Nachfrage sofort und endgültig freigeben" }, { identifier: "b", text: "Ablehnen" }] },
    { appName: "رسائل", summary: "ليلى", body: "هل نلتقي غدًا في الساعة <b>العاشرة</b> أمام المحطة؟", image: icons + "nova-app-store.svg", hasInlineReply: true, inlineReplyPlaceholder: "رد",
      actions: [{ identifier: "read", text: "وضع علامة مقروء" }] },
    { appName: "カレンダー", summary: "会議は三時からです", body: "会議室はいつもの場所ではなく、二階の奥の部屋になりました。" },
    { appName: "Files", summary: "a-file-with-a-name-that-goes-on-and-on-and-has-no-space-in-it-anywhere.tar.zst", body: "3 minutes left", hints: { value: 40 } }
  ]
  function send() {
    messages.forEach((message, at) => service.arrive(sent.createObject(test, Object.assign({ id: at + 1 }, message))))
  }

  FileView {
    id: palette
    path: Quickshell.env("TEST_PLUGINS") + "/../../themes/" + test.theme + "/colors.toml"
    blockAllReads: true
  }
  property string theme: "tokyo-night"
  function dress(name, size) {
    theme = name
    Commons.Color.loadShell("[font]\nbase-size = " + size + "\n")
    Commons.Color.loadColors(palette.text())
  }

  function all(item, test, found) {
    found = found || []
    for (const child of item.children) {
      if (!child.visible) continue
      if (test(child)) found.push(child)
      all(child, test, found)
    }
    return found
  }
  function box(item) {
    const at = item.mapToItem(null, 0, 0)
    return { left: at.x, top: at.y, right: at.x + item.width, bottom: at.y + item.height }
  }
  function within(inner, outer) {
    return inner.left >= outer.left - 0.5 && inner.right <= outer.right + 0.5 && inner.top >= outer.top - 0.5 && inner.bottom <= outer.bottom + 0.5
  }
  // What is drawn past <item>'s edges: words, or a button.
  function spilt(item) {
    const edges = box(item)
    return all(item, one => one.contentWidth !== undefined && one.text || one.clicked !== undefined && one.text)
      .filter(one => !within(box(one), edges) || one.contentWidth > one.width + 1)
      .map(one => one.text)
  }
  readonly property var window: service.windows[0]
  function cards() {
    return all(window.contentItem, item => item.swiped !== undefined)
  }
  // Those there is room for.
  function settled() {
    const piles = all(window.contentItem, item => item.spread !== undefined)
    return piles.length > 0 && piles.every(pile => pile.x === 0 && pile.opacity === 1)
  }
  property string over: ""
  function neat(items) {
    over = items.map(spilt).filter(one => one.length > 0).join(" | ")
    if (over) throw new Error("past the edge: " + over)
    return items.length > 0
  }
  function sharp() {
    const sides = cards().reduce((all, card) => all.concat(Object.values(box(card))), []).map(side => side * window.devicePixelRatio)
    const off = sides.filter(side => Math.abs(side - Math.round(side)) > 0.02)
    if (off.length) throw new Error("between two pixels: " + off.map(side => side.toFixed(2)).join(" "))
    return window.devicePixelRatio === 1.6
  }
  function entries() {
    return all(service.list.contentItem, item => item.hasCursor !== undefined && item.press !== undefined)
  }

  property bool taken: false
  Process {
    id: camera
    onExited: test.taken = true
  }
  function shoot(name) {
    taken = false
    camera.command = ["sh", "-c", "mkdir -p /tmp/nova-shots/notifications && grim \"/tmp/nova-shots/notifications/$1.png\"", "sh", name]
    camera.running = true
  }

  Waiter {
    id: waiter
    seconds: 5
  }

  function dressed(name, theme, size) {
    return [
      [name + ": the toasts", () => {
        dress(theme, size)
        send()
      }, () => settled()],
      ["  a picture of them", () => shoot("look-toasts-" + name), () => taken],
      ["  are neat", () => {}, () => neat(cards())],
      ["  and sharp", () => {}, sharp],
      ["  their list", () => service.showHistory(), () => service.listing && entries().length > 0 && all(service.list.contentItem, item => item.contentFades !== undefined)[0].opacity === 1],
      ["  a picture of it", () => shoot("look-list-" + name), () => taken],
      ["  is neat", () => {}, () => neat(entries())],
      ["  the volume", () => {
        service.showHistory()
        service.clear(service.now)
        osd.open(JSON.stringify({ icon: "volume", value: 40, duration: 0 }))
      }, () => service.list === null && osd.card.visible && osd.card.opacity === 1],
      ["  a picture of it", () => shoot("look-volume-" + name), () => taken],
      ["  a message too long", () => osd.open(JSON.stringify({ icon: "microphone-muted", message: "Donaudampfschifffahrtsgesellschaftskapitän ".repeat(4), duration: 0 })), () => osd.card.opacity === 1 && osd.card.width > strip.width / 2 && osd.card.width < strip.width],
      ["  a picture of it", () => shoot("look-message-" + name), () => taken],
      ["  gone", () => osd.close(), () => !osd.seen]
    ]
  }
  property var steps: [].concat(dressed("dark", "tokyo-night", 12), dressed("light", "rose-pine", 12), dressed("light-large", "rose-pine", 24), dressed("dark-large", "tokyo-night", 24))
  function next() {
    const step = steps.shift()
    if (!step) {
      console.log("DONE")
      return Qt.quit()
    }
    step[1]()
    waiter.when(step[2], step[0], () => {
      console.log("ok   " + step[0])
      next()
    })
  }
  Component.onCompleted: waiter.when(() => strip.width > 0, "the bar is there", next)
}
