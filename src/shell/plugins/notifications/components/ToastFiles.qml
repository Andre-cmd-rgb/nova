import QtQuick
import Quickshell.Io
import "../NotificationLogic.js" as Notes

// The toasts' files, which files.sh keeps under `folder`: a file for each
// toast on screen, the history's, and the copies of their pictures; and
// under `commands`, what they run (Commands.qml). The jobs run one at a time
// in the order asked, so that a run of updates does not race and a removal
// asked after a write comes after it; a read takes its turn too, and sees
// the files as they were when it was asked for. A toast that leaves the
// screen while its one write still waits goes straight into the history in
// that write's place, one run of files.sh where a write and then a move
// were two: a flood of notifications trims thousands of toasts before
// their files are written (retire).
Item {
  id: files

  required property string script
  // $XDG_STATE_HOME/nova/notifications/, with its slash.
  required property string folder
  readonly property string history: folder + "history/"
  readonly property string images: folder + "images/"
  // $XDG_RUNTIME_DIR/nova/notifications/, with its slash; "" for none.
  property string commands: ""
  // The history's length.
  readonly property int keep: 10

  // The jobs waiting, each { args, reads, done }: done(said) after a write,
  // with what files.sh said of the copies it made (Notes.refusedCopies),
  // done(text) with what a read read. One array, added to and taken from in
  // place: a flood of notifications queues thousands, and a new array for
  // each would make each job cost as many as wait.
  property var waiting: []
  property bool busy: false

  // The toasts' writes waiting, by file name: { job, count }, the last of
  // them and how many there are.
  property var unwritten: ({})

  // The job, which a toast's write names (`name`) until it starts.
  function add(args, done, reads, name) {
    var job = { args: args, done: done || null, reads: !!reads, name: name || "" }
    waiting.push(job)
    pump()
    return job
  }

  function pump() {
    if (busy || waiting.length === 0) return
    var job = waiting.shift()
    var pending = job.name !== "" ? unwritten[job.name] : null
    if (pending && --pending.count === 0) delete unwritten[job.name]
    busy = true
    var worker = job.reads ? reader : writer
    worker.job = job
    worker.heard = false
    worker.command = ["bash", script].concat(job.args)
    worker.running = true
  }

  function finished() {
    busy = false
    pump()
  }

  // A job that could not start (an argument longer than the kernel takes)
  // is never heard to exit: it only stops running. It is over all the same,
  // having said and read nothing, so that the jobs after it run.
  function unstarted(worker) {
    if (worker.running || worker.heard) return
    worker.heard = true
    var job = worker.job
    console.warn("notifications: a file job could not start:", job.args[0])
    try {
      if (job.done) job.done("")
    } catch (e) {
      console.warn("notifications: what follows a file job failed:", e)
    }
    finished()
  }

  Process {
    id: writer
    property var job: null
    property bool heard: true
    stdout: StdioCollector {
      id: said
      waitForEnd: true
    }
    onRunningChanged: files.unstarted(writer)
    onExited: {
      heard = true
      try {
        if (job.done) job.done(said.text)
      } catch (e) {
        console.warn("notifications: what follows a file job failed:", e)
      }
      files.finished()
    }
  }

  // The next job waits for the read to end, whatever it read.
  Process {
    id: reader
    property var job: null
    property bool heard: true
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: reader.job.done(text)
    }
    onRunningChanged: files.unstarted(reader)
    onExited: {
      heard = true
      files.finished()
    }
  }

  // A row's pictures as files.sh copies them: from, to, and so on.
  function withCopies(args, copies) {
    return copies.reduce((all, copy) => all.concat([copy.from, copy.to]), args)
  }

  // A toast's file, written as it shows and as it changes, the copies of its
  // pictures made first, while the sender's are still there.
  function write(row, done) {
    var disk = Notes.forDisk(row, images)
    var name = Notes.fileName(row)
    var pending = unwritten[name] || (unwritten[name] = { job: null, count: 0 })
    pending.count++
    pending.job = add(withCopies(["show", folder, images, name, Notes.line(disk.entry)], disk.copies), done, false, name)
  }

  // A toast's file gone, with its copies.
  function drop(row) {
    add(["forget", folder, images, commands, Notes.stem(row)])
  }

  // A toast's file into the history, as it leaves the screen; written there
  // at once in place of its write, if that is its one write and has not
  // started: the same file, copies and history, in one run of files.sh.
  function retire(row) {
    var name = Notes.fileName(row)
    var pending = unwritten[name]
    if (pending && pending.count === 1) {
      delete unwritten[name]
      var job = pending.job
      // show <dir> <images> <name> <json> [<from> <to>]...
      job.args = ["record", history, images, commands, name, job.args[4], String(keep)].concat(job.args.slice(5))
      job.name = ""
      // What its copies came to was for a toast on screen.
      job.done = null
      return
    }
    add(["archive", folder, history, images, commands, name, String(keep)])
  }

  // Straight into the history, as a toast gone would be.
  function record(row, done) {
    var disk = Notes.forDisk(row, images)
    add(withCopies(["record", history, images, commands, Notes.fileName(row), Notes.line(disk.entry), String(keep)], disk.copies), done)
  }

  // A sender's file of commands, `name`, now toast `stem`'s own: it goes
  // with the toast's files. done() once it is moved.
  function claim(name, stem, done) {
    if (commands !== "") add(["claim", commands, name, stem], done)
  }

  // Toast `stem`'s commands gone, the rest of its files kept: what it says
  // now came with none (Commands.qml).
  function unclaim(stem) {
    if (commands !== "") add(["unclaim", commands, stem])
  }

  // The copies and the commands no file names, and those a restart cut short.
  function sweep() {
    add(["sweep", folder, history, images, commands])
  }

  function readToasts(done) {
    add(["read", folder], done, true)
  }

  function readHistory(done) {
    add(["read", history], done, true)
  }

  Process {
    id: makeFolders
  }

  function prepare(stateDir) {
    makeFolders.command = ["mkdir", "-p", stateDir, folder, history, images]
    makeFolders.running = true
  }
}
