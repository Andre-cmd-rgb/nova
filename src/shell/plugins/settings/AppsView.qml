import QtQuick
import qs.Commons
import qs.Ui

// Settings' Default Apps: which app opens what, of those installed.
Section {
  id: root

  property var info: ({})
  property var run: null

  readonly property var names: ({
    "code": "VS Code", "sublime_text": "Sublime Text", "gnome-text-editor": "Text Editor", "nvim": "Neovim"
  })

  // The app set for <kind>: Zed's command is zeditor, its name zed.
  function chosen(kind) {
    return info[kind] === "zeditor" ? "zed" : info[kind] || ""
  }

  // What <kind> offers: the apps installed, and the one set, or that there is
  // none.
  function offered(kind) {
    const list = info[kind + "s"] || []
    const set = chosen(kind)
    const apps = (set === "" || list.indexOf(set) >= 0 ? list : [set].concat(list))
      .map(id => ({ value: id, label: names[id] || id.charAt(0).toUpperCase() + id.slice(1) }))
    return set === "" ? [{ value: "", label: apps.length ? "Not set" : "None installed" }].concat(apps) : apps
  }

  component Choice: Dropdown {
    required property string kind
    options: root.offered(kind)
    value: root.chosen(kind)
    onChanged: value => { if (value !== "") root.run(["nova-default-" + kind, value], { [kind]: value }) }
  }

  Line {
    label: "Web browser"
    Choice { kind: "browser" }
  }
  Line {
    label: "Editor"
    Choice { kind: "editor" }
  }
  Line {
    label: "Terminal"
    Choice { kind: "terminal" }
  }
}
