import QtQuick
import Quickshell
import "plugins/image-picker/ImagePickerModel.js" as Model
import "Commons/ThemeThumbnails.js" as ThemeThumbnails

// The picture picker's list (plugins/image-picker/ImagePickerModel.js): what
// it reads, what each picture is called, what a filter keeps, the colours of
// a palette, and which thumbnails are nova-theme's own.
ShellRoot {
  function check(ok, what) {
    console.log((ok ? "ok   " : "FAIL ") + what)
  }

  function same(one, other) {
    return JSON.stringify(one) === JSON.stringify(other)
  }

  // A turn later: Quickshell takes Qt.quit() only once the shell is up.
  Component.onCompleted: Qt.callLater(run)

  function run() {
    check(same(["/w/lake_at_dawn.png", "/w/tokyo-night+folds.jpg", "/w/CAPS--and__more.JPG", "/w/3d-art_x.png", "/w/.hidden", "", null].map(Model.captionOf),
      ["Lake At Dawn", "Tokyo Night · Folds", "CAPS And More", "3d Art X", "", "", ""]), "captions")

    const images = Model.parse(["/w/mountain-lake.png", "/w/city.jpg\t/t/city.jpg", "", "\t/t/orphan.jpg", "/x/mountain-lake.png",
      "/w/lake_at_dawn.png\t", "/f/a.jpg\t/f/a.jpg\tTrips", "/w/city.jpg"].join("\n"))
    check(same(images.map(i => [i.path, i.thumbnail, i.folder]), [["/w/mountain-lake.png", "/w/mountain-lake.png", ""], ["/w/city.jpg", "/t/city.jpg", ""],
      ["/x/mountain-lake.png", "/x/mountain-lake.png", ""], ["/w/lake_at_dawn.png", "", ""], ["/f/a.jpg", "/f/a.jpg", "Trips"]]),
      "rows: a picture once, with its thumbnail and its folder; those with no path left out")
    check(Model.parse("").length === 0 && Model.parse(undefined).length === 0, "no rows, no pictures")
    check(same(Model.merge(images, Model.parse("/w/city.jpg\n/f/b.jpg")).map(i => i.path).slice(4), ["/f/a.jpg", "/f/b.jpg"]),
      "pictures added to the list, but for those in it")

    check(same(["", "lake", "LAKE AT", "e_a", "trips", "zzz"].map(filter => Model.positions(images, filter)),
      [[0, 1, 2, 3, 4], [0, -1, 1, 2, -1], [-1, -1, -1, 0, -1], [-1, -1, -1, 0, -1], [-1, -1, -1, -1, 0], [-1, -1, -1, -1, -1]]),
      "a filter keeps what it finds in a name, a caption or a folder's name")
    check(same(["/x/mountain-lake.png", "/none.png", null].map(path => Model.indexOf(images, path)), [2, 0, 0]), "a picture's place, the first's for one not there")
    check(Model.areBackgrounds(images) && !Model.areBackgrounds(Model.parse("/s/nova/theme-previews/nord.svg")), "themes are told from backgrounds")

    const palette = "# Taken from a picture\nmode = \"dark\"\nbackground = \"#101010\" # the ground\nforeground = \"#eeeeee\"\naccent = \"#aa00aa\"\nbright_red = \"#ff0000\"\n"
    check(same(Model.swatch(palette), { ground: "#101010", ink: "#eeeeee", hues: ["#aa00aa"] }) && Model.swatch("") === null,
      "a palette's colours, and none of none")
    const adaptive = "adaptive = \"auto\"\nmode = \"light\"\n"
    check(same([[adaptive, ""], [adaptive, "dark\n"], [adaptive, "daylight\n"], [palette, "dark\n"]].map(([toml, chosen]) => Model.adaptiveMode(toml, chosen)),
      ["auto", "dark", "light", ""]), "how the adaptive theme reads its picture: as chosen, and by day as the theme is now")

    // Shown as it is only when it is nova-theme's own thumbnail, by its
    // exact path in the state folder; any other path a request names, from
    // a copy.
    const state = "/home/ann/.local/state"
    const own = state + "/nova/thumbnails/0123456789abcdef.jpg"
    check(Model.isThemeThumbnail(own, state) && Model.isThemeThumbnail("/s/nova/thumbnails/fedcba9876543210.jpg", "/s"),
      "nova-theme's own thumbnail is shown as it is")
    check(same([state + "/nova/thumbnails/0123456789abcdef.tile.jpg", state + "/nova/thumbnails/0123456789ABCDEF.jpg",
      state + "/nova/thumbnails/0123456789abcde.jpg", state + "/nova/thumbnails/0123456789abcdef.png",
      state + "/nova/thumbnails/../thumbnails/0123456789abcdef.jpg", state + "/nova/thumbnails/x/0123456789abcdef.jpg",
      state + "/nova/thumbnails/0123456789abcdef.jpg/", "/home/ann/Downloads/nova/thumbnails/0123456789abcdef.jpg",
      state + "/nova/theme-previews/0123456789abcdef.jpg", "", null].map(p => Model.isThemeThumbnail(p, state))
      .concat([Model.isThemeThumbnail(own, ""), Model.isThemeThumbnail("nova/thumbnails/0123456789abcdef.jpg", ""),
        Model.isThemeThumbnail(own, "/home/ann/.local")]), [false, false, false, false, false, false, false, false, false, false, false, false, false, false]),
      "any other path, or one with no state folder known, is shown from a copy")
    // A background's tile (Settings, Commons/Backgrounds.qml) by the same
    // rule, its own name.
    const tile = state + "/nova/thumbnails/0123456789abcdef.tile.jpg"
    check(ThemeThumbnails.isTile(tile, state) && !ThemeThumbnails.isThumbnail(tile, state) && !ThemeThumbnails.isTile(own, state),
      "a tile is nova-theme's by its own name, and is no thumbnail")
    check(same([state + "/nova/thumbnails/0123456789abcdef.tile.tile.jpg", state + "/nova/thumbnails/0123456789ABCDEF.tile.jpg",
      state + "/nova/thumbnails/0123456789abcde.tile.jpg", state + "/nova/thumbnails/../thumbnails/0123456789abcdef.tile.jpg",
      state + "/nova/thumbnails/0123456789abcdef.tile.jpg/", "/home/ann/tile.png", "/tmp/nova/thumbnails/0123456789abcdef.tile.jpg",
      ""].map(p => ThemeThumbnails.isTile(p, state)).concat([ThemeThumbnails.isTile(tile, ""), ThemeThumbnails.isTile(tile, "relative")]),
      [false, false, false, false, false, false, false, false, false, false]), "and no other path is a tile")

    // Those that came with Nova's wallpapers, in its own folder alone.
    const share = "/usr/share/nova", small = share + "/wallpapers/small/catppuccin-latte+reeds"
    check(same([small + ".jpg", small + ".tile.jpg"].map(p => [ThemeThumbnails.isThumbnail(p, state, share), ThemeThumbnails.isTile(p, state, share)]),
      [[true, false], [false, true]]), "the thumbnail and the tile of Nova's own wallpaper are shown as they are")
    check(![share + "/wallpapers/catppuccin.jpg", share + "/wallpapers/small/../catppuccin.jpg", share + "/wallpapers/small/a/b.jpg",
      "/tmp" + small + ".jpg", small + ".svg"].some(p => ThemeThumbnails.isThumbnail(p, state, share))
      && !ThemeThumbnails.isThumbnail("/wallpapers/small/a.jpg", state, "") && !ThemeThumbnails.isThumbnail(small + ".jpg", state), "and nothing else beside them")

    console.log("DONE")
    Qt.quit()
  }
}
