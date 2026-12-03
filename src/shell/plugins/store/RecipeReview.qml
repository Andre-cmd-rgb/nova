import QtQuick
import Quickshell.Io
import "AppUpdates.js" as Updates

// Reading the recipe of an app that was held: Chrome's or VS Code's, whose
// AUR recipe changed more than its version since the last build here (nova
// apps install --review prints the change, and the commit it is at). The
// commit shown, and so the one Build approves, is always the one read for
// the app that is open, also when another was asked for while the first was
// being read.
QtObject {
  id: review

  // The app whose recipe is open, by package; "" for none.
  property string reviewing: ""
  // What --review printed for it: "commit <hash>", then the change.
  property string reviewText: ""
  readonly property string commit: Updates.reviewCommit(reviewText)
  readonly property string body: Updates.reviewBody(reviewText)
  readonly property bool reading: reviewProc.running

  function review(pkg) {
    reviewing = pkg
    reviewText = ""
    // A read still going is for the app before: its end starts this one's.
    if (pkg === "" || reviewProc.running) return
    reviewProc.pkg = pkg
    reviewProc.running = true
  }

  // What reads a recipe; tests/qml/updates-review-test.qml sees it end.
  property Process reviewProc: Process {
    property string pkg: ""
    command: ["nova-apps-install", "--review", pkg]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: if (review.reviewProc.pkg === review.reviewing) review.reviewText = String(text || "")
    }
    onExited: {
      if (review.reviewing === "" || review.reviewing === pkg) return
      pkg = review.reviewing
      running = true
    }
  }
}
