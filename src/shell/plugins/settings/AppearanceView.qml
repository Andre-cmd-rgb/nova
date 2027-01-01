import QtQuick
import qs.Commons
import qs.Ui

// Settings' Appearance: the theme and the background, the text, and the
// windows.
Column {
  id: root

  property var info: ({})
  property var run: null

  spacing: Style.space(22)

  ThemeView {
    width: root.width
    appearance: root.info
    onCommand: (argv, changes) => root.run(argv, changes)
    onFailed: message => { pictures.failure = message }
  }

  Section {
    title: "TEXT"
    Line {
      label: "Font"
      Dropdown {
        options: root.info.fonts || []
        value: root.info.font || ""
        onChanged: value => root.run(["nova-font-set", value], { font: value })
      }
    }
    Line {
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
  }
}
