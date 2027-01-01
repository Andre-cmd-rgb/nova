import QtQuick
import Quickshell
import "plugins/store/StoreModel.js" as Model

// The App Center in words and lists, apart from its window: what its pages
// list, what an app's page says and offers, the jobs it follows.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(is, wanted, what) {
    var got = JSON.stringify(is)
    check(got === JSON.stringify(wanted), what + (got === JSON.stringify(wanted) ? "" : ": " + got))
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function names(apps) {
    return apps.map(app => app.name).join(",")
  }

  function run() {
    var repo = { kind: "repo", package: "gimp", repo: "extra", version: "3.0.4-1" }
    var flathub = { kind: "flathub", app: "org.gimp.GIMP", version: "3.0.4", download: 100000000, installed: 300000000, runtime: "org.gnome.Platform/x86_64/48", runtimeDownload: 300000000, runtimeInstalled: 900000000, verified: true }
    var aur = { kind: "aur", package: "google-chrome", version: "142.0-1" }
    var catalog = Model.readCatalog(JSON.stringify({ apps: [
      { id: "org.gimp.GIMP", name: "GIMP", summary: "Create images and edit photographs", category: "create", keywords: "photoshop paint", desktop: "gimp.desktop", sources: [repo, flathub], featured: 2, popular: 1, spotlight: 2, rank: 1085 },
      { id: "org.inkscape.Inkscape", name: "Inkscape", summary: "Vector graphics editor", category: "create", sources: [{ kind: "flathub", app: "org.inkscape.Inkscape" }], featured: 1, popular: 0, spotlight: 1, rank: 1020 },
      { id: "org.kde.krita", name: "Krita", summary: "Digital painting", category: "create", keywords: "paint", sources: [{ kind: "flathub", app: "org.kde.krita" }], spotlight: 3, rank: 40 },
      { id: "paint", name: "Paint", summary: "A program", category: "create", sources: [{ kind: "repo", package: "paint" }], rank: 25 },
      { id: "com.google.Chrome", name: "Google Chrome", category: "internet", desktop: "google-chrome.desktop", sources: [aur], featured: 1, popular: 2, browser: 1, rank: 1060 },
      { id: "foot", name: "Foot", category: "utilities", sources: [{ kind: "repo", package: "foot" }], rank: 25 },
      { id: "libfoo", name: "Foo Viewer", category: "utilities", sources: [{ kind: "repo", package: "libfoo" }], rank: 25 }
    ] }))
    var apps = catalog.apps
    var gimp = catalog.byId["org.gimp.GIMP"]
    check(Model.readCatalog("{") === null && Model.readCatalog('{"apps":3}') === null && Model.readCatalog("") === null, "a file that is no list of apps")
    var page = JSON.stringify({ id: "org.gimp.GIMP", sources: [repo, flathub], description: ["x"] })
    check(Model.readPage(page, gimp).description[0] === "x", "an app's page file")
    check(Model.readPage(page, catalog.byId.foot) === null && Model.readPage("{}", gimp) === null && Model.readPage("", null) === null, "another app's, or no page, is not read")

    // ---- lists ----
    same(names(Model.inCategory(apps, "create")), "Inkscape,GIMP,Krita,Paint", "a kind: its chosen apps, then the rest")
    same(names(Model.picks(apps, "popular")), "GIMP,Google Chrome", "the best-known, of every kind")
    same(names(Model.picks(apps, "browser")), "Google Chrome", "the browsers, for whoever has none")
    same([0, 1, 2, 3].map(day => names(Model.spotlight(apps, day, 2))), ["Inkscape,GIMP", "Krita,Inkscape", "GIMP,Krita", "Inkscape,GIMP"], "the large cards: others each day, each in its turn")
    same(names(Model.spotlight(apps, 5, 4)), "Krita,Inkscape,GIMP", "never one twice")
    var found = (query, limit) => Model.search(apps, query, limit).apps
    same(names(found("paint")), "GIMP,Paint,Krita", "a search: a known app with the word for a keyword before an unknown one named it")
    check(names(found("image edit")) === "GIMP" && found("image vector").length === 0, "every word must match")
    check(found("  ").length === 0 && found("a", 2).length === 2, "no words find nothing; a limit")
    var more = Model.readCatalog(JSON.stringify({ apps: [
      { id: "fr.handbrake.ghb", name: "HandBrake", summary: "Video transcoder", sources: [], rank: 1000 },
      { id: "org.codeberg.Coder", name: "Code Notes", summary: "Write down code", sources: [], rank: 20 },
      { id: "org.kde.kdeconnect", name: "KDE Connect", summary: "Join your devices", sources: [], rank: 30 },
      { id: "org.libreoffice.LibreOffice", name: "LibreOffice", summary: "Write, calculate and present", sources: [], rank: 1000 },
      { id: "org.labyrinth.Labbe", name: "L’Abbaye des Énigmes", summary: "An old puzzle", sources: [], rank: 20 }
    ] })).apps
    var lookFor = query => { var said = Model.search(more, query); return names(said.apps) + (said.close && said.apps.length > 0 ? "?" : "") }
    same(["code", "kde-connect", "libre office", "labbaye des enigmes", "libreofice", "handbarke", "conect"].map(lookFor),
      ["Code Notes,HandBrake", "KDE Connect", "LibreOffice", "L’Abbaye des Énigmes", "LibreOffice?", "HandBrake?", "KDE Connect?"],
      "a name's word before letters in a summary, whatever signs, spaces and accents are typed, and a slip of the finger")
    same([names(Model.search(apps, "chorme").apps), names(Model.search(apps, "photoshpo").apps), found("blah").length, found("gmp").length], ["Google Chrome", "GIMP", 0, 0], "mistyped, by name or keyword; nothing is guessed from little")
    check(["appstream://org.gimp.GIMP", "org.gimp.GIMP.desktop", "gimp", "GIMP"].every(word => Model.find(catalog, word) === gimp), "an app by a link, its ID, its entry or its name")
    check(["nothing", "constructor", "__proto__", ""].every(word => Model.find(catalog, word) === null), "a word that names none")

    // ---- what is installed ----
    var read = extra => Model.readInstalled(JSON.stringify(Object.assign({ flatpak: [], runtimes: [], pacman: {}, leaves: [], nova: [], helper: "", missing: [] }, extra)))
    var none = read({})
    var fromRepo = read({ pacman: { gimp: "3.0.4-1", foot: "1.24.0-1", libfoo: "1-1" }, leaves: ["gimp"], nova: ["foot"] })
    var fromFlathub = read({ flatpak: [{ app: "org.gimp.GIMP", scope: "user", version: "3.0.4" }], runtimes: ["org.gnome.Platform/x86_64/48"] })
    check(Model.readInstalled("") === null && Model.installedFrom(gimp, null) === null && Model.installedFrom(gimp, none) === null, "nothing known, nothing installed")
    check(Model.installedFrom(gimp, fromRepo).kind === "repo" && Model.installedFrom(gimp, fromFlathub).scope === "user", "where an installed app is from")
    same(names(Model.installedApps(apps, fromRepo)), "Foo Viewer,Foot,GIMP", "the installed apps, by name")
    same(["foot", "libfoo", "org.gimp.GIMP"].map(id => Model.installedText(catalog.byId[id], fromRepo)),
      ["CachyOS · 1.24.0-1 · Part of Nova", "CachyOS · 1-1 · Another app needs it", "CachyOS · 3.0.4-1"], "their lines, with why one stays")

    // ---- an app's page ----
    check(Model.offered(gimp, "").kind === "repo" && Model.offered(gimp, "flathub").kind === "flathub" && Model.offered(gimp, "aur").kind === "repo", "the source an install takes")
    same([Model.choices(gimp), Model.choices(catalog.byId.foot)], [[{ value: "repo", label: "CachyOS" }, { value: "flathub", label: "Flathub" }], []], "a choice only where there is one")
    same([268600000, 1100000000, 2000000000, 4000, 1, 0].map(Model.sizeText), ["269 MB", "1.1 GB", "2 GB", "4 kB", "1 kB", ""], "sizes in words")
    var entry = { license: "GPL-3.0+ AND LicenseRef-foo" }
    var said = (from, source, told, installed) => Model.facts(entry, from, source, told, installed).map(fact => [fact.label, fact.value, fact.detail].filter(Boolean).join(": ") + (fact.warn ? "!" : ""))
    same(said(null, flathub, { files: "some" }, none), ["Source: Flathub: Verified by its developer", "Size: 1.2 GB: 400 MB to download", "Access: Sandboxed: Can use some of your folders", "License: Open source: GPL-3.0+ and Other"], "Flathub's facts, its runtime in the size")
    same(said(Model.installedFrom(gimp, fromFlathub), flathub, { files: "none" }, fromFlathub).slice(1, 3), ["Size: 300 MB", "Access: Sandboxed: Cannot see your files"], "and once it is here")
    same(said(null, repo, { download: 41e6, installed: 152e6 }, none), ["Source: CachyOS: From its extra repository", "Size: 152 MB: 41 MB to download", "Access: Not sandboxed: Can use all your files", "License: Open source: GPL-3.0+ and Other"], "a repository's")
    same([said(null, repo, null, none)[1], said(null, repo, {}, none)[1]], ["Size: …", "Size: Unknown"], "a size asked for, and one nobody knows")
    same(said(null, aur, null, none).slice(0, 2), ["Source: AUR: Nobody checks it!", "Access: Not sandboxed: Can use all your files"], "the AUR's, with a warning")
    same([Model.licence("LicenseRef-proprietary").value, Model.licence("")], ["Proprietary", null], "a licence that is none")
    same(["LicenseRef-Source-First-1.1=https://x.test/LICENSE", "CC-BY-NC-SA-4.0", "MIT AND CC-BY-NC-3.0"].map(text => { var l = Model.licence(text); return l.value + ": " + l.detail }),
      ["Its own terms: Source-First-1.1", "Its own terms: CC-BY-NC-SA-4.0", "Open source: MIT and CC-BY-NC-3.0"], "one with conditions of its own is not open source")
    same(Model.details({ developer: "VideoLAN" }, null, { kind: "repo", version: "3-1", with: ["vlc-plugins-all"] }).map(row => row.label + ": " + row.value), ["Version: 3-1", "Developer: VideoLAN", "Installed with it: vlc-plugins-all"], "the rest")

    var suite = ["Calc", "Draw", "Math", "Writer"].map(name => ({ id: name, name: name, sources: [{ kind: "repo", package: "office" }, { kind: "flathub", app: name }] }))
    var removal = (count, from) => Model.removalText(suite.slice(0, count), suite[0], from || suite[0].sources[0])
    same([removal(1), removal(2), removal(3), removal(4), removal(4, suite[0].sources[1])],
      ["Your files for it stay.", "Draw goes with it. Your files stay.", "Draw and Math go with it. Your files stay.", "Draw, Math and Writer go with it. Your files stay.", "Its data goes with it."], "the other apps of a package go with it, and that is said first")
    same(Model.details({}, {}, suite[0].sources[0], Model.alongside(suite, suite[0], suite[0].sources[0])).map(row => row.value), ["Draw, Math, Writer"], "and on its page")

    // ---- jobs ----
    var line = job => JSON.stringify(Object.assign({ id: "org.gimp.GIMP", action: "install", kind: "flathub", state: "running", progress: -1, text: "Waiting", error: "", update: false }, job)) + "\n"
    var before = line({ id: "old", state: "failed" }) + line({ id: "busy" })
    var first = Model.readJobs(before, Infinity)
    check(first.lines === 2 && !first.jobs.old && first.jobs.busy, "a failure from before is not news, a job under way is")
    var next = Model.readJobs(before + line({}) + line({ progress: 45, text: "Downloading" }) + "{half", first.since)
    check(next.jobs["org.gimp.GIMP"].progress === 45 && next.jobs["org.gimp.GIMP"].line === 3 && next.ended === 1, "each job's last line")
    check(Model.readJobs(line({ state: "done" }), 4).jobs["org.gimp.GIMP"].state === "done", "the file begun anew is news again")
    var status = (installed, job, asked) => { var st = Model.status(gimp, installed, job, asked === true); return [st.action, st.progress, st.text, st.error, st.cancel] }
    same(status(null, null), ["", -1, "", "", false], "no button before it is known what is installed")
    same([status(none, null)[0], status(fromRepo, null)[0]], ["get", "open"], "Get, or Open")
    same(status(none, null, true), ["busy", -1, "Starting…", "", false], "just asked for")
    same(status(none, { action: "install", kind: "flathub", state: "running", progress: 45, text: "Downloading" }), ["busy", 0.45, "Downloading 45%", "", true], "how far, and it can be stopped")
    same(status(none, { action: "install", kind: "repo", state: "running", progress: -1, text: "Installing" }), ["busy", -1, "Installing…", "", false], "pacman is not stopped halfway")
    same(status(none, { action: "install", kind: "repo", state: "waiting", progress: -1, text: "Waiting" })[4], true, "but while it waits")
    same(status(none, { action: "install", kind: "repo", state: "failed", error: "No space left." }), ["get", -1, "", "No space left.", false], "a failure says why, and Get again")

    // ---- updates ----
    var updates = Model.readUpdates(JSON.stringify({ error: null, updates: [
      { name: "gimp", old: "3.0.4-1", new: "3.0.6-1", size: 1, kind: "app" }, { name: "mesa", old: "1", new: "2", size: 1, kind: "system" }, { name: "linux", old: "1", new: "2", size: 1, kind: "system" },
      { name: "GNU Image Manipulation Program", old: "3.0.4", new: "3.0.6", size: 110000000, kind: "flatpak", app: "org.gimp.GIMP" }, { name: "org.kde.krita", old: "5", new: "5", size: 0, kind: "flatpak", app: "org.kde.krita" },
      { name: "Inkscape", old: "1", new: "2", size: 1, kind: "flatpak", app: "io.example.Inkscape" }
    ] }), catalog)
    same([names(updates.apps.map(update => update.app)), updates.apps[0].text, updates.apps[1].text, updates.others], ["GIMP,Krita", "3.0.4 → 3.0.6 · 110 MB", "5", 2], "Flathub's apps, by their ID: two can have one name")
    same(Model.systemText(updates), "GIMP and 2 other packages", "what comes with the system")
    var apart = Model.readUpdates(JSON.stringify({ updates: [
      { name: "google-chrome", old: "1", new: "2", size: 0, kind: "aur" }, { name: "paint-old", old: "1", new: "2", size: 0, kind: "aur" },
      { name: "Platform", old: "1", new: "2", size: 1, kind: "flatpak", app: "org.example.Platform" }
    ] }), catalog)
    same([apart.aur, Model.systemText(apart)], [["Google Chrome", "paint-old"], "1 package"], "the AUR's do not come with the system; what Flathub's apps stand on does, when none of them has an update")
    same([["A", "B", "C", "D", "E"], ["A", "B", "C", "D"], ["A", "B"], []].map(names => Model.systemText({ withSystem: names, others: names.length === 2 ? 0 : 1 })),
      ["A, B, C, 2 more apps and 1 other package", "A, B, C, 1 more app and 1 other package", "A and B", "1 package"], "many, and one")
    same([
      Model.updatable(updates, {}, fromFlathub, 0).length,
      Model.updatable(updates, { "org.kde.krita": { action: "update", state: "done", line: 4 } }, fromFlathub, 4).length,
      Model.updatable(updates, { "org.kde.krita": { action: "update", state: "done", line: 4 } }, fromFlathub, 5).length,
      Model.updatable(updates, {}, read({ flatpak: [{ app: "org.gimp.GIMP", version: "3.0.6" }] }), 0).length,
      Model.updatable(null, {}, null, 0).length
    ], [2, 1, 2, 1, 0], "one updated since the check is none any more")
    check(Model.readUpdates("", catalog) === null && Model.readUpdates("{}", catalog) === null, "no answer")

    var now = 1000 * 86400
    same([0, 86400, 40 * 86400, 90 * 86400, 800 * 86400].map(ago => Model.agoText(now - ago, now)), ["today", "1 day ago", "40 days ago", "3 months ago", "2 years ago"], "how long ago")
    same(Model.aurText({ version: "1-1", votes: 1, updated: now, outdated: true, orphaned: true }, now), "1-1 · 1 vote · changed today · marked out of date · looked after by nobody", "what speaks against an AUR package")

    console.log("DONE")
    Qt.quit()
  }
}
