#!/usr/bin/env bats

# tools/build-site: the site, built from a scratch copy of site/, docs/, src/,
# the palettes and the menu's entries, so that a test can break a doc without
# touching the repository's.

load ../test_helper

setup() {
  if ! command -v cmark-gfm >/dev/null; then
    # CI asks for every test (NOVA_STRICT_TESTS): there a skip would pass
    # the site's checks unseen.
    [[ -z ${NOVA_STRICT_TESTS:-} ]] || { echo "cmark-gfm is missing" >&2; return 1; }
    skip "needs cmark-gfm (CI has it)"
  fi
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
  [ -f "$OUT/index.html" ] && [ -f "$OUT/style.css" ] && [ -f "$OUT/images/desktop.jpg" ]
  [ -f "$OUT/docs/index.html" ] && [ -f "$OUT/docs/install/index.html" ] && [ -f "$OUT/docs/power/index.html" ]
  [ ! -e "$OUT/docs/ARCHITECTURE" ] && [ ! -e "$OUT/docs/releasing" ]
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
  grep -qF ':root,[data-theme="adaptive"]{color-scheme:dark;--bg:#151a21;' "$OUT/themes.css"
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

@test "the adaptive theme's swatch shows the colors it would wear now: light on a light system, the photo picked" {
  run build
  [ "$status" -eq 0 ]
  # The swatch takes them from the page...
  grep -qF 'data-theme="adaptive"><span class="swatch" style="--swatch-bg:var(--adaptive-bg);--swatch-accent:var(--adaptive-accent)"' "$OUT/docs/index.html"
  # ...which sets them on :root alone, never on a [data-theme] the picker's
  # own adaptive button would match and so set anew: the opening photo's,
  # dark and light, and each photo's while it is picked.
  selectors=$(grep -o '[^{}]*{[^{}]*--adaptive-bg' "$OUT/themes.css" | sed 's/{.*//')
  bad=$(grep -vxE ':root(\[data-wallpaper="[a-z0-9-]+"\])?' <<<"$selectors" || true)
  [ -z "$bad" ] || { echo "$bad"; return 1; }
  photos=$(find "$REPO/site/wallpapers" -maxdepth 1 -name '*.jpg' | wc -l)
  [ "$(grep -c '^:root$' <<<"$selectors")" -eq 2 ]
  [ "$(grep -c 'data-wallpaper' <<<"$selectors")" -eq $((photos + 1)) ]
  # On a light system, the opening photo's light palette, picked or not.
  light=$(grep -o '@media (prefers-color-scheme: light){:root,\[data-theme="adaptive"\]{color-scheme:light;--bg:#[0-9a-f]\{6\}' "$OUT/themes.css" | sed 's/.*--bg://')
  [ -n "$light" ]
  open=$(grep -o '<a class="wall" href="wallpapers/[a-z0-9-]*\.jpg" data-wallpaper="[a-z0-9-]*"' "$OUT/index.html" | head -1 | sed 's/.*data-wallpaper="//; s/"$//')
  [ -n "$open" ]
  grep -qF "}:root{--adaptive-bg:$light;" "$OUT/themes.css"
  grep -qF "@media (prefers-color-scheme: light){:root[data-wallpaper=\"$open\"]{--adaptive-bg:$light;" "$OUT/themes.css"
}

@test "a faint color is blended until it reads, and a theme whose text cannot read fails" {
  run build
  [ "$status" -eq 0 ]
  # Nord's muted (#616e88) reads at 3:1 on its background: the site's is lighter.
  grep -q '\[data-theme="nord"\]{[^}]*--muted:#[0-9a-f]\{6\};' "$OUT/themes.css"
  ! grep -q '\[data-theme="nord"\]{[^}]*--muted:#616e88;' "$OUT/themes.css"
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
  sed -i 's,src="images/looks/peaks-dark/appearance.webp" width="1920" height="1200",src="images/looks/peaks-dark/appearance.webp" width="1920",' "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/index.html: a picture without its width and height"* ]]
}

@test "every photo is on the landing page with its palette, a credit line, what shows it is CC0, and its author in NOTICE" {
  run build
  [ "$status" -eq 0 ]
  walls=$(find "$REPO/site/wallpapers" -maxdepth 1 -name '*.jpg' | wc -l)
  [ "$walls" -ge 6 ]
  [ "$(grep -c '^:root\[data-theme="adaptive"\]\[data-wallpaper="' "$OUT/themes.css")" -eq "$walls" ]
  [ "$(grep -c '^:root\[data-wallpaper="[a-z]*"\]{--photo-bg:#[0-9a-f]\{6\};--photo-fg:#[0-9a-f]\{6\};' "$OUT/themes.css")" -eq "$walls" ]
  # A link to each photo, with the ten colors `nova theme palette` gave for
  # it, the opening one first; and the photo itself in each one's block of
  # themes.css, under the pictures of Nova.
  [ "$(grep -o '<a class="wall" href="wallpapers/[a-z]*\.jpg" data-wallpaper="[a-z]*"' "$OUT/index.html" | wc -l)" -eq "$walls" ]
  [ "$(grep -o '<a class="wall" href="wallpapers/[a-z]*\.jpg" data-wallpaper="[a-z]*"' "$OUT/index.html" | head -1)" = '<a class="wall" href="wallpapers/peaks.jpg" data-wallpaper="peaks"' ]
  [ "$(grep -c '^:root\[data-wallpaper="[a-z]*"\]{[^}]*--wall-photo:url("wallpapers/[a-z]*\.webp");' "$OUT/themes.css")" -eq "$walls" ]
  grep -qF ':root{--photo-bg:' "$OUT/themes.css"
  grep -q '^:root{--photo-bg:[^}]*--wall-photo:url("wallpapers/peaks.webp");' "$OUT/themes.css"
  [ "$(grep -o 'data-palette="\(#[0-9a-f]\{6\} \)\{9\}#[0-9a-f]\{6\}"' "$OUT/index.html" | wc -l)" -eq "$walls" ]
  grep -qF "data-palette=\"$(sed -n 's/^background = "\(#[0-9a-f]*\)".*/\1/p' "$REPO/site/wallpapers/aurora.colors.toml") " "$OUT/index.html"
  # Nova in light mode over the opening one, which a light system sees
  # first, scripts or not.
  grep -qF '<source media="(prefers-color-scheme: light)" srcset="images/looks/peaks-light/desktop.webp">' "$OUT/index.html"
  [ -f "$OUT/credits/index.html" ]
  grep -qF 'href="credits/"' "$OUT/index.html"
  grep -qF 'href="../credits/"' "$OUT/docs/index.html"
  # Each credit's author is named in NOTICE.
  notice=$(tr -s ' \n' '  ' <"$REPO_ROOT/NOTICE")
  while IFS='|' read -r _ name _ author _; do
    author=$(xargs <<<"$author")
    [[ $notice == *"$author"* ]] || { echo "NOTICE does not name $author ($name)"; return 1; }
  done < <(grep '^| `' "$REPO/site/wallpapers/CREDITS.md")
  [ "$(grep -c '^| `' "$REPO/site/wallpapers/CREDITS.md")" -eq "$walls" ]
  # Removing a photo's credit line fails the build.
  sed -i '/| `aurora` |/d' "$REPO/site/wallpapers/CREDITS.md"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/wallpapers/CREDITS.md has no credit line with source URL for wallpaper aurora"* ]]
  # So does taking out what shows a photo is CC0: the date it was published
  # on Unsplash, which Commons' tag does not prove.
  cp "$REPO_ROOT/site/wallpapers/CREDITS.md" "$REPO/site/wallpapers/CREDITS.md"
  [ "$(grep -c '^- `' "$REPO/site/wallpapers/CREDITS.md")" -eq "$walls" ]
  sed -i '/^- `ridge`: /d' "$REPO/site/wallpapers/CREDITS.md"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/wallpapers/CREDITS.md does not say how wallpaper ridge is known to be CC0"* ]]
}

@test "the page opens on the first photo of the list, in its dark palette, and its light one on a light system" {
  run build
  [ "$status" -eq 0 ]
  # Peaks, whose own palette is light: the page's dark one is its dark
  # palette, picked again too, and its light one on a light system.
  dark=$(sed -n 's/^background = "\(#[0-9a-f]*\)".*/\1/p' "$REPO/site/wallpapers/peaks.dark.colors.toml")
  light=$(sed -n 's/^background = "\(#[0-9a-f]*\)".*/\1/p' "$REPO/site/wallpapers/peaks.light.colors.toml")
  grep -qF ":root,[data-theme=\"adaptive\"]{color-scheme:dark;--bg:$dark;" "$OUT/themes.css"
  grep -qF ":root[data-theme=\"adaptive\"][data-wallpaper=\"peaks\"]{color-scheme:dark;--bg:$dark;" "$OUT/themes.css"
  grep -qF "@media (prefers-color-scheme: light){:root,[data-theme=\"adaptive\"]{color-scheme:light;--bg:$light;" "$OUT/themes.css"
  grep -qF "@media (prefers-color-scheme: light){:root[data-theme=\"adaptive\"][data-wallpaper=\"peaks\"]{color-scheme:light;--bg:$light;" "$OUT/themes.css"
  # The color drawn around the page before its script runs, on every page.
  grep -qF "<meta name=\"theme-color\" content=\"$dark\">" "$OUT/index.html"
  grep -qF "<meta name=\"theme-color\" content=\"$dark\">" "$OUT/docs/install/index.html"
  # What site/index.html names by hand where it opens follows the list: a
  # photo there that is not the first, or a color not its own, fails.
  cp "$REPO/site/index.html" "$SCRATCH/index.html"
  sed -i 's,<link rel="preload" href="wallpapers/peaks.webp",<link rel="preload" href="wallpapers/matterhorn.webp",' "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *'site/index.html does not open on peaks, the first photo of tools/build-site'"'"'s list: it lacks <link rel="preload" href="wallpapers/peaks.webp"'* ]]
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  sed -i 's,<meta name="theme-color" content="#[0-9a-f]*">,<meta name="theme-color" content="#1b1820">,' "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"it lacks <meta name=\"theme-color\" content=\"$dark\">"* ]]
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  sed -i 's,<b class="wall-said">Peaks</b>,<b class="wall-said">Matterhorn</b>,' "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *'it lacks <b class="wall-said">Peaks</b>'* ]]
  # Every picture of Nova opens in its look, and says it is over that photo.
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  sed -i 's,<img src="images/looks/peaks-dark/calendar.webp",<img src="images/looks/aurora/calendar.webp",' "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *'<img src="images/looks/aurora/calendar.webp"'*'is not its look, or does not say so'* ]]
  cp "$SCRATCH/index.html" "$REPO/site/index.html"
  sed -i 's/the tasks beside it, on Nova'"'"'s desktop in the adaptive theme, over a photo of snowy peaks among clouds/the tasks beside it, on Nova'"'"'s desktop in the adaptive theme, over a photo of a lake/' "$REPO/site/index.html"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *'<img src="images/looks/peaks-dark/calendar.webp"'*'is not its look, or does not say so'* ]]
}

@test "every picture of Nova has its layer in each look the page has, and a folder of layers for none fails" {
  run build
  [ "$status" -eq 0 ]
  # The looks: the opening photo dark and light, and every other photo.
  walls=$(find "$REPO/site/wallpapers" -maxdepth 1 -name '*.jpg' | wc -l)
  scenes=$(grep -oE ' data-scene="[^"]*"' "$OUT/index.html" | sort -u | wc -l)
  [ "$scenes" -ge 8 ]
  [ "$(find "$OUT/images/looks" -name '*.webp' | wc -l)" -eq $(((walls + 1) * scenes)) ]
  for look in peaks-dark peaks-light aurora; do [ -s "$OUT/images/looks/$look/calendar.webp" ]; done
  # A layer missing fails, and so does a folder of layers no look has.
  rm "$REPO/site/images/looks/aurora/calendar.webp"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/images/looks/aurora/calendar.webp is not there: tools/screenshots takes it"* ]]
  cp "$REPO_ROOT/site/images/looks/aurora/calendar.webp" "$REPO/site/images/looks/aurora/"
  mkdir "$REPO/site/images/looks/matterhorn-light"
  cp "$REPO/site/images/looks/aurora/"*.webp "$REPO/site/images/looks/matterhorn-light/"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/images/looks/matterhorn-light is no look of the landing page's"* ]]
  # A fixed theme with layers of its own is a look too: marked on the
  # picker, and then it has them all.
  mv "$REPO/site/images/looks/matterhorn-light" "$REPO/site/images/looks/nord"
  run build
  [ "$status" -eq 0 ]
  grep -qF 'data-theme="nord" data-look><span class="swatch"' "$OUT/docs/index.html"
  fails grep -qF 'data-theme="gruvbox" data-look' "$OUT/docs/index.html"
  rm "$REPO/site/images/looks/nord/menu.webp"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/images/looks/nord/menu.webp is not there: tools/screenshots takes it"* ]]
}

@test "every picture the landing page names is in the site, and a missing one fails" {
  run build
  [ "$status" -eq 0 ]
  named=$(grep -oE ' (src|srcset|href|data-wall-webp|data-wall-jpg|data-thumb)="(images|wallpapers)/[^"]*"' "$OUT/index.html" | sed -E 's/^ [a-z-]+="(.*)"$/\1/' | sort -u)
  [ "$(wc -l <<<"$named")" -ge 40 ]
  while IFS= read -r picture; do
    [ -s "$OUT/$picture" ] || { echo "the landing page names $picture, which the site does not have"; return 1; }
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
  # And the pages do load from here: the opening photo, the fonts, the scripts.
  grep -qF '<link rel="preload" href="wallpapers/peaks.webp" as="image"' "$OUT/index.html"
  grep -qF '<script src="site.js" defer></script>' "$OUT/index.html"
  # Nothing runs from the page itself, so a script-src 'self' policy takes
  # every page as it is: the head's theme script is a file too, on each page.
  [ -z "$(grep -rhoiE '<script[^>]*>' "$OUT" --include='*.html' | grep -viE ' src="[^"]+"' || true)" ]
  grep -qF '<script src="init.js"></script>' "$OUT/index.html"
  grep -qF '<script src="../../init.js"></script>' "$OUT/docs/install/index.html"
  grep -qF '<script src="../init.js"></script>' "$OUT/credits/index.html"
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

@test "what goes into an attribute is escaped: a page's description, a photo's words" {
  # Raw HTML in a doc's first paragraph leaves a quote once its tags are
  # taken out; cmark-gfm escapes the quotes of its own text.
  { head -n 1 "$REPO/docs/patches.md"; printf '\n%s\n' 'Before <b title=">">bold</b> after.'; tail -n +2 "$REPO/docs/patches.md"; } >"$SCRATCH/patches.md"
  mv "$SCRATCH/patches.md" "$REPO/docs/patches.md"
  sed -i 's/^  "forest|Forest|An evergreen forest in fog"$/  "forest|Forest \& \\"Co\\"|A <misty> forest"/' "$REPO/tools/build-site"
  grep -qF '"forest|Forest & \"Co\"|A <misty> forest"' "$REPO/tools/build-site"
  run build
  [ "$status" -eq 0 ]
  grep -qF '<meta name="description" content="Before &quot;&gt;bold after.">' "$OUT/docs/patches/index.html"
  grep -qF 'data-wallpaper="forest" data-label="Forest &amp; &quot;Co&quot;" data-shows="A &lt;misty&gt; forest"' "$OUT/index.html"
  grep -qF 'alt="A &lt;misty&gt; forest"></picture><span>Forest &amp; &quot;Co&quot;</span>' "$OUT/index.html"
}

@test "a photo whose name is not lowercase letters, digits and dashes fails" {
  cp "$REPO/site/wallpapers/forest.jpg" "$REPO/site/wallpapers/My Photo.jpg"
  run build
  [ "$status" -eq 1 ]
  [[ $output == *"site/wallpapers/My Photo.jpg: a photo's name is lowercase letters, digits and dashes"* ]]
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
