import QtQuick
import qs.Commons
import "StoreModel.js" as Model

// The front page: a few apps worth a look, other ones each day; the
// best-known; then a few of each kind and the way to all of them.
PageScroll {
  id: page

  property var store: null
  readonly property int cards: Math.max(1, Math.min(4, Math.floor(inner / Style.space(210))))
  readonly property int day: Math.floor(Date.now() / 86400000)
  readonly property var spotlight: Model.spotlight(store.apps, day, cards)

  Shots {
    id: shots
    urls: page.spotlight.map(app => app.shot || "").filter(Boolean)
  }

  SetupCard {
    width: parent.width
    visible: needed
    store: page.store
  }

  Caption {
    width: parent.width
    visible: page.store.flathubFailed && !page.store.catalog.flathub && page.store.missing.length === 0
    text: "Flathub could not be reached, so its apps are missing. Open the App Center again once you are online."
  }

  Column {
    width: parent.width
    visible: page.spotlight.length > 0
    spacing: Style.space(16)

    PageTitle {
      width: parent.width
      text: "Discover"
    }
    Row {
      id: row
      width: parent.width
      spacing: Style.space(20)
      Repeater {
        model: page.spotlight
        delegate: SpotlightCard {
          required property var modelData
          width: (row.width - (page.cards - 1) * row.spacing) / page.cards
          app: modelData
          store: page.store
          file: shots.files[modelData.shot] || ""
        }
      }
    }
  }

  Shelf {
    width: parent.width
    store: page.store
    scroller: page
    title: "Popular"
    apps: Model.picks(page.store.apps, "popular")
  }

  Repeater {
    model: Model.categories
    delegate: Shelf {
      required property var modelData
      width: page.inner
      store: page.store
      scroller: page
      title: modelData.label
      all: modelData.id
      apps: Model.picks(page.store.apps, modelData.id)
    }
  }
}
