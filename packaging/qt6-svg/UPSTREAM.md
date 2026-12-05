# Nova's Qt SVG patch, for Qt

Nova's patch to Qt SVG, written as it would be offered to Qt (Gerrit, `qt/qtsvg`, `dev` first and then picked back to the branches), not yet offered. Each section is the change's description. The patch itself is the file named, made against the tag `v6.12.1`; Qt SVG's `dev` branch reads files the same way (checked on 2026-12-04).

# untrusted-files.patch

## The bug

An SVG's `<image>` may name a file, and an `<?xml-stylesheet type="text/css" href="…"?>` a style sheet in one. `QSvgHandler` reads either as it parses the document, whatever its source:

1. `createImageNode()` (`src/svg/qsvghandler.cpp`) decodes a `data:` URL, and otherwise calls `QImageReader::imageFormat(filename)`, which opens the file and reads its first bytes, and then `QImage(filename)`, which reads it whole. Only an SVG named so is refused, and only when the source is not trusted (`QtSvg::AssumeTrustedSource` unset, the default).
2. `processingInstruction()` reads a style sheet's file with `QFile::readAll()`, trusted source or not.

So any SVG drawn as a picture, through `QSvgRenderer`, the `svg` image format plugin (`QImageReader`, a QML `Image`) or the `svg` icon engine (`QIcon`), keeps the thread that draws it waiting for as long as it likes: it names a FIFO, or a pipe of the reading process's own as `/proc/self/fd/N`, which needs no file of its own, and the read waits for a writer that never writes. It is also drawn with the reader's own files in it, a picture or a text file read as a style sheet. A desktop shell draws pictures of any source: an app's icon (a Flatpak's exported icon passes Flatpak's validator with such an `<image>`), a tray icon from the app's own folder, a thumbnail of a file in a folder. Drawn as an icon, through `QIcon`, it is the GUI thread that waits: the whole shell, its lock screen too, until the writer ends. No option turns the reading off: `QtSvg::Options` has `Tiny12FeaturesOnly`, `AssumeTrustedSource` and the animation switches, and `QSvgRenderer::setDefaultOptions()` and `QT_SVG_DEFAULT_OPTIONS` set those.

## The change

With a source that is not trusted, an `<image>` is drawn only from a `data:` URL: one that names a file is left out, with a warning, before anything opens it; a `data:` URL that holds no picture has the warning it had (`Could not create image from`). A style sheet in a file is not read, with a warning; one in the document (`<style>`) is used as before. A trusted source (`QtSvg::AssumeTrustedSource`) is read as before, and `QT_SVG_DEFAULT_OPTIONS=2` in a program's environment makes trusted each document it draws without options of its own: a program that wants the files read (an editor's preview of an SVG that links its pictures) sets either. A browser draws an SVG in an `<img>` the same way: it loads nothing the SVG names.

What the change does not reach: the picture's own file. One that is itself a FIFO, or a link to one or to `/proc/self/fd/N`, blocks whatever opens it, SVG or not (`QPixmap(path)`, `QIcon(path)`); a program that draws a picture another program names guards that itself.

## Test

Nova's `tests/qml/svg-files-test.qml`, run by Quickshell offscreen, with the SVGs in a scratch home and a child process of the shell's that never writes to its output, a pipe the shell reads (`/proc/self/fd/N` in the shell names it):

- an `<image>` naming a PPM file beside the SVG: on 6.12.1, drawn; patched, not (the test is skipped, saying what it needs, on a Qt SVG that draws it, as Arch's does, and fails under `NOVA_STRICT_TESTS`, as in CI);
- an `<image>` of a `data:` URL (a red PNG): drawn, as a file and as an icon; of one that holds no picture, or cannot be decoded: left out, with `Could not create image from`, on 6.12.1 and patched;
- an `<image>` naming `/proc/self/fd/N`, and a style sheet naming it: on 6.12.1, the image thread (a file) and the main thread (an icon) wait for the child to end; patched, each is drawn at once, without them.
