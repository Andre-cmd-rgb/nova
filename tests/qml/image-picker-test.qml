// platform: wayland
// scale: 1.6
// stub: bin/nova-theme record
// stub: bin/nova-file-picker file-picker
// warns: Module path contains invalid characters for a module name
import QtQuick
import Quickshell
import Quickshell.Io
import "lib"
import "plugins/image-picker" as Picker

// The picture picker (plugins/image-picker): a request with nothing to show,
// the previews read at the screen's own pixels, the answer, a folder added
// and removed, a picture for one screen, the colours one gives the adaptive
// theme, and the worst folders: thousands of pictures, one that hangs, one
// that answers once the picker is gone, a picture that is none.
ShellRoot {
  id: test

  readonly property string home: Quickshell.env("HOME")
  property var kept: []

  function check(ok, what) { console.log((ok ? "ok   " : "FAIL ") + what) }

  Waiter {
    id: waiter
    seconds: 10
  }

  Picker.ImagePicker {
    id: picker
    // The background's service, as the shell hands it on.
    shell: ({ serviceFor: id => id === "nova.background" ? { setOwn: (screen, path) => test.kept.push([screen.name, path]) } : null })
  }

  FileView {
    id: answer
    path: test.home + "/answer"
    printErrors: false
    blockAllReads: true
  }
  FileView {
    id: done
    path: test.home + "/done"
    printErrors: false
    blockAllReads: true
  }
  function isDone() {
    done.reload()
    return done.loaded
  }

  // sh -c <script>, then <then> with what it printed.
  Process {
    id: shell
    property var then: null
    function run(script, then) {
      shell.then = then
      command = ["sh", "-c", script]
      running = true
    }
    stdout: StdioCollector {}
    onExited: then(stdout.text.trim())
  }

  function images(item) {
    const own = item.sourceSize !== undefined && item.fillMode !== undefined ? [item] : []
    return Array.from(item.children).reduce((all, child) => all.concat(images(child)), own)
  }
  function open() { return Array.from(picker.data).find(part => part && part.contentItem !== undefined) }
  function items(item) { return Array.from(item.children).reduce((all, child) => all.concat(items(child)), [item]) }

  // The pictures, a folder of two that is added, one that will be, and an
  // adaptive theme, whose stub of nova-theme gives every picture a palette.
  Component.onCompleted: shell.run(`
    dot() { printf 'P6\\n1 1\\n255\\nabc' | tee "$@" >/dev/null; }
    png() { printf 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR42mP4/58BAAT/Af9jgNErAAAAAElFTkSuQmCC' | base64 -d | tee "$@" >/dev/null; }
    mkdir -p "$HOME/w" "$HOME/Trips/inside" "$HOME/Other" "$HOME/Empty" "$HOME/.config/nova/backgrounds" "$HOME/.local/state/nova/current/theme"
    png "$HOME/w/a.png" "$HOME/w/b.png" "$HOME/Trips/one.png" "$HOME/Trips/two.PNG" "$HOME/Trips/inside/no.png" "$HOME/Other/x.png" "$HOME/Other/y.png"
    echo words >"$HOME/Trips/notes.txt"
    ln -s "$HOME/Trips" "$HOME/.config/nova/backgrounds/Trips"
    echo 'adaptive = "auto"' >"$HOME/.local/state/nova/current/theme/colors.toml"
    echo light >"$HOME/.local/state/nova/adaptive"
    printf '#!/bin/sh\\necho "$*" >>"$HOME/theme-ran"\\necho "background = \\\\"#101010\\\\""; echo "accent = \\\\"#aa00aa\\\\""\\n' >"$HOME/../bin/nova-theme"
  `, nothing)

  readonly property string rows: home + "/w/a.png\n" + home + "/w/b.png"

  function start(startOn) {
    answer.path = ""
    shell.run("rm -f \"$HOME/answer\" \"$HOME/done\"", () => {
      answer.path = home + "/answer"
      picker.start("", rows, startOn, home + "/answer", home + "/done", false, false)
    })
  }

  function nothing() {
    picker.start("/nowhere", "\n\t/t/orphan.jpg\n", "", "", home + "/done", false, false)
    // The folder added is no answer to a request for a folder with nothing:
    // it is offered with the backgrounds.
    waiter.when(() => picker.opened && picker.images.length === 2, "a folder added is offered with nothing else to show", () => {
      picker.close()
      waiter.when(isDone, "a request dismissed gets its done file", () => {
        check(!picker.opened, "a request dismissed gets its done file")
        shell.run("rm \"$HOME/.config/nova/backgrounds/Trips\"", () => {
          picker.start("/nowhere", "\n\t/t/orphan.jpg\n", "", "", home + "/done", false, false)
          waiter.when(() => !picker.waiting && !picker.opened, "with nothing at all to show, the one asking is let go", () => {
            check(true, "with nothing at all to show, the one asking is let go")
            shell.run("ln -s \"$HOME/Trips\" \"$HOME/.config/nova/backgrounds/Trips\"", sharp)
          })
        })
      })
    })
  }

  function sharp() {
    start(home + "/w/b.png")
    waiter.when(() => picker.opened && picker.images.length === 4, "the rows and the folder's pictures", () => {
      check(picker.images.map(image => image.caption).join(" ") === "A B One Two" && picker.images[3].folder === "Trips",
        "the rows, then the added folder's own pictures, by name")
      check(picker.picture.path === home + "/w/b.png", "it starts on the picture in use")
      waiter.when(() => images(open().contentItem).some(image => image.status === Image.Ready && picker.ratio === 1.6), "a preview shown", () => {
        check(images(open().contentItem).every(image => image.sourceSize.width === Math.round(picker.expandedWidth * 1.6)),
          "previews are read at the screen's own pixels")
        waiter.when(() => picker.swatch !== null, "the colours the picture gives", () => {
          check(String(picker.swatch.hues) === "#aa00aa", "the colours the picture gives the adaptive theme")
          shell.run("tail -n 1 \"$HOME/theme-ran\"", ran => {
            check(ran === "palette " + home + "/w/b.png light", "asked for light, as the theme was told to be (" + ran + ")")
            choose()
          })
        })
      })
    })
  }

  function choose() {
    picker.step(1)
    check(picker.picture.caption === "One", "a step is the next picture")
    check(items(open().contentItem).filter(item => item.Accessible.focused).map(item => item.Accessible.name).join() === "One", "which a screen reader is told")
    picker.step(-3)
    check(picker.picture.caption === "A", "a long step stops at the end")
    picker.step(-1)
    check(picker.picture.caption === "Two", "a single one goes round it")
    picker.search("zzz")
    picker.accept()
    check(picker.picture === null && picker.opened, "nothing kept is nothing chosen")
    picker.search("b")
    check(picker.picture.caption === "B", "a filter chooses the first it keeps")
    picker.accept()
    waiter.when(() => isDone() && !picker.opened, "the answer", () => {
      answer.reload()
      check(answer.text() === home + "/w/b.png\n", "the choice is the answer")
      add("Other", added)
    })
  }

  // A folder asked for, which the file picker answers with <name>.
  function add(name, then) {
    start("")
    waiter.when(() => picker.opened && picker.images.length === 4, "open again", () => {
      picker.addFolder()
      check(open() && !open().visible, "the picker is out of the file picker's way")
      shell.run("echo \"$HOME/" + name + "\" >\"$HOME/picked\"; echo 0 >\"$HOME/pick-status\"", () =>
        waiter.when(() => !picker.away, "the folder answered", then))
    })
  }

  function added() {
    check(picker.images.length === 6 && picker.picture.path === home + "/Other/x.png", "a folder added shows, at its first picture")
    shell.run("readlink \"$HOME/.config/nova/backgrounds/Other\"", link => {
      check(link === home + "/Other", "it is a link, kept for the next time")
      picker.removeFolder("Other")
      waiter.when(() => picker.images.length === 4, "a folder removed", () =>
        shell.run("ls \"$HOME/.config/nova/backgrounds\"; ls \"$HOME/Other\"", left => {
          check(left === "Trips\nx.png\ny.png", "a folder removed is a link removed, its pictures left")
          picker.close()
          add("Empty", empty)
        }))
    })
  }

  function empty() {
    check(picker.images.length === 4 && picker.note === "No pictures in Empty", "a folder with no pictures is not added, and that is said")
    picker.scope = "this"
    picker.accept()
    waiter.when(isDone, "a picture for this screen", () => {
      answer.reload()
      check(kept.length === 1 && kept[0][0] === "HEADLESS-1" && kept[0][1] === home + "/w/a.png" && !answer.loaded,
        "a picture for this screen is the background's to keep, and no answer")
      thousands()
    })
  }

  // As nova-theme asks: its rows in a file, more than a command line takes.
  function thousands() {
    shell.run("rm \"$HOME/.config/nova/backgrounds/Trips\"; for n in $(seq 2000); do echo \"$HOME/w/$n.png\t$HOME/w/a.png\"; done >\"$HOME/rows\"", () => {
      picker.open(JSON.stringify({ rowsFile: home + "/rows", selectedImage: home + "/w/1000.png" }))
      check(picker.opened && picker.images.length === 2000, "2000 pictures, read from a file (" + picker.images.length + ")")
      const slices = () => items(open().contentItem).filter(item => item.near !== undefined)
      check(slices().length > 2 && slices().length < 60, "a slice for those near the middle alone (" + slices().length + ")")
      picker.step(2001)
      check(picker.picture.caption === "2000", "the last is one key away")
      waiter.when(() => slices().some(slice => slice.chosen && images(slice).some(image => image.status === Image.Ready)),
        "the last one's picture shows", () => {
        check(slices().length < 60, "and the slices are as few (" + slices().length + ")")
        picker.close()
        slow()
      })
    })
  }

  // Three folders, by name: one never listed, one in a second, one at once.
  function slow() {
    shell.run(`printf '#!/bin/sh\ncase "$*" in *Hangs*) exec sleep 60 ;; *Later*) sleep 1 ;; esac\nexec /usr/bin/find "$@"\n' >"$HOME/../bin/find"
      chmod +x "$HOME/../bin/find"
      for name in Hangs Later Trips; do mkdir -p "$HOME/$name"; ln -s "$HOME/$name" "$HOME/.config/nova/backgrounds/$name"; done
      cp "$HOME/w/a.png" "$HOME/Later/late.png"; echo words >"$HOME/w/words.png"`, () => {
      picker.start("", home + "/w/words.png", "", "", "")
      waiter.when(() => picker.images.some(image => image.folder === "Trips"), "a folder that hangs holds up no other", () => {
        check(true, "a folder that hangs holds up no other")
        picker.close()
        shell.run("sleep 2", () => {
          check(!picker.opened, "a folder listed once the picker is shut does not open it again")
          picker.start("", home + "/w/words.png", "", "", "")
          waiter.when(() => items(open().contentItem).some(item => item.visible && item.text === "words.png"), "a picture that cannot be read shows its name", () => {
            check(true, "a picture that cannot be read shows its name")
            console.log("DONE")
            Qt.quit()
          })
        })
      })
    })
  }
}
