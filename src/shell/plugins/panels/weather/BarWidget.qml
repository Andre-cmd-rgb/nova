import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../audio/menu"
import "Model.js" as Model

// The weather on the bar: the picture of the weather now, there once there is
// an answer. A click opens the menu with the rest: the temperature, the wind
// and the next three days, and the place it is all for, which can be another.
// The asking is the service's (Forecast.qml), one for every screen.
Panel {
  id: weather
  widgetId: "nova.weather"
  sharedId: "nova.weather"

  readonly property var forecast: shared
  readonly property var place: forecast?.place ?? null
  readonly property var now: forecast?.now ?? null
  readonly property bool imperial: Model.imperial(setting("unit", ""), place?.country ?? "", Qt.locale().name)
  readonly property color soft: Commons.Color.quieter(ink, Commons.Color.popups.background, 0.71)
  // Beside the clock, where the bar's peek comes down.
  readonly property bool hidesPeek: true

  visible: button.glyph !== ""
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  function open() {
    opened = true
    cursor.start("edit")
    forecast?.look()
    if (forecast?.located && !place) edit()
  }

  function close() {
    leave()
    opened = false
  }

  // As the bar's IPC calls the toggle, and the menu with the field open.
  function togglePanel() {
    toggle()
  }

  // ------------------------------------------------------- another place

  property bool editing: false
  property var found: []
  // The search <found> answers, and whether the last one got no answer.
  property string searched: ""
  property bool unanswered: false

  function edit() {
    if (!opened) open()
    editing = true
    field.text = ""
    // After the menu, which takes the keys as it opens.
    Qt.callLater(() => { if (weather.editing) field.forceActiveFocus() })
  }

  function leave() {
    if (!editing) return
    editing = false
    found = []
    searched = ""
    unanswered = false
    cursor.start("edit")
    card.listen()
  }

  function choose(place) {
    forecast?.choose(place)
    leave()
  }

  // From two letters, a moment after the last.
  function search() {
    const typed = field.text.trim()
    if (typed.length < 2) {
      found = []
      searched = ""
    } else if (!finder.running && typed !== searched) {
      unanswered = false
      finder.about = typed
      finder.command = ["curl", "-fsS", "--max-time", "5", Model.searchUrl(typed)]
      finder.running = true
    }
  }

  function answer(text) {
    if (!editing) return
    found = Model.suggestions(text)
    unanswered = !Model.parsed(text)
    searched = unanswered ? "" : finder.about
    // The rows come in under a pointer that rests there, which is no choice.
    cursor.start("found 0")
    cursor.shown = found.length > 0
    cursor.still = true
    settled.restart()
  }

  Timer { id: settled; interval: 300; onTriggered: cursor.still = false }

  // Return in the field takes the town lit, once the towns are those of what
  // is typed; before that it looks for them at once.
  function entered() {
    const typed = field.text.trim()
    if (typed !== "" && typed !== searched) {
      pause.stop()
      search()
    } else if (cursor.shown) pressed()
  }

  Process {
    id: finder
    property string about: ""
    stdout: StdioCollector { onStreamFinished: weather.answer(text) }
    onRunningChanged: if (!running && weather.editing && field.text.trim() !== about) pause.restart()
  }

  Timer {
    id: pause
    interval: 300
    onTriggered: weather.search()
  }

  MenuCursor {
    id: cursor
    stops: weather.editing ? weather.found.map((place, i) => "found " + i).concat(weather.place?.set ? "clear" : []) : ["edit"]
  }

  function pressed() {
    const [kind, index] = cursor.at.split(" ")
    if (kind === "edit") edit()
    else if (kind === "clear") choose(null)
    else if (found[index]) choose(found[index])
  }

  BarIcon {
    id: button
    anchors.fill: parent
    bar: weather.bar
    // With no weather it is there while the menu is, which hangs from it.
    glyph: weather.forecast?.glyph || (weather.opened ? Model.PIN : "")
    slot: Style.bar.statusSlot
    Accessible.name: "Weather"
    onClicked: which => {
      if (which === Qt.MiddleButton) weather.forecast?.refresh()
      else weather.toggle()
    }
  }

  // --------------------------------------------------------------- the menu

  component Words: Text {
    textFormat: Text.PlainText
    color: weather.ink
    font { family: Style.font.family; pixelSize: Style.font.body }
  }

  component Said: Words {
    width: parent ? parent.width : implicitWidth
    wrapMode: Text.WordWrap
    color: weather.soft
    font.pixelSize: Style.font.bodySmall
  }

  // Three readings or days side by side, a third of the menu each.
  component Third: Column {
    width: parent ? Math.floor(parent.width / 3) : implicitWidth
    spacing: Style.space(4)
  }

  component Centred: Words {
    width: parent ? parent.width : implicitWidth
    horizontalAlignment: Text.AlignHCenter
    elide: Text.ElideRight
  }

  component Name: Centred {
    color: weather.soft
    font { pixelSize: Style.font.caption; bold: true; letterSpacing: Style.font.capsSpacing }
  }

  QuickMenu {
    id: card
    widget: button
    host: weather
    cursor: cursor
    typing: weather.editing
    onPressed: weather.pressed()

    PanelHeader {
      visible: !weather.place
      glyph: Model.PIN
      title: "Weather"
      note: weather.forecast?.located ? "No place yet" : ""
      ink: weather.ink
    }

    Item {
      visible: !!weather.place
      width: parent.width
      height: Math.max(picture.height, where.height)

      Row {
        id: picture
        spacing: Style.space(16)

        Words {
          anchors.verticalCenter: parent.verticalCenter
          text: weather.forecast?.glyph || Model.PIN
          font.pixelSize: Style.font.heroGlyph
        }

        Words {
          anchors.verticalCenter: parent.verticalCenter
          visible: weather.now !== null
          text: Model.degrees(weather.now?.temperature, weather.imperial)
          font { pixelSize: Style.font.hero; bold: true }
        }
      }

      Column {
        id: where
        anchors { left: picture.right; leftMargin: Style.space(16); right: parent.right; verticalCenter: parent.verticalCenter }
        spacing: Style.space(2)

        Words {
          width: parent.width
          horizontalAlignment: Text.AlignRight
          elide: Text.ElideRight
          text: weather.place?.name || "Your place"
          font { pixelSize: Style.font.title; bold: true }
        }

        Words {
          width: parent.width
          horizontalAlignment: Text.AlignRight
          elide: Text.ElideRight
          visible: text !== ""
          text: Model.word(weather.now)
          color: weather.soft
        }
      }
    }

    Said {
      visible: !weather.editing && weather.now === null && weather.place !== null
      text: weather.forecast?.offline ? "No weather while the computer is offline."
        : weather.forecast?.spent ? "Open-Meteo does not answer. It is asked again in a few minutes."
        : "Asking for the weather…"
    }

    Row {
      visible: !weather.editing && weather.now !== null
      width: parent.width

      Repeater {
        model: [
          { name: "FEELS LIKE", value: Model.degrees(weather.now?.feels, weather.imperial) },
          { name: "WIND", value: Model.wind(weather.now?.wind, weather.imperial) },
          { name: "HUMIDITY", value: Model.percent(weather.now?.humidity) }
        ]

        Third {
          required property var modelData
          Name { text: modelData.name }
          Centred { text: modelData.value }
        }
      }
    }

    PanelSeparator {
      visible: days.visible
      foreground: weather.ink
    }

    Row {
      id: days
      visible: !weather.editing && days.ahead.length > 0
      width: parent.width
      readonly property var ahead: weather.forecast?.days ?? []

      Repeater {
        model: days.ahead

        Third {
          id: day
          required property var modelData
          Accessible.role: Accessible.StaticText
          Accessible.name: name.text + ", " + Model.word({ code: modelData.code }) + ", " + high.text + " to " + low.text

          Name {
            id: name
            text: Qt.locale("en_US").dayName(new Date(day.modelData.date + "T12:00:00").getDay(), Locale.LongFormat).toUpperCase()
          }

          Centred {
            text: day.modelData.glyph
            font.pixelSize: Style.font.display
          }

          Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Style.space(6)

            Words {
              id: high
              text: Model.degrees(day.modelData.high, weather.imperial)
            }

            Words {
              id: low
              text: Model.degrees(day.modelData.low, weather.imperial)
              color: weather.soft
            }
          }
        }
      }
    }

    PanelSeparator {
      visible: !weather.editing
      foreground: weather.ink
    }

    ChoiceRow {
      visible: !weather.editing
      menu: card
      place: "edit"
      icon: Model.PIN
      text: weather.place?.set ? "Change the place" : "Set your town"
      note: weather.place && !weather.place.set ? "Now your time zone's city" : ""
      Accessible.role: Accessible.Button
      onClicked: weather.edit()
    }

    // The field, the towns found for what is in it, and who hears of it.
    TextField {
      id: field
      visible: weather.editing
      width: parent.width
      paper: Commons.Color.popups.background
      tint: weather.ink
      placeholderText: "Your town"
      Accessible.name: "Your town"
      onTextEdited: pause.restart()
      Keys.onPressed: event => {
        switch (event.key) {
        case Qt.Key_Escape: weather.leave(); break
        case Qt.Key_Down: cursor.move(1); break
        case Qt.Key_Up: cursor.move(-1); break
        case Qt.Key_Return:
        case Qt.Key_Enter: weather.entered(); break
        default: return
        }
        event.accepted = true
      }
    }

    Column {
      visible: weather.editing && cursor.stops.length > 0
      width: parent.width
      spacing: Style.space(4)

      Repeater {
        model: weather.found

        ChoiceRow {
          required property var modelData
          required property int index
          menu: card
          place: "found " + index
          icon: Model.PIN
          text: modelData.name
          note: modelData.region
          Accessible.role: Accessible.Button
          onClicked: weather.choose(modelData)
        }
      }

      ChoiceRow {
        visible: weather.editing && !!weather.place?.set
        menu: card
        place: "clear"
        icon: "󰥔"
        text: "Use my time zone's city"
        Accessible.role: Accessible.Button
        onClicked: weather.choose(null)
      }
    }

    Said {
      visible: weather.editing
      text: weather.forecast?.offline ? "Towns are looked up at Open-Meteo, once the computer is online."
        : weather.unanswered ? "Open-Meteo does not answer. Press Return to ask again."
        : weather.searched !== "" && weather.found.length === 0 ? "No town called “" + weather.searched + "” was found."
        : "What you type goes to Open-Meteo to find the town, and then the town's coordinates for its weather. Nothing else is sent."
    }
  }
}
