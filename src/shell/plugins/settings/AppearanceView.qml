import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "WelcomeModel.js" as WelcomeModel

// Settings' Appearance: the theme and the background, the text, and how
// windows look and move.
Column {
  id: root

  property var info: ({})
  property var run: null

  spacing: Style.spacing.huge

  Section {
    title: "THEME"
    Tiles {
      objectName: "themes"
      Repeater {
        model: root.info.themes || []
        delegate: Tile {
          required property var modelData
          name: WelcomeModel.title(modelData.name)
          named: true
          chosen: modelData.name === root.info.theme
          onPicked: root.run(["nova-theme", "set", modelData.name], { theme: modelData.name })

          ThemeFace {
            anchors.fill: parent
            theme: modelData
            picture: WelcomeModel.picture(Commons.Backgrounds.rows, modelData.name)
          }
        }
      }
    }
  }

  Section {
    visible: (root.info.adaptive || "") !== "" || (root.info.accent || "") !== ""
    ListRow {
      visible: (root.info.adaptive || "") !== ""
      label: "Light or dark"
      detail: ({ auto: "As the background is", daylight: "Light by day, dark by night" })[root.info.adaptive] || ""
      ButtonGroup {
        options: [{ value: "auto", label: "Auto" }, { value: "light", label: "Light" }, { value: "dark", label: "Dark" }, { value: "daylight", label: "Day & Night" }]
        value: root.info.adaptive || "auto"
        onChanged: value => root.run(["nova-theme", "adaptive", value], { adaptive: value })
      }
    }
    ListRow {
      visible: (root.info.accent || "") !== ""
      label: "Accent"
      detail: swatches.named
      Swatches {
        id: swatches
        own: (root.info.themes || []).find(theme => theme.name === root.info.theme)?.accent || Commons.Color.accent
        value: root.info.accent || "theme"
        onPicked: value => root.run(["nova-theme", "accent", value], { accent: value })
      }
    }
  }

  BackgroundTiles {
    width: root.width
    info: root.info
    run: root.run
  }

  Section {
    title: "TEXT"
    ListRow {
      label: "Font"
      Dropdown {
        options: root.info.fonts || []
        value: root.info.font || ""
        onChanged: value => root.run(["nova-font-set", value], { font: value })
      }
    }
    ListRow {
      label: "Text size"
      detail: textSize.knobAt + " px"
      LevelSlider {
        id: textSize
        width: Style.space(220)
        from: 9
        to: 20
        wheelStep: 1
        whole: true
        notches: 12
        value: Number(root.info.textSize || 12)
        onLetGo: at => root.run(["nova-display-text-size", String(at)], { textSize: at })
      }
    }
  }

  Section {
    title: "WINDOWS"
    Toggle {
      width: parent.width
      label: "Gaps between windows"
      checked: root.info.windowGaps !== false
      onClicked: root.run(["nova-hyprland-toggle", "window-no-gaps", checked ? "on" : "off"], { windowGaps: !checked })
    }
    Toggle {
      width: parent.width
      label: "Window borders"
      detail: root.info.windowGaps === false ? "Hidden while there are no gaps" : ""
      checked: root.info.windowBorders !== false
      onClicked: root.run(["nova-hyprland-toggle", "window-no-borders", checked ? "on" : "off"], { windowBorders: !checked })
    }
    Toggle {
      width: parent.width
      visible: typeof root.info.reduceMotion === "boolean"
      label: "Reduce motion"
      detail: "Windows and panels appear at once"
      checked: root.info.reduceMotion === true
      onClicked: root.run(["nova-hyprland-toggle", "reduce-motion", checked ? "off" : "on"], { reduceMotion: !checked })
    }
  }
}
