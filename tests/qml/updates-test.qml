import QtQuick
import Quickshell
import "plugins/settings/UpdatesModel.js" as Model
import "Commons/Updates.js" as Updates

// Software Update in words, from nova update --check's line and the status
// nova update --status keeps of Nova's own run: Nova alone, with the apps'
// updates no more than a word that the App Center has them.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    var none = {}
    var running = { state: "running", text: "Downloading", progress: 22 }
    var building = { state: "running", text: "Installing", progress: -1 }
    var restart = { state: "done", restart: true, progress: 100 }
    var done = { state: "done", restart: false, progress: 100 }
    var problemsRestart = { state: "problems", restart: true, progress: 100, failed: ["visual-studio-code-bin"] }
    var failed = { state: "failed", error: "cannot reach GitHub", progress: 40 }

    check(JSON.stringify(Updates.parse("available 1.2.0 apps google-chrome visual-studio-code-bin")) === '{"nova":"available","version":"1.2.0","apps":["google-chrome","visual-studio-code-bin"]}', "the check's line: Nova's part, then the apps behind")
    check(JSON.stringify(Updates.parse("apps google-chrome")) === '{"nova":"current","version":"","apps":["google-chrome"]}' && Updates.parse("repair apps google-chrome").nova === "repair", "the apps alone, or after a repair")
    check(Updates.parse("current").apps.length === 0 && Updates.parse("") === null && Updates.parse("error") === null && Updates.parse("available") === null && Updates.parse("current apps x") === null && Updates.parse("repair apps") === null, "a line that is none of these is no answer")
    check(Updates.novaWaits(Updates.parse("unfinished 1.0.1")) && !Updates.novaWaits(Updates.parse("repair apps google-chrome")) && !Updates.novaWaits(null), "whether Nova itself has an update")

    check(Model.summary(none, "", true).detail === "Checking for updates…" && Model.summary(none, "", true).action === "", "asked, not answered yet")
    check(JSON.stringify(Model.summary(none, "available 1.0.0-beta.11", true)) === '{"detail":"Nova 1.0.0-beta.11 is available.","action":"update"}', "a release")
    check(JSON.stringify(Model.summary(none, "available 1.0.0-beta.11 apps google-chrome", true)) === '{"detail":"Nova 1.0.0-beta.11 is available.","action":"update"}', "a release, with apps behind beside it: Nova's alone")
    check(JSON.stringify(Model.summary(none, "unfinished 1.0.1-rc.8", true)) === '{"detail":"The update to Nova 1.0.1-rc.8 did not finish.","action":"update"}', "an update that did not finish")
    check(JSON.stringify(Model.summary(none, "apps google-chrome visual-studio-code-bin", true)) === '{"detail":"Nova is up to date.","action":"check"}', "the apps alone: Nova is up to date")
    check(Model.appsWaiting("apps google-chrome") && Model.appsWaiting("available 1.2.0 apps visual-studio-code-bin") && !Model.appsWaiting("available 1.2.0") && !Model.appsWaiting("error"), "the apps behind, for the word that the App Center has them")
    check(JSON.stringify(Model.summary(none, "repair", true)) === '{"detail":"Nova is up to date, and this computer\'s drivers need a repair.","action":"repair"}', "a repair alone, which needs no release")
    check(Model.summary(none, "repair apps google-chrome", true).action === "repair", "a repair with apps behind")
    check(Model.summary(none, "current", true).detail === "Nova is up to date." && Model.summary(none, "current", true).action === "check" && Model.summary(none, "error", true).detail === "Could not check for updates.", "current, or no answer")

    check(Model.summary(running, "available 1.0.0", true).detail === "Downloading…" && Model.summary(running, "", true).action === "", "a run says what it does, and offers nothing")
    check(Updates.fraction(running) === 0.22 && Updates.fraction(building) === -1 && Updates.fraction(none) === -1, "how far, or not known")
    check(Updates.runState(running, false) === "stopped" && Model.summary(running, "", false).action === "retry", "a run killed from outside is not running")
    check(Model.summary(failed, "", true).detail === "The update did not finish: cannot reach GitHub." && Model.summary(failed, "", true).action === "retry", "a failure says why, and offers another try")
    check(Model.summary({ state: "failed", error: "pacman could not install v1.1.0. Nothing was changed." }, "", true).detail === "The update did not finish: pacman could not install v1.1.0. Nothing was changed.", "a reason that ends its own sentence gets no second full stop")
    check(Model.summary(restart, "current", true).action === "restart", "installed, a restart to finish")
    check(Model.summary(done, "current", true).detail === "Nova is up to date.", "done: the check speaks again")
    check(JSON.stringify(Model.summary(problemsRestart, "current", true)) === '{"detail":"Restart to finish the update.","action":"restart"}', "a run that had the apps too: Nova's end alone, the apps' are the App Center's")
    check(JSON.stringify(Model.summary(none, "available 1.2.0", true, true)) === '{"detail":"The App Center is updating apps. Nova can be updated once that is done, or stopped there.","action":""}', "while the apps' run goes, Nova's waits")
    check(Model.summary(running, "", true, true).detail === "Downloading…", "and Nova's own run, under way, is said first")

    check(Model.availableVersion("available 1.1.0") === "1.1.0" && Model.availableVersion("available 1.1.0 apps google-chrome") === "1.1.0" && Model.availableVersion("current") === "", "the release for its notes")
    check(Model.versionText("1.0.0rc.5") === "1.0.0-rc.5" && Model.versionText("1.1.0") === "1.1.0" && Model.versionText("v1.0.0-beta.2") === "1.0.0-beta.2", "the installed version as its release is named")
    check(Model.appList(["google-chrome", "flathub"]) === "Chrome and Flathub's apps", "the welcome's apps by name")
    check(Model.tail("a\nb\nc\n", 2) === "b\nc", "the end of the log")

    console.log("DONE")
    Qt.quit()
  }
}
