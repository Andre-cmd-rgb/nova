#!/usr/bin/env bats

# tools/build-site: the site, built from a scratch copy of site/, docs/, src/,
# the palettes and the menu's entries, so that a test can break a doc without
# touching the repository's.
#
# These check the markup the site is built into. What the landing page's
# script makes of it (site/site.js: the wallpaper it opens on, one kept or
# clicked, the system turning light or dark) is tools/site-check's, in
# Chrome, by hand: CI has no Chrome.

load ../test_helper

setup() {
  command -v cmark-gfm >/dev/null || needs cmark-gfm
  setup_scratch
  mkdir -p "$SCRATCH/repo/tools" "$SCRATCH/repo/theme" "$SCRATCH/repo/data/defaults"
  cp -r "$REPO_ROOT/site" "$REPO_ROOT/docs" "$REPO_ROOT/src" "$SCRATCH/repo/"
  cp -r "$REPO_ROOT/theme/palettes" "$SCRATCH/repo/theme/"
  cp "$REPO_ROOT/data/defaults/menu.jsonc" "$SCRATCH/repo/data/defaults/"
  cp "$REPO_ROOT/tools/build-site" "$SCRATCH/repo/tools/"
  REPO=$SCRATCH/repo
  OUT=$SCRATCH/site
}

teardown() { teardown_scratch; }

build() { "$REPO/tools/build-site" --out "$OUT"; }

@test "the user docs become pages, linked to each other, with the maintainer docs on GitHub" {
  run build
  [ "$status" -eq 0 ]
  [ -f "$OUT/index.html" ]
  [ -f "$OUT/style.css" ]
  [ -f "$OUT/images/desktop.jpg" ]
  [ -f "$OUT/docs/index.html" ]
  [ -f "$OUT/docs/install/index.html" ]
  [ -f "$OUT/docs/power/index.html" ]
  [ ! -e "$OUT/docs/ARCHITECTURE" ]
  [ ! -e "$OUT/docs/releasing" ]
  grep -qF '<h2 id="a-see-through-bar">' "$OUT/docs/themes/index.html"
  grep -qF 'href="../themes/#a-see-through-bar"' "$OUT/docs/using/index.html"
  grep -qF 'href="install/"' "$OUT/docs/index.html"
  grep -qF 'href="https://github.com/Andre-cmd-rgb/nova/blob/main/docs/ARCHITECTURE.md"' "$OUT/docs/index.html"
  grep -qF 'href="https://github.com/Andre-cmd-rgb/nova/blob/main/src/shell/plugins/bar/README.md"' "$OUT/docs/using/index.html"
  grep -qF 'src="../../images/menu.jpg"' "$OUT/docs/using/index.html"
  [ -f "$OUT/images/menu.jpg" ]
  # The docs' list beside each page, the page itself marked.
  grep -qF '<a href="../install/" aria-current="page">Installing Nova</a>' "$OUT/docs/install/index.html"
  grep -qF '<a href="../patches/">Patches</a>' "$OUT/docs/install/index.html"
  # The landing page's header, its links made to work from a page below it.
  grep -qF '<a href="../../#tour">Tour</a>' "$OUT/docs/install/index.html"
  grep -qF '<a class="brand" href="../../"' "$OUT/docs/install/index.html"
}

@test "headings get GitHub's ids: lowercase, punctuation dropped, a repeat numbered" {
  printf '%s\n' '## Setup' '## Setup' '## What'"'"'s new: v2 (beta) — `nova` & co' '## Écran et réglages' '## Setup' >>"$REPO/docs/patches.md"
  run build
  [ "$status" -eq 0 ]
  grep -qF '<h2 id="setup">' "$OUT/docs/patches/index.html"
  grep -qF '<h2 id="setup-1">' "$OUT/docs/patches/index.html"
  grep -qF '<h2 id="setup-2">' "$OUT/docs/patches/index.html"
  grep -qF '<h2 id="whats-new-v2-beta--nova--co">' "$OUT/docs/patches/index.html"
  grep -qF '<h2 id="écran-et-réglages">' "$OUT/docs/patches/index.html"
}

@test "a link to an #anchor the page does not have fails the build, and leaves the site as it was" {
  build
  sed -i 's/themes\.md#a-see-through-bar/themes.md#a-see-through/' "$REPO/docs/using.md"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"docs/using.md: ../themes/#a-see-through: docs/themes.md has no heading or id a-see-through"* ]]
  grep -qF 'href="../themes/#a-see-through-bar"' "$OUT/docs/using/index.html"
}

@test "a link to a heading of its own page that is not there fails" {
  sed -i 's/(#night-light)/(#night-lite)/' "$REPO/docs/using.md"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"docs/using.md: #night-lite: docs/using.md has no heading or id night-lite"* ]]
}

@test "a link to a doc or a file the repository does not have fails" {
  sed -i 's/(apps\.md)/(appz.md)/' "$REPO/docs/updates.md"
  sed -i 's,plugins/bar/README\.md,plugins/nothing/README.md,' "$REPO/docs/using.md"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"docs/updates.md links docs/appz.md, which the repository does not have"* ]]
  [[ $output == *"docs/using.md links src/shell/plugins/nothing/README.md, which the repository does not have"* ]]
  [ ! -e "$OUT" ]
}

@test "a picture docs/images does not have fails" {
  sed -i 's,images/menu\.jpg,images/nothing.jpg,' "$REPO/docs/using.md"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"docs/using.md shows images/nothing.jpg, which docs/images does not have"* ]]
}

@test "the landing page's links are checked too" {
  sed -i 's,href="docs/install/",href="docs/instal/",' "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/index.html: docs/instal/ is no page or picture of the site"* ]]
}

@test "a doc in neither list fails, so a new one is not left out unnoticed" {
  printf '# Something new\n' >"$REPO/docs/new.md"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"docs/new.md is in neither list"* ]]
}

@test "an earlier build is replaced, a folder holding anything else is not" {
  build
  build
  [ -f "$OUT/.nova-site" ]
  rm -rf "$OUT"
  mkdir -p "$OUT"
  touch "$OUT/notes.txt"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"holds files no build made"* ]]
  [ -f "$OUT/notes.txt" ]
  # Not even one that looks like a build, without the mark one leaves.
  rm "$OUT/notes.txt"
  mkdir "$OUT/docs"
  run build
  [ "$status" -eq 1 ]
  [ -d "$OUT/docs" ]
  # Nor a link to a folder, written with a / at its end.
  rm -rf "$OUT"
  mkdir -p "$SCRATCH/elsewhere"
  touch "$SCRATCH/elsewhere/keep"
  ln -s "$SCRATCH/elsewhere" "$OUT"
  run "$REPO/tools/build-site" --out "$OUT/"
  [ "$status" -eq 1 ]
  [ -f "$SCRATCH/elsewhere/keep" ]
}

@test "every palette is a theme of the site, in Settings' order, on every page's picker" {
  run build
  [ "$status" -eq 0 ]
  palettes=$(find "$REPO/theme/palettes" -mindepth 1 -maxdepth 1 -type d | wc -l)
  [ "$(grep -c '^\[data-theme="' "$OUT/themes.css")" -eq $((palettes - 1)) ] # adaptive is :root's
  grep -qE '^:root,\[data-theme="adaptive"\]\{color-scheme:dark;--bg:#[0-9a-f]{6};' "$OUT/themes.css"
  grep -qF '@media (prefers-color-scheme: light){:root,[data-theme="adaptive"]{color-scheme:light;' "$OUT/themes.css"
  [ "$(grep -o 'role="radio" aria-checked="false" data-theme="[a-z-]*"' "$OUT/docs/power/index.html" | wc -l)" -eq "$palettes" ]
  order=$(grep -o 'data-theme="[a-z-]*"><span class="swatch"' "$OUT/docs/index.html" | sed 's/data-theme="\([a-z-]*\)".*/\1/' | head -3 | tr '\n' ' ')
  [ "$order" = "adaptive catppuccin catppuccin-latte " ]
  # A new palette is a new theme.
  cp -r "$REPO/theme/palettes/nord" "$REPO/theme/palettes/test-theme"
  run build
  [ "$status" -eq 0 ]
  grep -qF '[data-theme="test-theme"]{' "$OUT/themes.css"
  grep -qF 'data-theme="test-theme"><span class="swatch"' "$OUT/docs/install/index.html"
  grep -qF '>Test Theme</button>' "$OUT/index.html"
}

@test "the adaptive theme's swatch shows the colors it would wear now: the wallpaper picked's, or the one the page opens on" {
  run build
  [ "$status" -eq 0 ]
  # The swatch takes them from the page...
  grep -qF 'data-theme="adaptive"><span class="swatch" style="--swatch-bg:var(--adaptive-bg);--swatch-accent:var(--adaptive-accent)"' "$OUT/docs/index.html"
  # ...which sets them on :root alone, never on a [data-theme] the picker's
  # own adaptive button would match and so set anew: the wallpaper's the
  # page opens on, on a dark system and on a light one, and each wallpaper's
  # while it is picked.
  selectors=$(grep -o '[^{}]*{[^{}]*--adaptive-bg' "$OUT/themes.css" | sed 's/{.*//')
  bad=$(grep -vxE ':root(\[data-wallpaper="[a-z0-9+-]+"\])?' <<<"$selectors" || true)
  [ -z "$bad" ] || { echo "$bad"; return 1; }
  walls=$(grep -c '^[a-z]' "$REPO/site/wallpapers/list")
  [ "$(grep -c '^:root$' <<<"$selectors")" -eq 2 ]
  [ "$(grep -c 'data-wallpaper' <<<"$selectors")" -eq "$walls" ]
  # On a light system, the palette of the wallpaper it opens on there, the
  # same as once it is picked.
  light=$(grep -o '^@media (prefers-color-scheme: light){:root,\[data-theme="adaptive"\]{color-scheme:light;--bg:#[0-9a-f]\{6\}' "$OUT/themes.css" | sed 's/.*--bg://')
  [ -n "$light" ]
  grep -q "^@media (prefers-color-scheme: light){:root,\[data-theme=\"adaptive\"\]{[^}]*}:root{[^}]*--adaptive-bg:$light;[^}]*}}$" "$OUT/themes.css"
  grep -q "^:root\[data-wallpaper=\"[a-z0-9+-]*\"\]{[^}]*--adaptive-bg:$light;" "$OUT/themes.css"
}

@test "a faint color is blended until it reads, and a theme whose text cannot read fails" {
  run build
  [ "$status" -eq 0 ]
  # Nord's muted (#616e88) reads at 3:1 on its background: the site's is lighter.
  grep -q '\[data-theme="nord"\]{[^}]*--muted:#[0-9a-f]\{6\};' "$OUT/themes.css"
  fails grep -q '\[data-theme="nord"\]{[^}]*--muted:#616e88;' "$OUT/themes.css"
  sed -i 's/^foreground = .*/foreground = "#3b4252"/' "$REPO/theme/palettes/nord/colors.toml"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"theme nord: the text reads at"* ]]
}

@test "the menu's own code is what the landing page's Super+Space runs, and a function it lacks fails" {
  run build
  [ "$status" -eq 0 ]
  grep -qF 'const NovaMenu = (() => {' "$OUT/menu-model.js"
  grep -q '^function searchRows(' "$OUT/menu-model.js"
  grep -q '^function expression(' "$OUT/menu-model.js"
  grep -qF '\"settings.wifi\": {' "$OUT/menu-model.js" # menu.jsonc, as a string
  sed -i 's/^function searchRows(/function findRows(/' "$REPO/src/shell/plugins/menu/MenuModel.js"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"MenuModel.js has no function searchRows, which the site's Super+Space runs"* ]]
}

@test "a page gets its headings beside it, the pages before and after, and its part of the search" {
  run build
  [ "$status" -eq 0 ]
  grep -qF '<a class="level-2" href="#a-see-through-bar">A see-through bar</a>' "$OUT/docs/themes/index.html"
  grep -qF 'rel="prev"><span>Previous</span>The App Center</a>' "$OUT/docs/themes/index.html"
  grep -qF 'rel="next"><span>Next</span>Hardware support</a>' "$OUT/docs/themes/index.html"
  grep -qF '{"u":"docs/themes/#a-see-through-bar","p":"Themes and backgrounds","h":"A see-through bar",' "$OUT/docs/search-index.json"
  grep -qF '{"u":"docs/install/","p":"Installing Nova","h":"Installing Nova",' "$OUT/docs/search-index.json"
}

@test "a picture gets its size, and one without fails" {
  run build
  [ "$status" -eq 0 ]
  grep -qF 'src="../../images/menu.jpg"' "$OUT/docs/using/index.html"
  grep -q '<img [^>]*src="../../images/menu.jpg"[^>]* width="720" height="450"' "$OUT/docs/using/index.html"
  grep -qF '<img loading="lazy" width="1913" height="1200" src="../../images/themes.jpg"' "$OUT/docs/themes/index.html"
  sed -i 's,src="images/looks/adaptive/appearance.webp" width="1920" height="1200",src="images/looks/adaptive/appearance.webp" width="1920",' "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/index.html: a picture without its width and height"* ]]
}

@test "every wallpaper of the list is on the landing page with its palette and copies, and a file of none fails" {
  run build
  [ "$status" -eq 0 ]
  walls=$(grep -c '^[a-z]' "$REPO/site/wallpapers/list")
  [ "$walls" -ge 6 ]
  [ "$(grep -c '^:root\[data-theme="adaptive"\]\[data-wallpaper="' "$OUT/themes.css")" -eq "$walls" ]
  [ "$(grep -c '^:root\[data-wallpaper="[a-z0-9+-]*"\]{--wall-bg:#[0-9a-f]\{6\};--wall-fg:#[0-9a-f]\{6\};' "$OUT/themes.css")" -eq "$walls" ]
  # A link to each one's copy, in the list's order, with the ten colors
  # `nova theme palette` gave for it; and the wallpaper itself in each one's
  # block of themes.css, under the pictures of Nova. A design's + is %2B in
  # an address.
  links=$(grep -o '<a class="wall" href="wallpapers/[^"]*\.webp" data-wallpaper="[^"]*"' "$OUT/index.html")
  [ "$(sed 's/.*data-wallpaper="//; s/"$//' <<<"$links" | tr '\n' ' ')" = "$(grep -o '^[a-z][^|]*' "$REPO/site/wallpapers/list" | tr '\n' ' ')" ]
  [ "$(head -1 <<<"$links")" = '<a class="wall" href="wallpapers/adaptive.webp" data-wallpaper="adaptive"' ]
  plus=$(grep -o '^[a-z][^|]*+[^|]*' "$REPO/site/wallpapers/list" | head -1)
  [ -n "$plus" ]
  grep -qF "<a class=\"wall\" href=\"wallpapers/${plus/+/%2B}.webp\" data-wallpaper=\"$plus\"" <<<"$links"
  grep -qF "<img src=\"wallpapers/thumbs/${plus/+/%2B}.webp\" width=\"360\" height=\"225\" loading=\"lazy\" alt=\"Nova's " "$OUT/index.html"
  [ -s "$OUT/wallpapers/$plus.webp" ]
  [ -s "$OUT/wallpapers/thumbs/$plus.webp" ]
  [ "$(grep -c '^:root\[data-wallpaper="[^"]*"\]{[^}]*--wall-picture:url("wallpapers/[^"]*\.webp");' "$OUT/themes.css")" -eq "$walls" ]
  grep -qF ";--wall-picture:url(\"wallpapers/${plus/+/%2B}.webp\");" "$OUT/themes.css"
  grep -q '^:root,\[data-theme="adaptive"\]{[^}]*}:root{--wall-bg:[^}]*--wall-picture:url("wallpapers/adaptive.webp");' "$OUT/themes.css"
  [ "$(grep -o 'data-palette="\(#[0-9a-f]\{6\} \)\{9\}#[0-9a-f]\{6\}"' "$OUT/index.html" | wc -l)" -eq "$walls" ]
  grep -qF "data-palette=\"$(sed -n 's/^background = "\(#[0-9a-f]*\)".*/\1/p' "$REPO/site/wallpapers/$plus.colors.toml") " "$OUT/index.html"
  # The copies served are the WebP ones the page shows, the wallpaper and
  # its row's, and nothing else: no photo's credits either.
  [ "$(find "$OUT/wallpapers" -type f | wc -l)" -eq $((walls * 2)) ]
  [ ! -e "$OUT/credits" ]
  # A copy the list's wallpaper lacks fails, and so does its palette.
  rm "$REPO/site/wallpapers/thumbs/$plus.webp"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/wallpapers/thumbs/$plus.webp is missing for wallpaper $plus"* ]]
  cp "$REPO_ROOT/site/wallpapers/thumbs/$plus.webp" "$REPO/site/wallpapers/thumbs/"
  mv "$REPO/site/wallpapers/$plus.colors.toml" "$SCRATCH/palette"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/wallpapers/$plus.colors.toml is missing: run tools/site-palettes"* ]]
  mv "$SCRATCH/palette" "$REPO/site/wallpapers/$plus.colors.toml"
  # So does a file of a wallpaper the list does not name: an old photo's,
  # left behind.
  cp "$REPO/site/wallpapers/$plus.webp" "$REPO/site/wallpapers/peaks.webp"
  touch "$REPO/site/wallpapers/peaks.jpg" "$REPO/site/wallpapers/thumbs/peaks.jpg" "$REPO/site/wallpapers/CREDITS.md"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/wallpapers/peaks.webp is of no wallpaper site/wallpapers/list names"* ]]
  [[ $output == *"site/wallpapers/peaks.jpg is of no wallpaper site/wallpapers/list names"* ]]
  [[ $output == *"site/wallpapers/thumbs/peaks.jpg is of no wallpaper site/wallpapers/list names"* ]]
  [[ $output == *"site/wallpapers/CREDITS.md is of no wallpaper site/wallpapers/list names"* ]]
}

@test "the page opens on the first wallpaper Nova shows dark on a dark system, and on the first it shows light on a light one" {
  run build
  [ "$status" -eq 0 ]
  # Of the list, the first wallpaper whose palette is dark, and the first
  # whose palette is light: each one's palette, the one Nova picks for it, is
  # the page's there, and stays the page's once it is picked.
  dark_open='' light_open=''
  while IFS='|' read -r name _; do
    mode=$(sed -n 's/^mode = "\(.*\)"$/\1/p' "$REPO/site/wallpapers/$name.colors.toml")
    [[ $mode != dark || -n $dark_open ]] || dark_open=$name
    [[ $mode != light || -n $light_open ]] || light_open=$name
  done < <(grep '^[a-z]' "$REPO/site/wallpapers/list")
  [ "$dark_open" = adaptive ]
  [ "$light_open" = catppuccin-latte ]
  second=$(grep '^[a-z]' "$REPO/site/wallpapers/list" | sed -n '2s/|.*//p')
  dark=$(sed -n 's/^background = "\(#[0-9a-f]*\)".*/\1/p' "$REPO/site/wallpapers/$dark_open.colors.toml")
  light=$(sed -n 's/^background = "\(#[0-9a-f]*\)".*/\1/p' "$REPO/site/wallpapers/$light_open.colors.toml")
  grep -qF ":root,[data-theme=\"adaptive\"]{color-scheme:dark;--bg:$dark;" "$OUT/themes.css"
  grep -qF ":root[data-theme=\"adaptive\"][data-wallpaper=\"$dark_open\"]{color-scheme:dark;--bg:$dark;" "$OUT/themes.css"
  grep -qF "@media (prefers-color-scheme: light){:root,[data-theme=\"adaptive\"]{color-scheme:light;--bg:$light;" "$OUT/themes.css"
  grep -qF ":root[data-theme=\"adaptive\"][data-wallpaper=\"$light_open\"]{color-scheme:light;--bg:$light;" "$OUT/themes.css"
  # The wallpaper itself under the page's top, the one a light system sees
  # without a script too, fetched early.
  grep -qF '@media (prefers-color-scheme: light){:root,[data-theme="adaptive"]{' "$OUT/themes.css"
  grep -q "^@media (prefers-color-scheme: light){[^}]*}:root{--wall-bg:$light;[^}]*--wall-picture:url(\"wallpapers/$light_open.webp\");" "$OUT/themes.css"
  grep -qF "<source media=\"(prefers-color-scheme: light)\" srcset=\"wallpapers/$light_open.webp\"><img src=\"wallpapers/$dark_open.webp\"" "$OUT/index.html"
  grep -qF "<link rel=\"preload\" href=\"wallpapers/$light_open.webp\" as=\"image\" type=\"image/webp\" fetchpriority=\"high\" media=\"(prefers-color-scheme: light)\">" "$OUT/index.html"
  # The palette under it, and its name.
  grep -qF "<ol class=\"palette for-light\" aria-label=\"Its colors\">" "$OUT/index.html"
  grep -qF "<li style=\"--c:$light\"><i></i><span>Background</span><code>$light</code></li>" "$OUT/index.html"
  grep -qF '<b class="wall-said for-dark">Adaptive</b><b class="wall-said for-light">Catppuccin Latte</b>' "$OUT/index.html"
  # The color drawn around the page before its script runs, on every page.
  for page in index.html docs/install/index.html; do
    grep -qF "<meta name=\"theme-color\" content=\"$dark\" media=\"(prefers-color-scheme: dark)\">" "$OUT/$page"
    grep -qF "<meta name=\"theme-color\" content=\"$light\" media=\"(prefers-color-scheme: light)\">" "$OUT/$page"
  done
  # What site/index.html names by hand where it opens follows the list: a
  # wallpaper there that is not the one, or a color not its own, fails.
  cp "$REPO/site/index.html" "$SCRATCH/index.html"
  sed -i "s,<link rel=\"preload\" href=\"wallpapers/$dark_open.webp\",<link rel=\"preload\" href=\"wallpapers/$second.webp\"," "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/index.html does not open on $dark_open on a dark system and on $light_open on a light one"*"it lacks <link rel=\"preload\" href=\"wallpapers/$dark_open.webp\""* ]]
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  sed -i 's,<meta name="theme-color" content="#[0-9a-f]*" media="(prefers-color-scheme: light)">,<meta name="theme-color" content="#1b1820" media="(prefers-color-scheme: light)">,' "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"it lacks <meta name=\"theme-color\" content=\"$light\" media=\"(prefers-color-scheme: light)\">"* ]]
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  sed -i "s,<b class=\"wall-said for-light\">Catppuccin Latte</b>,<b class=\"wall-said for-light\">Another</b>," "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"it lacks <b class=\"wall-said for-light\">Catppuccin Latte</b>"* ]]
  # Every picture of Nova opens in their looks, and says it is over the dark
  # system's, in the list's words.
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  sed -i "s,<img src=\"images/looks/$dark_open/calendar.webp\",<img src=\"images/looks/$second/calendar.webp\"," "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"<img src=\"images/looks/$second/calendar.webp\""*'is not in their looks, or does not say so'* ]]
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  IFS='|' read -r _ _ shows < <(grep -m 1 "^$dark_open|" "$REPO/site/wallpapers/list")
  grep -qF "the tasks beside it, on Nova's desktop in the adaptive theme, over $shows, with the bar along the top\"" "$REPO/site/index.html"
  sed -i "s/the tasks beside it, on Nova's desktop in the adaptive theme, over $shows/the tasks beside it, on Nova's desktop in the adaptive theme, over a photo of a lake/" "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"<img src=\"images/looks/$dark_open/calendar.webp\""*'is not in their looks, or does not say so'* ]]
  # Another pale wallpaper moved up the list opens the page on a light
  # system once the page names it: a + in its name is %2B in an address.
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  pick=rose-pine+wave
  grep -q "^$pick|Rose Pine|" "$REPO/site/wallpapers/list"
  { grep -v "^$pick|" "$REPO/site/wallpapers/list" | sed "/^$light_open|/i $(grep "^$pick|" "$REPO/site/wallpapers/list")"; } >"$SCRATCH/list"
  cp "$SCRATCH/list" "$REPO/site/wallpapers/list"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"does not open on $dark_open on a dark system and on $pick on a light one"* ]]
  pick_bg=$(sed -n 's/^background = "\(#[0-9a-f]*\)".*/\1/p' "$REPO/site/wallpapers/$pick.colors.toml")
  sed -i "s,/$light_open\([/.]\),/rose-pine%2Bwave\1,g; s,>Catppuccin Latte</b>,>Rose Pine</b>,; s,content=\"$light\" media,content=\"$pick_bg\" media," "$REPO/site/index.html"
  run build
  [ "$status" -eq 0 ]
  grep -qF '<source media="(prefers-color-scheme: light)" srcset="images/looks/rose-pine%2Bwave/desktop.webp">' "$OUT/index.html"
  grep -qF "@media (prefers-color-scheme: light){:root,[data-theme=\"adaptive\"]{color-scheme:light;--bg:$pick_bg;" "$OUT/themes.css"
}

@test "the list's first wallpaper is a dark ground: a dark system's, and the opening desktop's, shot in dark mode" {
  run build
  [ "$status" -eq 0 ]
  first=$(grep -m 1 '^[a-z]' "$REPO/site/wallpapers/list" | cut -d'|' -f1)
  grep -qx 'mode = "dark"' "$REPO/site/wallpapers/$first.colors.toml"
  # A pale wallpaper moved to the top, to feature it, fails, though the page
  # still opens on the first dark ground on a dark system: tools/screenshots
  # would shoot the opening desktop over it in dark mode.
  pale=$(grep -m 1 '^[a-z].*on a pale ground' "$REPO/site/wallpapers/list" | cut -d'|' -f1)
  grep -qx 'mode = "light"' "$REPO/site/wallpapers/$pale.colors.toml"
  { grep -v '^[a-z]' "$REPO/site/wallpapers/list"; grep "^$pale|" "$REPO/site/wallpapers/list"; grep '^[a-z]' "$REPO/site/wallpapers/list" | grep -v "^$pale|"; } >"$SCRATCH/list"
  cp "$SCRATCH/list" "$REPO/site/wallpapers/list"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/wallpapers/list starts with $pale, which Nova does not show in dark mode"*"so it must be a dark ground such as $first"* ]]
}

@test "a light system never opens the page on a dark ground, nor in a mode Nova does not pick for its wallpaper" {
  run build
  [ "$status" -eq 0 ]
  # The light system's look: of the first wallpaper of the list that Nova
  # shows in light mode, its ground pale, in that mode, in every picture of
  # Nova.
  light_open=catppuccin-latte
  grep -qx 'mode = "light"' "$REPO/site/wallpapers/$light_open.colors.toml"
  grep -qx 'mode = "dark"' "$REPO/site/wallpapers/adaptive.colors.toml"
  pictures=$(grep -oE '<img [^>]*src="images/looks/[^>]*>' "$OUT/index.html" | wc -l)
  [ "$pictures" -ge 8 ]
  [ "$(grep -oF "<source media=\"(prefers-color-scheme: light)\" srcset=\"images/looks/$light_open/" "$OUT/index.html" | wc -l)" -eq "$pictures" ]
  cp "$REPO/site/index.html" "$SCRATCH/index.html"
  # Nova over a dark ground, Adaptive's, on a light system fails...
  sed -i "s,srcset=\"images/looks/$light_open/menu.webp\",srcset=\"images/looks/adaptive/menu.webp\"," "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *'srcset="images/looks/adaptive/menu.webp"><img src="images/looks/adaptive/menu.webp"'*'is not in their looks'* ]]
  # ...and so does the wallpaper itself under the page's top.
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  sed -i "s,srcset=\"wallpapers/$light_open.webp\",srcset=\"wallpapers/adaptive.webp\"," "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"it lacks <picture class=\"layer on\"><source media=\"(prefers-color-scheme: light)\" srcset=\"wallpapers/$light_open.webp\">"* ]]
  # So does a picture of Nova with no look for a light system, which would
  # stand dark on a light page.
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  sed -i "s,<source media=\"(prefers-color-scheme: light)\" srcset=\"images/looks/$light_open/store.webp\">,," "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *'<img src="images/looks/adaptive/store.webp"'*'is not in their looks'* ]]
  # A look of a wallpaper in a mode Nova does not pick for it (the adaptive
  # theme forced light over Adaptive's dark ground) is no look of the page's.
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  cp -r "$REPO/site/images/looks/adaptive" "$REPO/site/images/looks/adaptive-light"
  sed -i "s,srcset=\"images/looks/$light_open/,srcset=\"images/looks/adaptive-light/,g" "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/images/looks/adaptive-light is no look of the landing page's"* ]]
  [[ $output == *'srcset="images/looks/adaptive-light/desktop.webp"'*'is not in their looks'* ]]
  rm -r "$REPO/site/images/looks/adaptive-light"
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  # Nor is a palette in such a mode the page's: with no pale wallpaper left
  # in the list, a light system has none to open on.
  grep -v 'on a pale ground\|on a white ground' "$REPO/site/wallpapers/list" >"$SCRATCH/list"
  cp "$SCRATCH/list" "$REPO/site/wallpapers/list"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/wallpapers/list names no wallpaper Nova shows in light mode: a light system has none to open the page on"* ]]
}

@test "every picture of Nova has its layer in each look the page has, and a folder of layers for none fails" {
  run build
  [ "$status" -eq 0 ]
  # The looks: every wallpaper's, in the mode Nova picks for it.
  walls=$(grep -c '^[a-z]' "$REPO/site/wallpapers/list")
  second=$(grep '^[a-z]' "$REPO/site/wallpapers/list" | sed -n '2s/|.*//p')
  scenes=$(grep -oE ' data-scene="[^"]*"' "$OUT/index.html" | sort -u | wc -l)
  [ "$scenes" -ge 8 ]
  [ "$(find "$OUT/images/looks" -name '*.webp' | wc -l)" -eq $((walls * scenes)) ]
  for look in adaptive catppuccin-latte "$second"; do [ -s "$OUT/images/looks/$look/calendar.webp" ]; done
  # A wallpaper's look is the adaptive theme over it, never the fixed theme
  # it is named for (catppuccin-latte, the Catppuccin Latte theme's own).
  while IFS='|' read -r name _; do
    fails grep -qF "data-theme=\"$name\" data-look" "$OUT/docs/index.html"
  done < <(grep '^[a-z]' "$REPO/site/wallpapers/list")
  # A layer missing fails, and so does a folder of layers no look has (an
  # old photo's).
  rm "$REPO/site/images/looks/$second/calendar.webp"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/images/looks/$second/calendar.webp is not there: tools/screenshots takes it"* ]]
  cp "$REPO_ROOT/site/images/looks/$second/calendar.webp" "$REPO/site/images/looks/$second/"
  mkdir "$REPO/site/images/looks/peaks-light"
  cp "$REPO/site/images/looks/$second/"*.webp "$REPO/site/images/looks/peaks-light/"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/images/looks/peaks-light is no look of the landing page's"* ]]
  # A fixed theme with layers of its own is a look too: marked on the
  # picker, and then it has them all.
  mv "$REPO/site/images/looks/peaks-light" "$REPO/site/images/looks/theme-nord"
  run build
  [ "$status" -eq 0 ]
  grep -qF 'data-theme="nord" data-look><span class="swatch"' "$OUT/docs/index.html"
  fails grep -qF 'data-theme="gruvbox" data-look' "$OUT/docs/index.html"
  rm "$REPO/site/images/looks/theme-nord/menu.webp"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/images/looks/theme-nord/menu.webp is not there: tools/screenshots takes it"* ]]
}

@test "every picture the landing page names is in the site, and a missing one fails" {
  run build
  [ "$status" -eq 0 ]
  named=$(grep -oE ' (src|srcset|href)="(images|wallpapers)/[^"]*"' "$OUT/index.html" | sed -E 's/^ [a-z-]+="(.*)"$/\1/' | sort -u)
  [ "$(wc -l <<<"$named")" -ge 40 ]
  while IFS= read -r picture; do
    [ -s "$OUT/${picture//%2B/+}" ] || { echo "the landing page names $picture, which the site does not have"; return 1; }
  done <<<"$named"
  rm -f "$REPO/docs/images/desktop.jpg"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/index.html shows images/desktop.jpg, which neither site/images nor docs/images has"* ]]
}

@test "the site as built asks no other host for anything" {
  run build
  [ "$status" -eq 0 ]
  # No tag that loads names another host, no style fetches from one, no script
  # asks one: only links a visitor follows go elsewhere.
  tags=$(grep -rhoE '<(script|img|link|iframe|source|video|audio|embed|object|track)[^>]*>' "$OUT" --include='*.html' |
    grep -E ' (src|href|srcset|poster|data)="([A-Za-z][A-Za-z0-9+.-]*:|//)' || true)
  [ -z "$tags" ] || { echo "$tags"; return 1; }
  styles=$(grep -rhoE 'url\([^)]*\)' "$OUT" --include='*.css' --include='*.html' | grep -vE "^url\([\"']?data:" |
    grep -E "^url\([\"']?([A-Za-z][A-Za-z0-9+.-]*:|//)" || true)
  [ -z "$styles" ] || { echo "$styles"; return 1; }
  scripts=$(grep -rnE "(fetch|import|Worker|EventSource|WebSocket|sendBeacon|open)\(\s*[\"'\`](https?:)?//|\.(src|href)\s*=\s*[\"'\`](https?:)?//" "$OUT" --include='*.js' || true)
  [ -z "$scripts" ] || { echo "$scripts"; return 1; }
  [ -z "$(grep -rlF '@import' "$OUT" --include='*.css' || true)" ]
  # And the pages do load from here: the opening wallpaper, the fonts, the scripts.
  grep -qF '<link rel="preload" href="wallpapers/adaptive.webp" as="image"' "$OUT/index.html"
  grep -qF '<script src="site.js" defer></script>' "$OUT/index.html"
  # Nothing runs from the page itself, so a script-src 'self' policy takes
  # every page as it is: the head's theme script is a file too, on each page.
  [ -z "$(grep -rhoiE '<script[^>]*>' "$OUT" --include='*.html' | grep -viE ' src="[^"]+"' || true)" ]
  grep -qF '<script src="init.js"></script>' "$OUT/index.html"
  grep -qF '<script src="../../init.js"></script>' "$OUT/docs/install/index.html"
  grep -qF '<script src="../init.js"></script>' "$OUT/docs/index.html"
}

@test "a script in the page itself fails: inline, an on...= handler, a javascript: link" {
  sed -i 's,</head>,<script>alert(1)</script>\n</head>,' "$REPO/site/index.html"
  sed -i '0,/<button type="button"/s,<button type="button",<button type="button" onclick="go()",' "$REPO/site/index.html"
  printf '%s\n' '' '<a href="javascript:void(0)">x</a>' >>"$REPO/docs/README.md"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/index.html: a script in the page, which a script-src 'self' policy refuses; put it in a file of the site: <script>"* ]]
  [[ $output == *'site/index.html: a script in the page'*'onclick="go()"'* ]]
  [[ $output == *'docs/README.md: a script in the page'*'javascript:void(0)'* ]]
}

@test "a page that would load anything from another site fails" {
  sed -i 's,</head>,<script src="https://cdn.example.com/x.js"></script>\n<link rel="preload" href="https://cdn.example.com/w.webp" as="image">\n</head>,' "$REPO/site/index.html"
  printf '%s\n' '.x { background: url(https://example.com/a.png); }' >>"$REPO/site/style.css"
  printf '%s\n' 'fetch("https://example.com/track")' >>"$REPO/site/site.js"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *'site/index.html: loads from another site: <script src="https://cdn.example.com/x.js">'* ]]
  [[ $output == *'site/index.html: loads from another site: <link rel="preload" href="https://cdn.example.com/w.webp" as="image">'* ]]
  [[ $output == *"style.css: url(https://example.com/a.png) loads from another site"* ]]
  [[ $output == *"site.js: fetches from another site"* ]]
}

@test "a stylesheet's url() to a file outside the site fails, though the file is there" {
  printf '%s\n' '.x { background: url(../../../../../../../../../../../../etc/passwd); }' >>"$REPO/site/style.css"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"style.css: url(../../../../../../../../../../../../etc/passwd) is no file of the site"* ]]
}

@test "a JPEG's size is read past fill bytes and standalone markers before its frame" {
  # SOI, a fill byte, APP0 (JFIF), TEM, RST0, two fill bytes, SOF0 of
  # 512x256, EOI.
  printf '\xff\xd8\xff\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\x01\xff\xd0\xff\xff\xff\xc0\x00\x11\x08\x01\x00\x02\x00\x03\x01\x22\x00\x02\x11\x01\x03\x11\x01\xff\xd9' \
    >"$REPO/docs/images/padded.jpg"
  printf '\n%s\n' '![A test picture](images/padded.jpg)' >>"$REPO/docs/patches.md"
  run build
  [ "$status" -eq 0 ]
  grep -qF 'width="512" height="256" src="../../images/padded.jpg"' "$OUT/docs/patches/index.html"
}

@test "what goes into an attribute is escaped: a page's description, a wallpaper's words" {
  # Raw HTML in a doc's first paragraph leaves a quote once its tags are
  # taken out; cmark-gfm escapes the quotes of its own text.
  { head -n 1 "$REPO/docs/patches.md"; printf '\n%s\n' 'Before <b title=">">bold</b> after.'; tail -n +2 "$REPO/docs/patches.md"; } >"$SCRATCH/patches.md"
  mv "$SCRATCH/patches.md" "$REPO/docs/patches.md"
  last=$(grep '^[a-z]' "$REPO/site/wallpapers/list" | tail -n 1 | cut -d '|' -f 1)
  sed -i "s/^$last|.*\$/$last|Its \\& \"Co\"|A <misty> wallpaper/" "$REPO/site/wallpapers/list"
  grep -qxF "$last|Its & \"Co\"|A <misty> wallpaper" "$REPO/site/wallpapers/list"
  run build
  [ "$status" -eq 0 ]
  grep -qF '<meta name="description" content="Before &quot;&gt;bold after.">' "$OUT/docs/patches/index.html"
  grep -qF "data-wallpaper=\"$last\" data-label=\"Its &amp; &quot;Co&quot;\" data-shows=\"A &lt;misty&gt; wallpaper\"" "$OUT/index.html"
  grep -qF 'alt="A &lt;misty&gt; wallpaper"><span>Its &amp; &quot;Co&quot;</span>' "$OUT/index.html"
}

@test "a wallpaper the list names other than as Nova names it, or twice, fails" {
  cp "$REPO/site/wallpapers/list" "$SCRATCH/list"
  printf '%s\n' 'My Photo|Mine|A photo of mine' '../nord|Nord|Its words' 'nord+wave+depth|Nord|Its words' >>"$REPO/site/wallpapers/list"
  grep -m 1 '^[a-z]' "$SCRATCH/list" >>"$REPO/site/wallpapers/list"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/wallpapers/list: My Photo is no name of Nova's wallpapers (lowercase letters, digits and dashes, and a design after a +)"* ]]
  [[ $output == *"site/wallpapers/list: ../nord is no name of Nova's wallpapers"* ]]
  [[ $output == *"site/wallpapers/list: nord+wave+depth is no name of Nova's wallpapers"* ]]
  [[ $output == *"site/wallpapers/list names adaptive twice"* ]]
  # And a list with none, or no list, leaves the page with no wallpaper.
  grep -v '^[a-z]' "$SCRATCH/list" >"$REPO/site/wallpapers/list"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/wallpapers/list names no wallpaper for the landing page"* ]]
}

@test "a list saved without a newline at its end keeps its last wallpaper" {
  last=$(grep -o '^[a-z][^|]*' "$REPO/site/wallpapers/list" | tail -1)
  walls=$(grep -c '^[a-z]' "$REPO/site/wallpapers/list")
  printf '%s' "$(cat "$REPO/site/wallpapers/list")" >"$SCRATCH/list"
  [ -n "$(tail -c 1 "$SCRATCH/list")" ]
  cp "$SCRATCH/list" "$REPO/site/wallpapers/list"
  run build
  [ "$status" -eq 0 ]
  [ "$(grep -c '<a class="wall" ' "$OUT/index.html")" -eq "$walls" ]
  grep -qF "data-wallpaper=\"$last\"" "$OUT/index.html"
  [ -s "$OUT/wallpapers/$last.webp" ]
}

@test "a script that builds an address of the site's pictures with a name as it is fails" {
  # A + in a wallpaper's name (nord+wave) left as it is in an address can
  # be read as a space; the pages write it %2B, and so must a script.
  printf '%s\n' 'const raw = `images/looks/${key}/${encodeURIComponent(scene)}.webp`' >>"$REPO/site/site.js"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *'site.js: builds an address with a name as it is (give it through encodeURIComponent): '*'images/looks/${key}/'* ]]
  # The site's own scripts give every name through it.
  fails grep -nE '`[^`]*(images|wallpapers)/[^`]*\$\{[^e]' "$REPO_ROOT/site/site.js" "$REPO_ROOT/site/init.js"
}

@test "a tab panel without a heading of its own fails: with scripts off nothing names it" {
  run build
  [ "$status" -eq 0 ]
  # Each install list is named with scripts off, its tab hidden then.
  grep -qF '<h3 class="no-js-only">On Arch Linux</h3>' "$OUT/index.html"
  grep -qF '<h3 class="no-js-only">On any other system</h3>' "$OUT/index.html"
  sed -i '/<h3 class="no-js-only">On any other system<\/h3>/d' "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/index.html: the tab panel panel-other has no heading of its own, which names it with scripts off"* ]]
}
