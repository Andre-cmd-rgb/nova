import QtQuick
import Quickshell
import "plugins/settings" as Settings
import "plugins/settings/TrayIcons.js" as TrayIcons
import "plugins/bar/widgets/tray/TrayList.js" as TrayList

// The Bar page's tray icons, with stand-ins: a row for each in the tray and each
// hidden one, by its app's name, with a switch that hides it, its name kept,
// or shows it again. Two apps that share an Id (Electron's) have a row each,
// and the bar hides only the one hidden.
ShellRoot {
  id: test

  property Item stage: Item { width: 600 }
  FloatingWindow { implicitWidth: 600; implicitHeight: 400; Item { id: seen; anchors.fill: parent } }
  property var ran: []

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(got, want, what) {
    const ok = JSON.stringify(got) === JSON.stringify(want)
    check(ok, what + (ok ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  // Every Item under <item> for which <keep> holds.
  function all(item, keep) {
    let out = []
    for (const child of item.children) {
      if (keep(child)) out.push(child)
      out = out.concat(all(child, keep))
    }
    return out
  }

  Component {
    id: made
    Settings.TrayIconsView {
      width: 600
      run: (argv, changes) => { test.ran = test.ran.concat([{ argv: argv, changes: changes }]) }
    }
  }

  Component.onCompleted: Qt.callLater(run)

  function run() {
    // The rows.
    const icons = [{ id: "steam", title: "Steam" }, { id: "telegram", title: "", tooltipTitle: " Telegram\n " },
      { id: "steam", title: "Steam" }, { id: "", title: "No id" }, { id: "quiet", title: "" }]
    same(TrayIcons.rows(icons, ["blueman", "telegram"], { blueman: "Bluetooth" }), [
      { id: "blueman", name: "Bluetooth", hidden: true, here: false },
      { id: "quiet", name: "quiet", hidden: false, here: true },
      { id: "steam", name: "Steam", hidden: false, here: true },
      { id: "telegram", name: "Telegram", hidden: true, here: true }],
      "each icon in the tray once and each hidden one, by name; one that says nothing by its id")

    // Electron's apps count the same Ids, and have no title but the tooltip's:
    // Discord and Slack are two rows, and hiding one hides it alone, whether
    // the other runs or not.
    const discord = { id: "chrome_status_icon_1", title: "", tooltipTitle: "Discord" }
    const slack = { id: "chrome_status_icon_1", title: "", tooltipTitle: "Slack" }
    const chats = [discord, slack]
    same(TrayIcons.rows(chats, [], {}).map(row => [row.id, row.name]),
      [["chrome_status_icon_1\tDiscord", "Discord"], ["chrome_status_icon_1\tSlack", "Slack"]], "two apps, one Id: a row each")
    const away = [TrayIcons.rows([discord], [], {})[0].id]
    same(away, ["chrome_status_icon_1\tDiscord"], "known by its Id and title, though it runs alone")
    same(TrayList.shown(chats, away).map(item => item.tooltipTitle), ["Slack"], "the bar leaves out Discord alone")
    same(TrayIcons.rows(chats, away, {}).map(row => [row.name, row.hidden]), [["Discord", true], ["Slack", false]],
      "and Settings shows it so")
    same(TrayIcons.rows([], away, {}), [{ id: "chrome_status_icon_1\tDiscord", name: "Discord", hidden: true, here: false }],
      "gone, it is listed by its title")
    // An Id kept alone, as earlier releases did, hides both; showing one
    // keeps the other hidden by its own key.
    same(TrayList.shown(chats, ["chrome_status_icon_1"]), [], "an Id alone hides every icon with it")
    same(TrayIcons.rows(chats, ["chrome_status_icon_1"], {}).map(row => row.hidden), [true, true], "both rows off")
    same(TrayIcons.show(["a", "chrome_status_icon_1"], "chrome_status_icon_1\tSlack", chats), ["a", "chrome_status_icon_1\tDiscord"],
      "Slack shown: Discord stays hidden")
    same(TrayIcons.show(["steam", "steam\tSteam", "b"], "steam", []), ["b"], "an Id shown with what else named it")
    // Any other Id is the icon whatever its title says.
    same(TrayList.shown([{ id: "telegram", title: "Telegram (3)" }], ["telegram"]), [], "a title that changes keeps it hidden")
    const steams = [{ id: "steam", title: "Steam" }, { id: "steam", title: "Steam Beta" }]
    same(TrayIcons.rows(steams, [], {}).map(row => row.id), ["steam\tSteam", "steam\tSteam Beta"],
      "any Id two apps share, by its titles")

    // The view: switches on for the shown, off for the hidden.
    const view = made.createObject(test.stage, { items: icons, info: { hiddenTray: ["blueman", "telegram"], hiddenTrayNames: { blueman: "Bluetooth" } } })
    check(view.visible, "the section shows while there is an icon to list")
    const toggles = () => all(view, item => item.label !== undefined && item.checked !== undefined && item.detail !== undefined)
    same(toggles().map(t => [t.label, t.checked, t.detail]), [["Bluetooth", false, "Not running"], ["quiet", true, ""],
      ["Steam", true, ""], ["Telegram", false, ""]], "a switch for each, on while it shows in the bar")

    toggles()[2].clicked()
    same(test.ran.map(r => r.argv), [
      ["nova-bar", "set", "nova.tray", "names", '{"blueman":"Bluetooth","steam":"Steam"}', "--json"],
      ["nova-bar", "set", "nova.tray", "hidden", '["blueman","telegram","steam"]', "--json"]],
      "Steam's switch turned off: its name kept, then its id hidden")
    same(test.ran.map(r => r.changes), [{ hiddenTrayNames: { blueman: "Bluetooth", steam: "Steam" } },
      { hiddenTray: ["blueman", "telegram", "steam"] }], "and Settings shows both at once")

    test.ran = []
    toggles()[0].clicked()
    same(test.ran.map(r => r.argv), [["nova-bar", "set", "nova.tray", "hidden", '["telegram"]', "--json"]],
      "Bluetooth's turned on: it is no longer hidden, though its app is not running")

    // Switched, a row is the one it was, and has the keys still.
    const used = made.createObject(seen, { items: icons, info: {} })
    const steam = all(used, item => item.label === "Steam" && item.checked !== undefined)[0]
    steam.forceActiveFocus()
    used.info = { hiddenTray: ["steam"], hiddenTrayNames: {} }
    same([steam.activeFocus, steam.checked], [true, false], "a row switched keeps the keys")

    const empty = made.createObject(test.stage, { items: [], info: {} })
    check(!empty.visible, "with no icon and none hidden, there is no section")

    console.log("DONE")
    Qt.quit()
  }
}
