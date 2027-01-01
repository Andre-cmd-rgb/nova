import QtQuick
import qs.Commons
import qs.Ui
import "StoreModel.js" as Model

// The AUR without a program to build from it, and the way to one.
Column {
  id: needs

  property var store: null
  readonly property var st: Model.status({ sources: [] }, store.installed, store.jobs.jobs.paru || null, store.isAsked("paru"))

  spacing: Style.space(8)

  Caption {
    width: parent.width
    text: "To build from it you need a helper. CachyOS has paru, which shows you each recipe first."
  }
  Button {
    visible: needs.st.action !== "busy"
    tabStop: true
    bordered: true
    text: "Install paru"
    onClicked: needs.store.installHelper()
  }
  Progress {
    visible: needs.st.action === "busy"
    width: Math.min(parent.width, Style.space(320))
    st: needs.st
  }
  Problem {
    width: parent.width
    st: needs.st
    store: needs.store
  }
}
