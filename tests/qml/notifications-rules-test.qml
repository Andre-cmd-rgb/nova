import QtQuick
import Quickshell
import "plugins/notifications/Notes.js" as Notes

// The notifications' rules: what of a sender's markup is drawn, what a file
// of commands may run, how long a toast stays, and how the rows are piled,
// listed, let go and read back.
ShellRoot {
  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function is(what, got, want) {
    const same = JSON.stringify(got) === JSON.stringify(want)
    console.log((same ? "ok   " : "FAIL ") + what + (same ? "" : ": got " + JSON.stringify(got)))
  }

  function note(changes) {
    return Object.assign({ id: 1, appName: "Chat", desktopEntry: "", appIcon: "", image: "", summary: "Hi", body: "", urgency: 1, expireTimeout: -1, hints: {}, actions: [] }, changes)
  }

  function row(key, changes) {
    return Object.assign(Notes.rowOf(note(), null, null, 0), { key: key, up: true }, changes)
  }

  function run() {
    const text = body => Notes.markup(body).text
    is("the tags a sender may use are kept, its pictures never",
      text("<b>Hi</b><img src=\"http://x/y.png\"> <I>there</I><IMG/><span style='x'>!</span>"), "<b>Hi</b> <i>there</i>!")
    is("a tag put together from two is no tag",
      text("<im<img src=\"http://a/d.png\">g src=\"http://a/b.png\">"), "&lt;img src=&quot;http://a/b.png&quot;&gt;")
    is("what only looks like a tag is text", text("I <3 you, Vec<u8> & a <b && c> d"), "I &lt;3 you, Vec&lt;u8&gt; &amp; a &lt;b &amp;&amp; c&gt; d")
    is("entities are read once", [text("Tom &amp;amp; &lt;b&gt; &#39;x&#x27;"), Notes.markup("Tom &amp; &lt;b&gt;").plain], ["Tom &amp;amp; &lt;b&gt; 'x'", "Tom & <b>"])
    is("tags left open are closed, one closed alone is dropped", [text("<b><i>x"), text("</b>x</i>"), text("<b><i>x</b>y</i>")], ["<b><i>x</i></b>", "x", "<b><i>x</i></b>y"])
    is("lines break at the sender's breaks, and never twice", text("\none\r\n\n two<br>three<p>four</p>\n"), "one<br/>two<br/>three<br/>four")
    const linked = Notes.markup("<a href=\"https://a.b/?x=1&amp;y=2\">here</a> <a href=\"javascript:alert(1)\">no</a> <a href='file:///etc/passwd'>no</a> <a href=mailto:a@b.c>mail</a>")
    is("a link opens the web or a mail, and names its place", [linked.text, linked.links],
      ["<a href=\"0\">here</a> no no <a href=\"1\">mail</a>", ["https://a.b/?x=1&y=2", "mailto:a@b.c"]])

    const began = Date.now()
    for (let i = 0; i < 100; i++) {
      text("x" + " ".repeat(4000) + "x")
      Notes.withSite("Chromium", "", " ".repeat(4000) + "x")
    }
    is("a body of spaces takes no time", Date.now() - began < 1000, true)

    const site = (app, body) => [Notes.withSite(app, "", body).site, Notes.withSite(app, "", body).body]
    is("a browser's notification says whose page it is", [site("Google Chrome", "<a href=\"https://mail.x.org/\">mail.x.org</a>\n\nHi"), site("Chromium", "x.org\nHi")],
      [["mail.x.org", "Hi"], ["x.org", "Hi"]])
    is("and no other loses its first words", [site("Chromium", "x.org is down"), site("Firefox", "x.org\nHi")], [["", "x.org is down"], ["", "x.org\nHi"]])

    const name = "0123456789abcdef0123456789abcdef"
    is("a file of commands is named by 32 hex digits alone", [name, "../" + name.slice(3), name + "0", "", 7].map(word => Notes.commandName({ "nova-command": word })),
      [name, "", "", "", ""])
    is("what it runs is a program and its words, three buttons at most",
      Notes.commandsOf(JSON.stringify({ argv: ["a", "b c"], buttons: [{ says: " Go ", argv: ["x"], main: true }, { says: "", argv: ["x"] }, { says: "No", argv: ["-rf"] },
        { says: "2", argv: ["x"] }, { says: "3", argv: ["x"] }, { says: "4", argv: ["x"] }] })),
      { run: ["a", "b c"], answers: [{ says: "Go", argv: ["x"], main: true }, { says: "2", argv: ["x"], main: false }, { says: "3", argv: ["x"], main: false }] })
    is("and anything else nothing", ["", "[1]", "null", "{", "{\"argv\":[\"-x\"]}"].map(text => Notes.commandsOf(text)), [null, null, null, null, { run: null, answers: [] }])

    is("a transfer's line goes from 0 to 100", ["40", 140, -3, "", undefined, "x", 0].map(value => Notes.progressOf({ value: value })), [40, 100, -1, -1, -1, -1, 0])
    is("a toast stays 5 s or 8 s, as long as asked up to 30 s, or until it is closed",
      [Notes.stays(0, -1), Notes.stays(1, -1), Notes.stays(1, 12000), Notes.stays(1, 90000), Notes.stays(1, 0), Notes.stays(0, 0), Notes.stays(2, 5000)],
      [5000, 8000, 12000, 30000, 0, 5000, 0])

    const made = Notes.rowOf(note({ summary: "x".repeat(2000), appIcon: "chat", image: "image://icon/chat", hasInlineReply: true, inlineReplyPlaceholder: "Reply",
      actions: [{ identifier: "default", text: "Open" }, { identifier: "read", text: "Mark as read" }, { identifier: "settings", text: "Settings" }] }), null, null, 5)
    is("a row has the buttons but the click's, no picture that is the app's own icon, and words cut short",
      [made.key, made.answers.map(answer => answer.says + answer.minor), made.image, made.summary.length, made.reply], ["5-1", ["Mark as readfalse", "Settingstrue"], "", 1024, "Reply"])
    const broken = Notes.rowOf(note({ appName: "Ch\nat", summary: "one\n\n two\t", hasInlineReply: true, inlineReplyPlaceholder: "Re\nply", hints: { "nova-glyph": "\n\n" },
      actions: [{ identifier: "read", text: "Mark\nas read" }] }), null, null, 5)
    is("what has one line stays on it", [broken.app, broken.summary, broken.reply, broken.glyph, broken.answers[0].says], ["Ch at", "one two", "Re ply", "", "Mark as read"])
    is("Nova's own answer to what was just done is only passing",
      [{ run: null, answers: [] }, null].map(said => Notes.rowOf(note({ appName: "nova-action", urgency: 0 }), said, null, 0).passing), [true, false])

    const ours = { own: true, app: "nova-action" }
    is("held back, Nova's own and a script's critical ones still come, no app's",
      [ours, { app: "nova-action" }, { app: "notify-send", urgency: 2 }, { app: "Slack", urgency: 2 }].map(row => Notes.comesUp(row, "on") === true), [true, false, true, false])
    is("under the lock, only what is critical waits on top", [ours, { app: "Slack", urgency: 2 }].map(row => Notes.comesUp(row, "locked")), [false, true])

    const rows = [row("1"), row("2", { app: "Mail" }), row("3"), row("4", { app: "Mail", urgency: 2, stays: 0 }), row("5", { up: false }), row("6", ours), row("7", ours)]
    const keys = piles => piles.map(pile => pile.rows.map(row => row.key).join("+")).join(" ")
    is("an app's toasts are one pile, what waits for an answer and Nova's own stand alone, critical ones first", keys(Notes.piles(rows, "")), "4 1+3 2 6 7")
    is("an app that goes by its desktop entry alone, as in a Flatpak, has a pile too, and what names neither has none",
      keys(Notes.piles([row("1", { app: "", entry: "org.gnome.Fractal" }), row("2", { app: "", entry: "org.gnome.Fractal" }), row("3", { app: "" }), row("4", { app: "" })], "")), "1+2 3 4")
    is("one being replied to stays on top of its pile", keys(Notes.piles(rows, "3")), "4 3+1 2 6 7")
    is("the list has each app's together", Notes.lines(rows).map(line => line.head ? line.key : line.row.key).join(" "), "app chat 1 3 5 app mail 2 4 app nova 6 7")

    const many = Array.from({ length: Notes.KEPT + 2 }, (one, at) => row(String(at), { up: at > Notes.KEPT }))
    is("past the most it keeps, the oldest go, those on screen last", Notes.over(many).map(row => row.key), [String(Notes.KEPT), String(Notes.KEPT - 1)])

    const back = Notes.readBack(Notes.written([
      row("1", { answers: [{ says: "Yes", id: "yes" }], reply: "Reply", image: "image://qsimage/1" }), row("2", { progress: 3 }),
      row("3", Object.assign({ answers: [{ says: "Reopen", argv: ["x"] }] }, ours)), row("4", { passing: true })], { 1: { at: 9 } }, "now"), "now")
    is("a restart brings back what was said, with no buttons, no offer and no transfer",
      [back.rows.map(row => [row.key, row.answers.length, row.reply, row.image]), back.ends], [[["1", 0, null, ""]], { 1: { at: 9 } }])
    is("and nothing from a file cut short", Notes.readBack("{\"rows\":[", "now").rows.length, 0)
    is("nor from the session before, after a quick logout and login", Notes.readBack(Notes.written([row("1", {})], {}, "before"), "now").rows.length, 0)

    console.log("DONE")
    Qt.quit()
  }
}
