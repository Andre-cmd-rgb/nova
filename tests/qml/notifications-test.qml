import QtQuick
import Quickshell
import "plugins/notifications/NotificationLogic.js" as Notes

// The notifications' rules: what a toast's body may show, how long it stays,
// what a click runs, and the files toasts and the history are kept in.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    var spliced = "<im<img src=\"http://a/d.png\">g src=\"http://a/b.png\">"
    check(Notes.withoutImages("<b>Hi</b><img src=\"http://x/y.png\">there<IMG/>") === "<b>Hi</b>there"
      && Notes.withoutImages("<\u0085img src=\"http://x/y.png\">") === ""
      && Notes.withoutImages(spliced) === spliced
      && Notes.withoutImages("a <img src=x") === "a ",
      "image tags go whole, never joining what is left into a new one")
    check(Notes.bodyMarkup("<x\n<img src=\"http://a/b.png\">", "", "") === "<x<br/>"
      && Notes.bodyMarkup("one\r\ntwo\rthree", "", "") === "one<br/>two<br/>three",
      "lines broken by <br/>, and an image tag the break uncovers dropped")
    check(Notes.shownBody("example.com Hello", "Chromium", "") === "Hello"
      && Notes.shownBody("<a href=\"https://x.org\">x.org</a> Hi", "", "brave-browser") === "Hi"
      && Notes.shownBody("example.com Hello", "firefox", "") === "example.com Hello",
      "a browser's notification without the site's address first")
    check(Notes.startsWithGlyph("\u{F009A}  Silenced") && !Notes.startsWithGlyph("\u{F009A} One")
      && !Notes.startsWithGlyph("Hi  there") && Notes.startsWithGlyph(" \u{F009A}  Indented") && !Notes.startsWithGlyph("\uD83D  x")
      && !Notes.startsWithGlyph("   "), "a summary that starts with a glyph of its own, a surrogate pair one character")

    check(JSON.stringify(Notes.runnable("[\"nova-x\",\"a b\"]")) === "[\"nova-x\",\"a b\"]"
      && Notes.runnable("[\"-rf\"]") === null && Notes.runnable("[\"a\",2]") === null
      && Notes.runnable("not json") === null && Notes.runnable("") === null,
      "a click runs an array of strings, a program first, or nothing")
    var buttons = JSON.stringify([{ says: " Later ", argv: ["nova-launch", "--later"] }, { says: "Reopen", argv: ["nova-launch", "--", "sketch.desktop"], main: true },
      { says: "", argv: ["x"] }, { says: "Bad", argv: ["-rf"] }, { says: "Fourth", argv: ["a"] }, { says: "Fifth", argv: ["b"] }, { says: "Sixth", argv: ["c"] }])
    check(JSON.stringify(Notes.buttonsOf(buttons)) === JSON.stringify([{ says: "Later", argv: ["nova-launch", "--later"], main: false },
        { says: "Reopen", argv: ["nova-launch", "--", "sketch.desktop"], main: true }, { says: "Fourth", argv: ["a"], main: false }])
      && Notes.buttonsOf("").length === 0 && Notes.buttonsOf("{\"says\":\"x\"}").length === 0 && Notes.buttonsOf("[null,7]").length === 0,
      "buttons: what each says and the command it runs, three at most, those without words or a sound command left out")
    check([Notes.progressOf("40"), Notes.progressOf(140), Notes.progressOf(-3), Notes.progressOf(""), Notes.progressOf(undefined), Notes.progressOf("x"), Notes.progressOf(0), Notes.progressOf(-1)].join() === "40,100,-1,-1,-1,-1,0,-1",
      "a bar from 0 to 100, or none, a negative value too: a row's -1 read again is -1")
    check(Notes.moot({ buttons: buttons, progress: -1 }) && Notes.moot({ buttons: "", progress: 0 }) && Notes.moot({ asks: true, progress: -1 })
      && !Notes.moot({ buttons: "", progress: -1 }) && !Notes.moot({}),
      "an offer (its buttons, or a file's asks) or a transfer under way is moot once gone, anything else is not")
    check(Notes.breaksThroughDnd({ appName: "nova-action", urgency: 0 }, true)
      && Notes.breaksThroughDnd({ appName: "notify-send", urgency: 2 })
      && !Notes.breaksThroughDnd({ appName: "Slack", urgency: 2 })
      && Notes.passing({ appName: "Slack", hints: { transient: true } }) && !Notes.passing({ appName: "Slack", hints: {} })
      && Notes.passing({ appName: "nova-action", hints: {} }, true),
      "what do-not-disturb lets through, and what it does not keep")
    check(!Notes.breaksThroughDnd({ appName: "nova-action", urgency: 0 }) && !Notes.breaksThroughDnd({ appName: "nova-action", urgency: 2 }, false)
      && !Notes.passing({ appName: "nova-action", hints: {} }) && !Notes.breaksThroughDnd({ appName: "Slack", urgency: 0 }, true),
      "a sender that only calls itself nova-action is not Nova's own: do-not-disturb keeps it like any app's")

    const name = "0123456789abcdef0123456789abcdef"
    check(Notes.commandName({ hints: { "nova-command": name } }) === name
      && ["", "../x", "a/b", "0123456789ABCDEF0123456789ABCDEF", name + "0", "../../" + name.slice(6), "[\"sh\",\"-c\",\"x\"]", 7].every(bad => Notes.commandName({ hints: { "nova-command": bad } }) === "")
      && Notes.commandName({}) === "" && Notes.commandName({ get hints() { throw new Error("gone") } }) === "",
      "a commands file is named by 32 hex digits, which lead nowhere outside its folder; anything else names none")
    check(JSON.stringify(Notes.commandsOf('{"argv":["xdg-open","/a b"],"buttons":[{"says":"Open","argv":["x"],"main":true},{"says":"","argv":["y"]}]}'))
        === JSON.stringify({ execArgv: '["xdg-open","/a b"]', buttons: '[{"says":"Open","argv":["x"],"main":true}]' })
      && JSON.stringify(Notes.commandsOf("{}")) === JSON.stringify({ execArgv: "", buttons: "" })
      && JSON.stringify(Notes.commandsOf('{"argv":["-rf"],"buttons":7}')) === JSON.stringify({ execArgv: "", buttons: "" })
      && Notes.commandsOf("") === null && Notes.commandsOf("[1]") === null && Notes.commandsOf("null") === null && Notes.commandsOf("{") === null,
      "a commands file: a click's command and the buttons, each as the toast checks them; anything but an object is none")
    check(Notes.lifetime(2, 99999) === 0 && Notes.lifetime(0, 0) === 5000 && Notes.lifetime(1, -1) === 8000
      && Notes.lifetime(1, 12000.4) === 12000 && Notes.lifetime(1, 60000) === 30000,
      "a toast stays 5 s low, 8 s normal, longer if asked up to 30 s, and a critical one until closed")

    var disk = Notes.forDisk({ timestamp: 5, originalId: 3, appIcon: "/tmp/a b.png", image: "image://qsimage/1/2" }, "/s/")
    var again = Notes.forDisk(disk.entry, "/s/")
    check(disk.entry.appIcon === "file:///s/5-3-appIcon" && disk.entry.image === ""
      && JSON.stringify(disk.copies) === JSON.stringify([{ from: "/tmp/a b.png", to: "/s/5-3-appIcon" }])
      && again.copies.length === 0 && again.entry.appIcon === disk.entry.appIcon,
      "a file is written naming copies of its pictures, and a picture held in memory is dropped")
    // The image-path hint as Quickshell hands it over.
    var byPath = Notes.forDisk({ timestamp: 5, originalId: 3, image: "image://icon//tmp/chrome/p.png", appIcon: "image://icon/dialog-information" }, "/s/")
    check(byPath.entry.image === "file:///s/5-3-image" && byPath.entry.appIcon === ""
      && JSON.stringify(byPath.copies) === JSON.stringify([{ from: "/tmp/chrome/p.png", to: "/s/5-3-image" }]),
      "a picture sent by its path is copied too, an icon's name is not")
    check(Notes.sentPicture("file:///tmp/a%20b.png") === "/tmp/a b.png" && Notes.sentPicture("/tmp/c.png") === "/tmp/c.png"
      && Notes.sentPicture("image://icon//tmp/d.png") === "/tmp/d.png" && Notes.sentPicture("image://qsimage/7/1") === "image://qsimage/7/1"
      && ["http://example.com/x.png", "https://example.com/x.png", "ftp://example.com/x.png", "qrc:/x.png", "data:image/png;base64,AA", "x.png", ""]
        .every(value => Notes.sentPicture(value) === ""),
      "a toast shows a sent picture from a file or Quickshell's memory, never one from the network")
    check(Notes.iconName("image://icon/dialog-information") === "dialog-information"
      && Notes.iconName("image://icon/no-such-icon?fallback=x") === "no-such-icon"
      && ["image://icon//tmp/d.png", "image://qsimage/7/1", "/tmp/c.png", "dialog-information", "image://icon/", "image://icon/?fallback=x", "",
        "image://icon/../../../home/me/x", "image://icon/a/b", "image://icon/a b"]
        .every(value => Notes.iconName(value) === ""),
      "an icon's name sent as the picture is told apart, to be looked up checked, and only a plain name")
    check(["image://icon/dialog-information", "image://icon/", "image://icon/?fallback=x"].every(value => Notes.sentPicture(value) === ""),
      "an icon's name, or none, through the icon provider is no sent picture, so never shown unchecked")
    check(Notes.line({ id: 3, originalId: 3, app: "a", timestamp: 5, deadline: 9, extra: 1 })
      === "{\"id\":3,\"originalId\":3,\"app\":\"a\",\"appIcon\":\"\",\"summary\":\"\",\"body\":\"\",\"image\":\"\",\"glyph\":\"\",\"execArgv\":\"\",\"buttons\":\"\",\"urgency\":1,\"expireTimeout\":0,\"progress\":-1,\"timestamp\":5,\"asks\":false,\"deadline\":9,\"version\":2}",
      "a toast's file: one line, its keys in order")
    const offerFile = Notes.line(Notes.forDisk({ id: 3, originalId: 3, timestamp: 5, execArgv: "[\"x\"]", buttons: buttons }, "/s/").entry)
    check(offerFile.indexOf("nova-launch") < 0 && offerFile.indexOf("\"x\"") < 0 && JSON.parse(offerFile).asks === true
      && Notes.moot(Notes.parseFiles(offerFile)[0]) && Notes.parseFiles(offerFile)[0].buttons === ""
      && Notes.parseFiles("{\"id\":1,\"timestamp\":2,\"execArgv\":\"[\\\"sh\\\"]\",\"buttons\":" + JSON.stringify(buttons) + "}")[0].execArgv === "",
      "a toast's file keeps no command, only whether it asked something; one that names a command runs none")

    var raw = "{\"id\":1,\"timestamp\":10}\n{\"id\":2,\"summary\":\"Torn\n{\"id\":3,\"timestamp\":30,\"expireTimeout\":-4}\n"
    var rows = Notes.parseFiles(raw)
    check(rows.length === 2 && rows[0].id === 3 && rows[0].expireTimeout === 0 && rows[1].originalId === 1,
      "the files read back newest first, a torn one skipped")
    var replayed = Notes.replayRows(raw, [{ id: 3, originalId: 3, timestamp: 30, expireTimeout: 9000 }, { id: 4, originalId: 4, timestamp: 40 }], 2)
    check(replayed.length === 2 && replayed[0].id === 4 && replayed[1].id === 3 && replayed[1].expireTimeout === 0,
      "the history: the toasts on screen and the files, each once, newest first, up to the limit")
    var withOffer = Notes.replayRows("", [{ id: 5, originalId: 5, timestamp: 50, buttons: buttons }, { id: 6, originalId: 6, timestamp: 60, progress: 40 }, { id: 4, originalId: 4, timestamp: 40 }], 5)
    check(withOffer.length === 1 && withOffer[0].id === 4 && withOffer[0].progress === -1, "the history leaves out an offer and a transfer under way")
    check(Notes.parseFiles("{\"id\":1,\"timestamp\":10,\"progress\":45}\n{\"id\":2,\"timestamp\":20}")[1].progress === 45
      && Notes.parseFiles("{\"id\":2,\"timestamp\":20}")[0].progress === -1, "a toast's file keeps its bar, and an older file has none")
    // A toast with no bar, as the service writes it and reads it back.
    const plainFile = Notes.line(Notes.rowOf({ id: 9, appName: "Mail", summary: "s", urgency: 1, hints: {} }, 90))
    const barFile = Notes.line(Notes.rowOf({ id: 9, appName: "nova-action", summary: "s", urgency: 2, hints: { "value": 0 } }, 90))
    check(Notes.parseFiles(plainFile)[0].progress === -1 && !Notes.moot(Notes.parseFiles(plainFile)[0])
      && Notes.replayRows(plainFile, [], 10).length === 1 && Notes.parseFiles(barFile)[0].progress === 0 && Notes.moot(Notes.parseFiles(barFile)[0]),
      "a toast with no bar is written and read back with none, so the history keeps it; a bar at 0 stays a bar")
    check(Notes.parseFiles("{\"id\":1,\"timestamp\":10,\"progress\":0}")[0].progress === -1
      && Notes.parseFiles("{\"id\":1,\"timestamp\":10,\"progress\":0,\"version\":2}")[0].progress === 0,
      "a bar at 0 in a file from before the version, which said so for every toast, is none")
    check(Notes.expired({ timestamp: 0, deadline: 100 }, 8000, 99) === false
      && Notes.expired({ timestamp: 0, deadline: 100 }, 8000, 100) && Notes.expired({ timestamp: 0 }, 8000, 8000)
      && !Notes.expired({ timestamp: 0 }, 0, 1e15), "a restored toast's deadline counts, and a critical one never runs out")
    const low = { timestamp: 1000, urgency: Notes.LOW, expireTimeout: 0 }
    const moved = { timestamp: 1000, urgency: Notes.NORMAL, expireTimeout: 12000, deadline: 50000 }
    check(Notes.endsAt(low) === 6000 && Notes.endsAt(moved) === 50000
      && Notes.endsAt({ timestamp: 1000, urgency: Notes.CRITICAL, deadline: 50000 }) === 0
      && [low, moved].every(row => !Notes.expired(row, Notes.lifetime(row.urgency, row.expireTimeout), Notes.endsAt(row) - 1)
        && Notes.expired(row, Notes.lifetime(row.urgency, row.expireTimeout), Notes.endsAt(row))),
      "a toast runs out a lifetime after it came, or at the deadline its sender's change gave it, live as after a restart; a critical one never")
    check(Notes.startsOver({ summary: "a", progress: 10 }, { summary: "b", progress: 10 })
      && Notes.startsOver({ urgency: 1 }, { urgency: 0 }) && !Notes.startsOver({ summary: "a", progress: 10 }, { summary: "a", progress: 20 }),
      "its time starts over as what it says changes, or how long it stays, not as its bar moves")
    const places = ["n4", "n3", "n2", "n1", "n0", "c0"].map(stem => ({ stem, urgency: stem[0] === "c" ? Notes.CRITICAL : Notes.NORMAL }))
    const criticals = [6, 5, 4, 3, 2, 1, 0].map(i => ({ stem: "c" + i, urgency: Notes.CRITICAL }))
    check(Object.keys(Notes.shownStems(places, 5)).sort().join() === "c0,n1,n2,n3,n4"
      && Object.keys(Notes.shownStems(criticals.concat(places), 5)).sort().join() === "c2,c3,c4,c5,c6",
      "five show, a critical one before newer others, the newest critical ones of more than five")
    check(Notes.readSettings("{\"dnd\":false,\"pending\":[]}").legacy && Notes.readSettings("{\"version\":3,\"dnd\":true}").dnd === true
      && Notes.readSettings("").dnd === null && Notes.readSettings("").problem === "" && Notes.readSettings("{").problem !== ""
      && Notes.readSettings("null").dnd === null, "notifications.json, and the old one with the history in it")
    const turned = Notes.readSettings("{\"version\":3,\"dnd\":true,\"turn\":\"on 2026-11-16\",\"bySchedule\":true}")
    check(turned.turn === "on 2026-11-16" && turned.bySchedule === true
      && Notes.readSettings("{\"version\":3,\"dnd\":true}").turn === "" && Notes.readSettings("{\"turn\":\"soon\",\"bySchedule\":true}").bySchedule === false
      && Notes.readSettings("{\"turn\":1763326800000}").turn === "" && Notes.readSettings("{").turn === "",
      "and the schedule's last turn made in it, by its day, and whether Do Not Disturb is as it left it; or none")

    var sent = { id: 7, appName: "Mail", appIcon: "", summary: 5, body: "b", image: "", urgency: 0, expireTimeout: -3,
      hints: { "nova-glyph": "g", "nova-exec-argv": "[\"x\"]", "nova-buttons": buttons } }
    var row = Notes.rowOf(sent, 50)
    check(JSON.stringify(row) === "{\"id\":7,\"originalId\":7,\"app\":\"Mail\",\"appIcon\":\"\",\"summary\":\"5\",\"body\":\"b\",\"image\":\"\",\"glyph\":\"g\",\"execArgv\":\"\",\"buttons\":\"\",\"urgency\":0,\"expireTimeout\":0,\"progress\":-1,\"timestamp\":50,\"asks\":false}"
      && Notes.rowOf(sent, 50, 3).id === 3 && Notes.rowOf(sent, 50, 3).originalId === 3,
      "a notification's row: its roles in the file's order, low urgency kept, under the toast's own id when given; a command or buttons in its hints are no part of it")
    var transfer = Notes.rowOf({ id: 8, appName: "nova-action", summary: "s", urgency: 2, hints: { "value": 35 } }, 60)
    check(transfer.progress === 35 && Notes.differs(transfer, Notes.rowOf({ id: 8, appName: "nova-action", summary: "s", urgency: 2, hints: { "value": 40 } }, 60)),
      "a notification's bar is in its row, and a bar that moves is drawn anew")
    sent.body = "changed"
    check(Notes.differs(row, Notes.rowOf(sent, 50)) && !Notes.differs(row, Notes.rowOf(Object.assign({}, sent, { body: "b", id: 9 }), 60)),
      "an update counts when it changes what is drawn")
    check(JSON.stringify(Notes.plain({ timestamp: 1, id: 2, extra: 3 })) === JSON.stringify({ id: 2, originalId: undefined, app: undefined,
      appIcon: undefined, summary: undefined, body: undefined, image: undefined, glyph: undefined, execArgv: undefined, buttons: undefined, urgency: undefined,
      expireTimeout: undefined, progress: undefined, timestamp: 1, asks: undefined }), "a model's row as a plain one: its roles only")
    console.log("DONE")
    Qt.quit()
  }
}
