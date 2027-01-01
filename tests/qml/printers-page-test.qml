// stub: bin/nova-printers nova-printers
// stub: bin/nova-apps-job record
import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "plugins/settings" as Settings
import "plugins/settings/PrintersModel.js" as Model

// Settings' Printers against a stub of nova-printers: each printer in plain
// words, the one chosen with its ink, documents and choices, what each button
// runs, printing that is off, an account that may not administer, and Add
// Printer from the device found to the command that adds it.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }
  function same(got, want, what) {
    const equal = JSON.stringify(got) === JSON.stringify(want)
    console.log((equal ? "ok   " : "FAIL ") + what + (equal ? "" : ": got " + JSON.stringify(got) + ", want " + JSON.stringify(want)))
  }

  Settings.PrintersView { id: page; width: 600 }
  Settings.PrintersView { id: noted; width: 600; args: ({ page: "printers", printer: "Old" }) }

  FileView { id: listFile; path: test.home + "/pr-list"; printErrors: false; onSaved: test.saved() }
  FileView { id: failFile; path: test.home + "/pr-fail"; printErrors: false; onSaved: test.saved() }
  FileView { id: driversFailFile; path: test.home + "/pr-drivers-fail"; printErrors: false; onSaved: test.saved() }
  FileView { id: jobs; path: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/apps/jobs"; blockWrites: true; printErrors: false }
  FileView { id: ranFile; path: test.home + "/pr-ran"; blockAllReads: true; printErrors: false; onSaved: test.saved() }

  property var then: null
  function write(file, text, next) {
    then = next
    file.setText(text)
  }
  function saved() {
    const next = then
    then = null
    if (next) next()
  }

  function ran() {
    ranFile.reload()
    return ranFile.text().trim().split("\n").filter(line => line !== "" && line !== "follow")
  }

  // The first Item under <item> for which <test> holds, or null.
  function find(item, test) {
    const below = item.contentItem ? [item.contentItem] : item.children
    for (const child of below) {
      if (test(child)) return child
      const deeper = find(child, test)
      if (deeper) return deeper
    }
    return null
  }

  function all(item, test) {
    let found = []
    const below = item.contentItem ? [item.contentItem] : item.children
    for (const child of below) {
      if (test(child)) found.push(child)
      found = found.concat(all(child, test))
    }
    return found
  }

  function button(under, text) {
    return find(under, item => item.text === text && typeof item.clicked === "function")
  }

  // The steps, one after another: a function to run, or { until, what }.
  property var steps: []
  function go(list) {
    steps = list
    advance()
  }
  function advance() {
    if (steps.length === 0) {
      console.log("DONE")
      Qt.quit()
      return
    }
    const step = steps.shift()
    if (typeof step === "function") {
      step()
      Qt.callLater(advance)
    } else {
      waiter.step = step
      waiter.tries = 0
      waiter.restart()
    }
  }

  Timer {
    id: waiter
    property var step: null
    property int tries: 0
    interval: 50
    repeat: true
    onTriggered: {
      if (step.until()) {
        stop()
        advance()
      } else if (++tries > 100) {
        stop()
        test.check(false, step.what)
        steps = []
        console.log("DONE")
        Qt.quit()
      }
    }
  }

  function until(cond, what) { return { until: cond, what: what } }

  // The row of printer <name>.
  function printerRow(name) {
    return find(page, item => item.settingsRow === true && item.modelData === name)
  }

  property var office: null

  Component.onCompleted: go([
    until(() => page.loaded && page.shown.name === "Hall", "the page reads the printers"),
    () => {
      same(page.printers.map(p => p.name), ["Office", "Hall", "Old"], "the printers CUPS has")
      same(page.selectedName, "Hall", "the default one is chosen")
      same(page.printers.map(p => Model.status(p).text), ["Low on ink or toner  ·  Printing “report.pdf”", "Ready", "Paused"], "each says what it is doing")
      check(find(page, item => item.text === "Default" && item.visible) !== null, "the default one is marked")
      same(page.names.filter(name => printerRow(name).current), ["Hall"], "and lit")
      check(page.may && page.adminLine === "", "an administrator has every control and no line")
      same(find(page, item => item.title === "WAITING TO PRINT").visible, false, "nothing waits: no section for it")
      page.select("Office")
    },
    until(() => page.shown.name === "Office", "the page reads the printer chosen"),
    () => {
      same(page.shown.markers.map(m => m.name), ["Black toner", "Cyan toner", "Magenta toner"], "its inks")
      same(page.shown.markers.map(m => find(page, item => item.label === m.name)).map(line => line && line.detail), ["80%", "5%", null], "at their levels; one that is unknown has no row")
      same(page.shown.jobs.map(j => j.name), ["report.pdf", "Budget.pdf"], "its documents")
      same(all(page, item => item.text === "Cancel" && typeof item.clicked === "function" && item.visible && !inSheet(item)).length, 2, "each with Cancel")
      const signIns = () => all(page, item => item.text === "Sign in…" && typeof item.clicked === "function" && item.visible)
      page.user = "someone"
      same(signIns().length, 0, "another's job held for a password has no Sign in: CUPS takes it from its owner alone")
      page.user = "ann"
      same(signIns().length, 1, "the user's own has, and the one printing has none")
      signIns()[0].clicked()
    },
    until(() => ran().length === 1, "Sign in runs"),
    () => {
      same(ran(), ["sign-in Office 12"], "Sign in has the job asked about again, on Nova's card")
      write(ranFile, "", () => {})
    },
    until(() => ran().length === 0, "the commands noted are cleared"),
    () => {
      check(button(page, "Make default") !== null, "it can be made the default")
      button(find(page, item => item.title === "WAITING TO PRINT"), "Cancel").clicked()
      button(page, "Print test page").clicked()
      button(page, "Pause").clicked()
      button(page, "Make default").clicked()
    },
    until(() => ran().length === 4, "the buttons' commands run"),
    () => {
      same(ran(), ["cancel Office 11", "test-page Office", "pause Office", "default Office"], "Cancel, Print test page, Pause and Make default run nova-printers' commands, in order")
      find(find(page, item => item.key === "media"), item => item.options !== undefined).changed("iso_a4_210x297mm")
      same(page.chosenNow, { media: "iso_a4_210x297mm" }, "a choice shows at once")
    },
    // Shown until CUPS has it: the page reads the printer again once the
    // command has run, a moment after the stub has noted it.
    until(() => ran().length === 5 && Object.keys(page.chosenNow).length === 0, "the choice is made, and read back"),
    () => {
      same(ran()[4], "option Office media iso_a4_210x297mm", "paper size is the user's own option")
      const dropdowns = all(page, item => item.options !== undefined && item.changed !== undefined && item.visible)
      same(dropdowns.map(d => d.value), ["na_letter_8.5x11in", "default", "monochrome"], "the options show the user's choices, and the default where there is none")
      same(dropdowns.map(d => d.options.length), [3, 4, 3], "only what the printer takes: two sizes, three sides, two modes, each with the default")
      same(dropdowns[1].options.map(o => o.label), ["Default (One-sided)", "One-sided", "Two-sided", "Two-sided, short edge"], "two-sided in words")

      // Hall: one paper size, black and white only, one side: nothing to choose.
      page.select("Hall")
    },
    until(() => page.shown.name === "Hall", "Hall is read"),
    () => {
      same(all(page, item => item.options !== undefined && item.changed !== undefined && item.visible).length, 0, "a printer with nothing to choose has no choices")
      check(button(page, "Make default") === null || !button(page, "Make default").visible, "the default one is not offered to be made")
      // Removing asks first.
      button(page, "Remove printer…").clicked()
      check(page.removeSheet.opened, "Remove asks first")
      button(page.removeSheet, "Cancel").clicked()
      check(!page.removeSheet.opened && ran().length === 5, "and Cancel removes nothing")
      button(page, "Remove printer…").clicked()
      button(page.removeSheet, "Remove").clicked()
    },
    until(() => ran().length === 6, "the printer is removed"),
    () => {
      same(ran()[5], "remove Hall", "Remove, once asked, removes")
      check(!page.removeSheet.opened, "and the question is gone")
      write(failFile, "nova-printers: Removing a printer needs an administrator: this user is not in CUPS's admin group (sys root wheel).\n", () => {
        page.select("Old")
        button(page, "Resume").clicked()
      })
    },
    until(() => refusal(page) !== null, "a failure is said"),
    () => {
      check(refusal(part("OLD")) !== null && refusal(part("PRINTERS")) === null, "under the section it was asked in, without the program's name")
      write(failFile, "", () => {})
      page.refresh()
    },

    // The notice's printer is the one shown.
    until(() => noted.loaded && noted.shown.name === "Old", "a printer named by a notice is shown"),
    () => same(noted.selectedName, "Old", "the printer a notice's button names is chosen, over the default"),

    // One that goes while it is asked about.
    () => {
      page.select("Hall")
      button(page, "Remove printer…").clicked()
      write(listFile, JSON.stringify({ printers: [{ name: "Office", info: "", location: "", model: "", uri: "ipp://x/", state: 3, reasons: [], message: "", accepting: true, jobs: [] }],
        default: "Office", admin: { allowed: true, groups: ["wheel"] } }), () => page.refresh())
    },
    until(() => page.chosen === "Office", "another is chosen as the printer goes"),
    () => {
      check(find(page.removeSheet, item => item.text === "Remove “Hall”?") !== null, "and the question stays about the one it was asked of")
      button(page.removeSheet, "Cancel").clicked()
    },

    // Not an administrator.
    () => write(listFile, JSON.stringify({
      printers: [{ name: "Office", info: "", location: "", model: "", uri: "ipp://x/", state: 3, reasons: ["media-jam-error"], message: "", accepting: true, jobs: [] }],
      default: "Office", admin: { allowed: false, groups: ["sys", "root", "wheel"] } }), () => page.refresh()),
    until(() => !page.may, "the page reads that this user may not administer"),
    () => {
      same(page.adminLine, "Adding, removing and pausing printers is for administrators (the wheel group). This account is not one.", "one plain line says why")
      check(find(page, item => item.text === page.adminLine) !== null, "and it is on the page")
      same(all(page, item => item.text === "Add printer…" && typeof item.clicked === "function" && item.visible).map(b => b.enabled), [false], "Add printer is off")
      same(button(page, "Pause").enabled, false, "so is Pause")
      same(button(page, "Remove printer…").enabled, false, "and Remove")
      same(button(page, "Print test page").enabled, true, "a test page is for everyone")
      same(Model.status(page.printers[0]).text, "Paper jam", "a jam is said")
    },

    // No printers.
    () => write(listFile, JSON.stringify({ printers: [], default: "", admin: { allowed: true, groups: ["wheel"] } }), () => page.refresh()),
    until(() => page.printers.length === 0, "the page reads that there are none"),
    () => {
      const none = find(page, item => item.label === "No printers")
      check(none !== null && none.visible, "no printers: it says so")
      same([button(page, "Add printer…").visible, page.selected], [true, null], "with Add printer…, and nothing chosen")
    },

    // Printing that is off.
    () => write(listFile, JSON.stringify({ printers: [], default: "", admin: { allowed: true, groups: ["wheel"] }, service: "off" }), () => page.refresh()),
    until(() => page.off, "the page reads that printing is off"),
    () => {
      const rows = all(page, item => item.settingsRow === true && item.visible && item.label !== undefined).map(line => line.label)
      same([rows, button(page, "Add printer…").visible], [["Printing is off"], false], "it says so, and offers nothing else")
      button(page, "Turn on…").clicked()
    },
    until(() => ran().length === 8, "Turn On runs"),
    () => {
      same(ran()[7], "start", "Turn on… has nova-printers turn it on")
      write(listFile, JSON.stringify({ printers: [], default: "", admin: { allowed: true, groups: ["wheel"] }, service: "absent" }), () => page.refresh())
    },
    until(() => page.absent, "the page reads that CUPS is not installed"),
    () => {
      const install = button(page, "Install…")
      same([printerText("Printing"), install.visible, button(page, "Turn on…").visible], [true, true, false], "where CUPS is not installed, it can be had there")
      check(!page.addSheet.opened, "and no printer is looked for before")
      install.clicked()
      write(ranFile, "", () => write(listFile, JSON.stringify({ printers: [], default: "", admin: { allowed: true, groups: ["wheel"] }, service: "on" }), () =>
        jobs.setText(JSON.stringify({ id: "cups", state: "done", text: "", progress: 100, error: "" }) + "\n")))
    },

    // Add printer, which comes by itself once printing is there.
    until(() => page.addSheet.opened, "once it is installed, the printers near are looked for"),
    () => same(ran(), [], "with no second password: it was turned on as it was installed"),
    until(() => page.addSheet.searched, "the printers are looked for"),
    () => {
      same(page.addSheet.fresh.map(d => d.info), ["Acme Laser", "Office laser", "Acme Inkjet Z"], "the printers found, those that work without a driver first")
      page.addSheet.choose(page.addSheet.fresh[0])
      same([page.addSheet.name, driverLine().detail], ["Acme_Laser", "Works without a driver"], "one that works without a driver: named, and IPP Everywhere")
      page.addSheet.add()
    },
    until(() => find(page, item => item.label === "Adding “Acme_Laser”…" && item.visible) !== null, "while CUPS asks the printer what it is, the page says so"),
    until(() => ran().length === 1, "the printer is added"),
    until(() => page.adding === "", "and it is over"),
    () => {
      same(ran()[0], "add Acme_Laser dnssd://Acme%20Laser._ipp._tcp.local/?uuid=1 everywhere", "add runs with the name, the device and -m everywhere")
      same([page.wantName, page.addSheet.opened], ["Acme_Laser", false], "and it is chosen once CUPS lists it")
      page.addSheet.open()
    },
    until(() => page.addSheet.searched, "the printers are looked for again"),
    () => {
      page.addSheet.choose(page.addSheet.fresh[2])
      same(driverLine().detail, "Looking for a driver…", "a driver is looked for")
    },
    until(() => page.addSheet.driver !== null, "the driver for its make and model is found"),
    () => {
      same(page.addSheet.driver.id, "drv:///acme.drv/inkjet-z.ppd", "the first driver CUPS lists for the model is the one offered")
      button(driverLine(), "Choose…").clicked()
    },
    until(() => page.addSheet.drivers.length === 3, "every driver is listed"),
    () => {
      const sheet = page.addSheet.driverSheet
      same([sheet.opened, sheet.found.map(d => d.name)], [true, ["Acme Inkjet Z, acme 1.0", "Generic PostScript Printer", "IPP Everywhere"]], "Choose… lists every driver")
      sheet.pick(1)
      same([sheet.opened, page.addSheet.driver.id], [false, "drv:///sample.drv/generic.ppd"], "one picked is the driver")
      page.addSheet.name = "bad name"
      page.addSheet.add()
      same([ran().length, page.addSheet.opened], [1, true], "a name with a space adds nothing")
      // One with a driver, then at once one with none: the first look's
      // answer is not the second's.
      page.addSheet.choose(page.addSheet.fresh[2])
      page.addSheet.choose({ uri: "usb://Nobody/Knows", class: "direct", info: "Nothing Known", model: "Nothing Known", deviceId: "", driverless: false })
    },
    until(() => driverLine().detail === "No driver found", "the look for a driver ends"),
    () => {
      same([page.addSheet.driver, page.addSheet.failure], [null, ""], "none fits: it says so, and does not take the one of the device chosen before")
      page.addSheet.choose({ uri: "usb://Broken/One", class: "direct", info: "Broken", model: "Broken", deviceId: "", driverless: false })
    },
    until(() => page.addSheet.failure !== "", "the failed look for a driver ends"),
    () => {
      same([driverLine().detail, page.addSheet.failure], ["No driver found", "CUPS is not running."], "a look that fails says why")
      page.addSheet.choose({ uri: "usb://Unnamed/1", class: "direct", info: "", model: "", deviceId: "", driverless: false })
      same([page.addSheet.failure, driverLine().detail], ["", "No driver found"], "one that names no model: nothing to look up")
      page.addSheet.drivers = []
      write(driversFailFile, "CUPS is not running.\n", () => button(driverLine(), "Choose…").clicked())
    },
    until(() => page.addSheet.driverSheet.emptyText === "CUPS is not running.", "a list of drivers that fails says why")
  ])

  function printerText(label) {
    return find(page, item => item.label === label && item.settingsRow === true) !== null
  }

  // The page's section with this title.
  function part(title) {
    return find(page, item => item.title === title)
  }

  function refusal(under) {
    return find(under, item => /^Removing a printer needs an administrator/.test(String(item.text)))
  }

  function inSheet(item) {
    for (; item; item = item.parent) if (item.opened !== undefined) return true
    return false
  }

  // The Add sheet's Driver line.
  function driverLine() {
    return find(page.addSheet, item => item.label === "Driver" && item.detail !== undefined)
  }
}
