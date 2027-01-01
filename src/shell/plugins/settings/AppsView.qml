import QtQuick
import qs.Commons
import qs.Ui

// Settings' Default apps: which app opens what, of those installed.
Section {
  id: root

  property var info: ({})
  property var run: null

  readonly property var names: ({
    "code": "VS Code", "sublime_text": "Sublime Text", "gnome-text-editor": "Text Editor", "nvim": "Neovim"
  })

  // What <kind> offers: the apps installed, and the one set, or that there is
  // none. Each is the name its command goes by, or a desktop entry and, after a
  // space, what that app calls itself.
  function offered(kind) {
    const set = info[kind] || ""
    const apps = (info[kind + "s"] || []).map(app => {
      const [id, ...words] = app.split(" ")
      return { value: id, label: words.join(" ") || names[id] || id.charAt(0).toUpperCase() + id.slice(1) }
    })
    if (set === "") return [{ value: "", label: apps.length ? "Not set" : "None installed" }].concat(apps)
    if (apps.some(app => app.value === set)) return apps
    return [{ value: set, label: names[set] || set.charAt(0).toUpperCase() + set.slice(1) }].concat(apps)
  }

  component Choice: Dropdown {
    required property string kind
    options: root.offered(kind)
    value: root.info[kind] || ""
    onChanged: value => { if (value !== "") root.run(["nova-default-" + kind, value], { [kind]: value }) }
  }

  ListRow {
    label: "Web browser"
    Choice { kind: "browser" }
  }
  ListRow {
    label: "Editor"
    Choice { kind: "editor" }
  }
  ListRow {
    label: "Terminal"
    Choice { kind: "terminal" }
  }
}
