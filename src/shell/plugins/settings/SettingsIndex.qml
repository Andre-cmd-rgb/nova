import QtQuick
import Quickshell
import Quickshell.Io
import "SettingsSearch.js" as Search
import "../menu/MenuModel.js" as MenuModel

// What Settings' search looks through (SettingsSearch.js): every page's
// sections and rows, read from Settings' own QML files, and each page's
// other words, from the menu's files. Read the first time it is asked for,
// at a search's first key, and kept while Settings is: nothing is read
// while nobody searches, nor while Settings is closed, when it is not
// loaded.
QtObject {
  id: settingsIndex

  // Settings' QML: this file's folder.
  readonly property string folder: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "")
  // Nova's menu file, and the user's laid over it, as the menu reads them.
  property string menuFile: Quickshell.env("NOVA_PATH") + "/default/menu.jsonc"
  property string userMenuFile: Quickshell.env("HOME") + "/.config/nova/menu.jsonc"

  // How long the reading took, in milliseconds; 0 until it is read.
  property int took: 0

  // { pages, keywords, forms }, as SettingsSearch.find() takes it; null
  // until it is asked for.
  property var read: null

  function get() {
    if (read) return read
    const started = Date.now()
    const pages = Search.index(text(folder + "Panel.qml"), type => /^[A-Z]\w*$/.test(type) ? text(folder + type + ".qml") : "")
    const catalog = MenuModel.catalogOf(MenuModel.readMenuFile(text(menuFile)), MenuModel.readMenuFile(text(userMenuFile)))
    const labels = Array.from(catalog.items.values()).map(item => item.label)
    for (const id in pages) for (const entry of pages[id]) labels.push(entry.label, ...entry.words)
    read = { pages: pages, keywords: Search.keywordsOf(catalog), forms: Search.capitalised(labels) }
    file.path = ""
    took = Math.max(1, Date.now() - started)
    return read
  }

  // A file's text, "" for one that is not there.
  function text(path) {
    file.path = path
    return file.text() || ""
  }

  property FileView file: FileView {
    blockAllReads: true
    printErrors: false
  }
}
