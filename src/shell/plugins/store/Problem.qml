import QtQuick
import qs.Commons
import qs.Ui

// Why a job failed, and the way to the system update when it needs that.
Column {
  id: problem

  property var st: null
  property var store: null

  visible: st.error !== ""
  spacing: Style.space(8)

  Caption {
    width: parent.width
    text: problem.st.error
    color: warning()
  }
  Button {
    visible: problem.st.update
    tabStop: true
    bordered: true
    text: "Open Software update"
    onClicked: problem.store.openSoftwareUpdate()
  }
}
