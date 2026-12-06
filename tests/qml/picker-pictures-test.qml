// platform: wayland
// stub: bin/gdbus record
// stub: bin/gio record
// warns: PeerClosedError
// warns: inotify_add_watch
// warns: QWaylandTextInputv3
// warns: Module path contains invalid characters
// warns: Trying to disable
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/image-picker" as ImagePicker
import "plugins/preview" as Preview

// The pictures the shell shows of files a person looks through, which may
// be anything a download made: the file picker's thumbnails, the image
// picker's slices and Quick Look's picture. Each is shown from a copy
// (Commons/Pictures.qml) and never opened by Qt where it is: an SVG whose
// pictures name the shell's own pipes (/proc/self/fd/<n>), a pipe named as
// a picture and an SVG that says it is a PNG are shown as copies drawn as
// PNGs, or not at all, and a picture asked for afterwards still loads, as
// does the quit. Qt's picture loading is one thread: an open that waits on
// a pipe stops every picture the shell loads after it, and the quit. The
// image picker shows nova-theme's own thumbnails, in its state folder, as
// they are, with no copy to wait for, and a file by the same name anywhere
// else from a copy.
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
  readonly property string downloads: home + "/Downloads"
  readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || home + "/.local/state"
  readonly property string themeThumbnail: stateHome + "/nova/thumbnails/0123456789abcdef.jpg"
  readonly property string folder: "file://" + Quickshell.env("XDG_RUNTIME_DIR") + "/nova/pictures/"
  readonly property string socket: Quickshell.env("XDG_RUNTIME_DIR") + "/nova/file-picker.sock"

  // A folder of downloads: an SVG whose pictures are the shell's open
  // files, from its pipes to its sockets; the same SVG named as a PNG; a
  // photo of noise, 720 KB, bigger than a thumbnail is kept as it is; a
  // small picture; a pipe named as one. And a picture outside, the one
  // loaded last.
  Process {
    id: making
    running: true
    workingDirectory: test.home
    command: ["sh", "-c", [
      "mkdir -p Downloads",
      "cd Downloads",
      "{ printf '<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" width=\"16\" height=\"16\"><rect width=\"16\" height=\"16\" fill=\"red\"/>';"
        + " for i in $(seq 3 120); do printf '<image width=\"1\" height=\"1\" xlink:href=\"/proc/self/fd/%d\"/>' $i; done; printf '</svg>\\n'; } >logo.svg",
      "cp logo.svg drawn.png",
      "python3 -I -c 'import os, struct, sys, zlib\n"
        + "w, h = 600, 400\n"
        + "def chunk(kind, data): return struct.pack(\">I\", len(data)) + kind + data + struct.pack(\">I\", zlib.crc32(kind + data))\n"
        + "rows = b\"\".join(b\"\\0\" + os.urandom(w * 3) for _ in range(h))\n"
        + "sys.stdout.buffer.write(b\"\\x89PNG\\r\\n\\x1a\\n\" + chunk(b\"IHDR\", struct.pack(\">IIBBBBB\", w, h, 8, 2, 0, 0, 0)) + chunk(b\"IDAT\", zlib.compress(rows, 0)) + chunk(b\"IEND\", b\"\"))' >photo.png",
      "printf 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR42mP4/58BAAT/Af9jgNErAAAAAElFTkSuQmCC' | base64 -d >small.png",
      "mkfifo pipe.png",
      "cp small.png ../control.png",
      "mkdir -p \"$1/nova/thumbnails\" ../elsewhere/nova/thumbnails",
      "cp small.png \"$1/nova/thumbnails/0123456789abcdef.jpg\"",
      "cp small.png ../elsewhere/nova/thumbnails/0123456789abcdef.jpg"
    ].join("; "), "sh", test.stateHome]
    onExited: code => test.made(code)
  }

  // A long-running child with a pipe on its standard output, as the
  // clipboard's wl-paste --watch is in the shell: an SVG naming the shell's
  // descriptors names this pipe among them.
  Process {
    command: ["sleep", "60"]
    running: true
    stdout: StdioCollector {}
  }

  Loader {
    id: filePicker
    source: "file://" + Quickshell.env("TEST_PLUGINS") + "/file-picker/FilePicker.qml"
  }
  Socket {
    id: app
    path: test.socket
    parser: SplitParser { onRead: data => {} }
  }

  ImagePicker.ImagePicker { id: imagePicker }
  Preview.Preview { id: preview }

  Image {
    id: control
    asynchronous: true
  }

  // The Images in a window of <owner>'s, by walking its items.
  function images(window) {
    const found = []
    function walk(item) {
      if (!item) return
      if (item.status !== undefined && item.sourceSize !== undefined && item.fillMode !== undefined) found.push(item)
      for (let i = 0; i < item.children.length; i++) walk(item.children[i])
    }
    walk(window ? window.contentItem : null)
    return found
  }
  function windowOf(owner) {
    for (let i = 0; i < owner.data.length; i++)
      if (owner.data[i] && owner.data[i].contentItem !== undefined) return owner.data[i]
    return null
  }
  // Those showing a copy, loaded.
  function copies(list) {
    return list.filter(image => String(image.source).startsWith(test.folder) && image.status === Image.Ready)
  }
  // Any showing a file of the downloads as it is.
  function originals(list) {
    return list.filter(image => String(image.source).indexOf(test.downloads) >= 0)
  }

  function made(code) {
    check(code === 0, "a folder of downloads: an SVG naming the shell's files, a photo, a picture, a pipe")
    app.connected = true
    waiter.when(() => app.connected, "the file picker is reached", () => {
      app.write(JSON.stringify({ type: "pick", mode: "open", multiple: false, title: "", app: "Browser", accept: "", folder: test.downloads,
        name: "", select: "", files: [], filters: [], filter: 0, choices: [], places: [], hidden: false }) + "\n")
      app.flush()
      waiter.when(() => filePicker.item.window && filePicker.item.window.count() === 4, "the file picker lists the folder", filePicked)
    })
  }

  // logo.svg, drawn.png, photo.png and small.png have thumbnails; Qt's list
  // leaves the pipe out.
  function filePicked() {
    const window = filePicker.item.window
    waiter.when(() => copies(images(window)).length === 4, "the file picker's thumbnails are shown from copies", () => {
      check(true, "the file picker's four pictures, an SVG naming the shell's pipes and a photo among them, are shown from copies")
      check(originals(images(window)).length === 0, "  and none from the file itself")
      imagePicker.start("/nowhere", [test.downloads + "/logo.svg", test.downloads + "/photo.png", test.downloads + "/pipe.png"].join("\n"),
        "", "", "", false, false)
      waiter.when(() => copies(images(windowOf(imagePicker))).length === 2, "the image picker's slices are shown from copies", imagePicked)
    })
  }

  function imagePicked() {
    const list = images(windowOf(imagePicker))
    check(true, "the image picker's slices of the SVG and the photo are shown from copies")
    check(originals(list).length === 0, "  and the pipe's not at all, nor any file itself")
    imagePicker.close()
    // As `nova-theme bg pick` asks: each picture with its thumbnail.
    imagePicker.start("/nowhere", [test.downloads + "/photo.png\t" + test.themeThumbnail,
      test.downloads + "/small.png\t" + test.home + "/elsewhere/nova/thumbnails/0123456789abcdef.jpg"].join("\n"),
      "", "", "", false, false)
    const own = image => String(image.source) === "file://" + test.themeThumbnail && image.status === Image.Ready
    waiter.when(() => images(windowOf(imagePicker)).some(own) && copies(images(windowOf(imagePicker))).length === 1,
      "the image picker shows nova-theme's thumbnail as it is, and the other from a copy", themesPicked)
  }

  function themesPicked() {
    const list = images(windowOf(imagePicker))
    check(true, "the image picker shows nova-theme's own thumbnail as it is, with no copy")
    check(list.filter(image => String(image.source).indexOf("/elsewhere/") >= 0).length === 0 && originals(list).length === 0,
      "  and a file by the same name elsewhere from a copy, never as it is")
    imagePicker.close()
    // A pipe that says it is a PNG, and an SVG that does: what
    // nova-previewer looked at may be either by the time it is shown.
    preview.open(JSON.stringify({ uri: "file://" + downloads + "/pipe.png", path: downloads + "/pipe.png", name: "pipe.png",
      mime: "image/png", kind: "image", drawn: true, type: "", size: -1, sizeText: "", items: -1, icon: [], seq: 1 }))
    waiter.when(() => preview.converted && preview.thumbFailed, "Quick Look refuses a pipe", () => {
      check(String(preview.picture.source) === "" && preview.pictureSource === "",
        "Quick Look shows a pipe named as a picture as nothing, never opened")
      preview.open(JSON.stringify({ uri: "file://" + downloads + "/drawn.png", path: downloads + "/drawn.png", name: "drawn.png",
        mime: "image/png", kind: "image", drawn: true, type: "", size: -1, sizeText: "", items: -1, icon: [], seq: 2 }))
      waiter.when(() => preview.pictured, "Quick Look shows the SVG named as a PNG", () => {
        check(preview.pictureSource.startsWith(test.folder) && !preview.converted,
          "Quick Look shows an SVG named as a PNG from its copy, drawn as a PNG")
        control.source = "file://" + test.home + "/control.png"
        waiter.when(() => control.status === Image.Ready, "a picture loaded afterwards loads", () => {
          check(true, "a picture loaded after all of them still loads: none waits on a pipe")
          // A pipe opened would hold the quit, and the run would never end.
          console.log("DONE")
          Qt.quit()
        })
      })
    })
  }
}
