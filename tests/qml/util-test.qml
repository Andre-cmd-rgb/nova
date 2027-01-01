import QtQuick
import Quickshell
import qs.Commons

// Util's pure helpers. decodeBase64 carries the theme and the image picker's
// rows over IPC: UTF-8 text in, and nothing at all for what is not. stepIndex
// moves the menu's and the clipboard's cursor. loadsAsync keeps Quickshell's
// own pictures off Qt's image thread.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    check(Util.decodeBase64("w7FvdmEg4pyTIHswLDF9") === "ñova ✓ {0,1}", "base64 decodes to UTF-8 text")
    check(Util.decodeBase64("YmFja2dyb3VuZCA9ICMxZTFlMmUK") === "background = #1e1e2e\n", "a theme line survives the trip")
    check(Util.decodeBase64("") === "" && Util.decodeBase64(undefined) === "", "nothing decodes to nothing")
    check(Util.decodeBase64("/w==") === "", "bytes that are not UTF-8 decode to nothing")
    // A helper's error, as Settings shows it: the last line, without the
    // program's name, a sentence.
    check(Util.failureText("nova-dns: '1.2.3' is not a DNS server address; nothing was changed\n", "x")
      === "'1.2.3' is not a DNS server address; nothing was changed.", "a helper's error loses its name and gains a full stop")
    check(Util.failureText("lpadmin said this\nnova-printers: CUPS is not running.", "x") === "CUPS is not running.",
      "the last line, a full stop kept once")
    check(Util.failureText("nova-printers: the printer is off", "x") === "The printer is off.", "from a capital")
    check(Util.failureText("", "Could not.") === "Could not." && Util.failureText(undefined, "Could not.") === "Could not."
      && Util.failureText("\n  \n", "Could not.") === "Could not.", "nothing said: the page's own words")
    check(Util.failureText("nova-dns: \n", "Could not.") === "Could not." && Util.failureText("nova-dns:", "Could not.") === "Could not."
      && Util.failureText("nova-dns:   \t ", "Could not.") === "Could not.", "only the program's name said: the page's own words")
    check(Util.failureText("nova-dns:  the server is down ", "x") === "The server is down.", "the spaces around the reason go")
    check(Util.failureText("nova-settings: nova-dns: the server is down", "x") === "The server is down."
      && Util.failureText("nova-update: nova update: the battery is low", "x") === "The battery is low."
      && Util.failureText("nova update: the battery is low", "x") === "The battery is low.", "a Nova program's name under it goes too")
    check(Util.failureText("nova-update: pacman: could not lock the database", "x") === "pacman: could not lock the database.",
      "another program's name under it stays, in its own case")
    // pkexec refused: the password not accepted, in the page's words.
    var refused = "Error executing command as another user: Not authorized\n\nThis incident has been reported.\n"
    check(Util.failureText(refused, "Could not change DNS.") === "Could not change DNS: the password was not accepted."
      && Util.failureText(refused, "") === "The password was not accepted.", "pkexec's refusal says the password was not accepted")
    check(Util.failureText("Error executing command as another user: Request dismissed\n", "Could not change DNS.") === "Could not change DNS."
      && Util.failureText("Error executing command as another user: Request dismissed\n", "") === "", "pkexec closed unanswered: the page's own words")
    check(Util.failureText("Error executing command as another user: No authentication agent found.\n", "That did not work. Try again.")
      === "That did not work: no authentication agent found.", "another pkexec failure: the page's words, and pkexec's")
    check(Util.stepIndex(0, -1, 4) === 3 && Util.stepIndex(3, 1, 4) === 0, "an arrow wraps round the ends")
    check(Util.stepIndex(0, -6, 4) === 0 && Util.stepIndex(1, 6, 4) === 3 && Util.stepIndex(9, -6, 12) === 3,
      "a page stops at the ends")
    // Hyprland's windows, as Quickshell lists them: the shell's own are
    // org.quickshell's, told apart by their titles.
    var here = { id: 2 }, there = { id: 5 }
    var windows = [
      { title: "Settings", wayland: { appId: "org.gnome.Settings" }, workspace: there },
      { title: "Calendar", wayland: { appId: "org.quickshell" }, workspace: here },
      { title: "Settings", wayland: null, lastIpcObject: { "class": "org.quickshell" }, workspace: there },
      { title: "Clock", wayland: { appId: "org.quickshell" }, workspace: null },
    ]
    check(Util.onAnotherWorkspace(windows, "Settings", 2) && !Util.onAnotherWorkspace(windows, "Settings", 5),
      "the shell's window on another workspace is told from one on this")
    check(!Util.onAnotherWorkspace(windows, "Calendar", 2) && Util.onAnotherWorkspace(windows, "Calendar", 3),
      "by its title and its workspace")
    check(!Util.onAnotherWorkspace([windows[0]], "Settings", 2), "another program's window of the same title is not the shell's")
    check(!Util.onAnotherWorkspace(windows, "Clock", 2) && !Util.onAnotherWorkspace(windows, "Settings", null)
      && !Util.onAnotherWorkspace(undefined, "Settings", 2) && !Util.onAnotherWorkspace(windows, "Weather", 2),
      "a workspace not known, none focused, no windows or no such window: it is here")
    // A window opens bigger on a bigger screen, a little, and never past a quarter.
    check(Util.windowGrowth(1366, 768, 1) === 1 && Util.windowGrowth(1920, 1080, 1.25) === 1,
      "a small screen, or a big one at a big UI size, gets the usual size")
    var laptop = Util.windowGrowth(2400, 1500, 1), monitor = Util.windowGrowth(2560, 1440, 1)
    check(laptop === 1.25 && monitor === 1.25, "a 16\" 4K laptop's 2400x1500, and 2560x1440, grow by a quarter: " + laptop + ", " + monitor)
    check(Math.abs(Util.windowGrowth(1920, 1080, 1) - 1.1) < 1e-9, "1920x1080 by a tenth")
    check(Math.abs(Util.windowGrowth(3440, 1080, 1) - 1.1) < 1e-9, "an ultrawide counts by its height")
    check(Util.windowGrowth(7680, 4320, 1) === 1.25 && Util.windowGrowth(NaN, 1080, 1) === 1, "capped at a quarter; nonsense is the usual size")
    const laid = Util.normalizeLayout({ left: ["a", { id: "b", off: true }, { id: "c", format: "x" }], right: [{ id: "d", off: false }, { off: true }, 3] })
    check(JSON.stringify(laid) === JSON.stringify({ left: [{ id: "a" }, { id: "c", format: "x" }], center: [], right: [{ id: "d", off: false }] }),
      "a layout as the bar reads it: a widget switched off is left out, the rest kept")
    // What an Image may load on Qt's image thread: never a picture an image
    // provider gives (Quickshell's own map of them has no lock), however its
    // address is written.
    check(Util.loadsAsync("file:///home/me/a%20b.png") && Util.loadsAsync("https://example.org/cover.jpg")
      && Util.loadsAsync("data:image/png;base64,iVBORw0KGgo=") && Util.loadsAsync(""),
      "a file, a web address and a data: URL load in the background")
    check(!Util.loadsAsync("image://qsimage/3/1") && !Util.loadsAsync("image://qspixmap/4")
      && !Util.loadsAsync("image://icon/firefox") && !Util.loadsAsync("IMAGE://QSIMAGE/3/1") && !Util.loadsAsync(" image://qsimage/3"),
      "a picture from an image provider, whatever its case, loads on the main thread")
    // As an Image has its source: resolved, as Qt.resolvedUrl does.
    check(!Util.loadsAsync(Qt.resolvedUrl("image://QsImage/9/0")) && Util.loadsAsync(Qt.resolvedUrl("/nowhere/a.png")),
      "and so does an address as Qt resolves it, a url and not a string")
    console.log("DONE")
    Qt.quit()
  }
}
