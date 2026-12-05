// platform: wayland
// stub: bin/wl-paste clipboard-watch
// stub: bin/nova-session-pgrep nova-session-pgrep
// warns: null/shell/plugins/clipboard/capture.sh
// warns: QWaylandTextInputv3
// warns: Module path contains invalid characters
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/clipboard" as Clipboard

// The clipboard's pictures: an image copied, kept in the clipboard's own
// store, and a picture file copied, each a picture of 2000 by 2000. A row
// and the pane beside the rows show each from a thumbnail for its room
// (Commons/Pictures.qml), never from the file itself, drawn no larger than
// the pixels it is shown at, so that a screenshot or a photo is not
// decoded whole in the shell.
ShellRoot {
  id: test

  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  Waiter {
    id: waiter
    seconds: 10
  }

  readonly property string home: Quickshell.env("HOME")
  readonly property string folder: "file://" + Quickshell.env("XDG_RUNTIME_DIR") + "/nova/pictures/"
  readonly property string file: home + "/.local/state/nova/clipboard-history.json"

  // The history before the shell starts: the image in the store on top, the
  // picture file under it.
  Process {
    running: true
    command: ["sh", "-c", 'mkdir -p "${1%/*}" "$2/store" && vips black "$2/store/1.png" 2000 2000 && cp "$2/store/1.png" "$2/photo.png"'
      + ' && printf "%s\\n" "$3" >"$1"', "sh", test.file, test.home,
      JSON.stringify([{ type: "image", path: test.home + "/store/1.png", mime: "image/png" }, { type: "text", text: "file://" + test.home + "/photo.png" }])]
    onExited: code => test.made(code)
  }

  Loader {
    id: holder
    active: false
    sourceComponent: Component {
      Clipboard.Clipboard {}
    }
  }

  // The screen's pixels to a point.
  property Item screenProbe: Item {
    readonly property real ratio: Screen.devicePixelRatio > 0 ? Screen.devicePixelRatio : 1
  }

  // Each Image the clipboard shows, with a source: a row's, the pane's.
  function shown() {
    const found = []
    function walk(object) {
      if (!object) return
      if (object.status !== undefined && object.sourceSize !== undefined && object.fillMode !== undefined) {
        if (object.visible && String(object.source) !== "") found.push(object)
        return
      }
      const inside = object.contentItem !== undefined && object.children === undefined ? [object.contentItem] : object.children || []
      for (let i = 0; i < inside.length; i++) walk(inside[i])
    }
    const owner = holder.item
    for (let i = 0; owner && i < owner.data.length; i++) walk(owner.data[i])
    return found
  }

  // A picture with no sourceSize, so that its size is the copy's own.
  property var probed: []
  property Item probeStage: Item {
    Repeater {
      id: probes
      model: test.probed
      Image { required property string modelData; source: modelData }
    }
  }

  function made(code) {
    check(code === 0, "an image in the clipboard's store, a picture file copied, each 2000 by 2000")
    holder.active = true
    waiter.when(() => holder.item !== null, "the clipboard is made", () => {
      holder.item.open()
      // Two rows' pictures and the pane's, the image's.
      looked("the image copied", () => {
        holder.item.cursor = 1
        looked("the picture file copied", end)
      })
    })
  }

  // Every picture shown, three, loaded: each from a thumbnail no larger
  // than the pixels it is shown at.
  function looked(what, then) {
    waiter.when(() => shown().length === 3 && shown().every(image => image.status === Image.Ready), what + ": the rows' pictures and the pane's are shown", () => {
      const images = shown()
      check(images.every(image => String(image.source).startsWith(folder)), what + ": every picture is shown from a thumbnail, none from the file itself ("
        + images.map(image => String(image.source).replace(folder, "<pictures>/")).join(" ") + ")")
      probed = images.map(image => String(image.source))
      waiter.when(() => probes.count === 3 && [0, 1, 2].every(i => probes.itemAt(i).status === Image.Ready), what + ": the thumbnails load", () => {
        const sizes = images.map((image, i) => ({
          room: Math.ceil(Math.max(image.width, image.height) * screenProbe.ratio),
          width: probes.itemAt(i).implicitWidth, height: probes.itemAt(i).implicitHeight
        }))
        check(sizes.every(size => size.width <= size.room && size.height <= size.room && size.width > 0),
          what + ": each is drawn no larger than the pixels it is shown at (" + sizes.map(size => size.width + "x" + size.height + " for " + size.room).join(", ") + ")")
        probed = []
        then()
      })
    })
  }

  function end() {
    holder.item.close()
    console.log("DONE")
    Qt.quit()
  }
}
