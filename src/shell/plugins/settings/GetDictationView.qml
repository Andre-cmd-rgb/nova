import QtQuick
import qs.Ui

// Dictation's page while its package is not installed: one line that offers
// it. The shell takes it up as it is installed, and its own page is there in
// place of this one.
Section {
  property alias passed: line.passed

  InstallLine {
    id: line
    pkg: "nova-dictation"
    label: "Dictation"
    offer: "Hold Super+D and speak: the words are written where the cursor is. Nothing you say leaves this computer."
    after: "Starting it"
  }
  footer: Failure { text: line.failed }
}
