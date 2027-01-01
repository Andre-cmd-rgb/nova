import QtQuick
import qs.Commons
import qs.Ui

// How far a job is: a bar, and what it does.
Column {
  property var st: null

  spacing: Style.space(6)

  ProgressLine {
    width: parent.width
    fraction: parent.st.progress
  }
  Caption {
    width: parent.width
    text: parent.st.text
  }
}
