#!/usr/bin/env bats

# Nova Ad Block (src/adblock): the extension as its build packs and signs it
# and make install lays it out, with a stand-in for nova-adblock-rules (the
# Rust's own tests are cargo's); the lists, their age and the version it is
# built from (tools/adblock-lists). tools/adblock-check runs it in Chrome
# itself.

load ../test_helper

setup() {
  setup_scratch
  export CARGO_TARGET_DIR=$SCRATCH/target
  mkdir -p "$CARGO_TARGET_DIR/release"
  # One rule a list, as the real one writes them, and two hiding entries:
  # the generic sheet, off on one site, and one site's sheet.
  cat >"$CARGO_TARGET_DIR/release/nova-adblock-rules" <<'EOF'
#!/bin/bash
if [[ $1 == --hiding ]]; then
  [[ -f $2 ]] || exit 1
  mkdir -p "$3/hiding/sites"
  echo '.ad-banner{display:none!important}' >"$3/hiding/generic.css"
  echo '.box{display:none!important}' >"$3/hiding/sites/one.example.css"
  cat >"$3/hiding.json" <<'JSON'
[
{"css":["hiding/generic.css"],"matches":["http://*/*","https://*/*"],"exclude_matches":["*://*.keeps-its-boxes.example/*"],"exclude_globs":["*://keeps.*/*"],"all_frames":true,"match_origin_as_fallback":true,"run_at":"document_start"},
{"css":["hiding/sites/one.example.css"],"matches":["*://*.one.example/*"],"exclude_matches":[],"exclude_globs":[],"all_frames":true,"match_origin_as_fallback":true,"run_at":"document_start"}
]
JSON
  [[ -z ${NO_SITE_SHEET:-} ]] || rm "$3/hiding/sites/one.example.css"
  shift 3
fi
out=$1; shift
mkdir -p "$out"
for list in "$@"; do
  printf '[\n{"id":1,"priority":1,"action":{"type":"block"},"condition":{"urlFilter":"/ads/"}}\n]\n' >"$out/${list%%=*}.json"
done
EOF
  chmod +x "$CARGO_TARGET_DIR/release/nova-adblock-rules"
  MANIFEST=$REPO_ROOT/src/adblock/extension/manifest.json
}

teardown() { teardown_scratch; }

build() { "$REPO_ROOT/src/adblock/build" "$1" 2>"$SCRATCH/build.log"; }

# A list in the scratch tree of lists_tree, last modified <days> ago.
list_modified() { # name days
  printf '[Adblock Plus 2.0]\n! Title: %s\n! Last modified: %s\n' "$1" \
    "$(LC_ALL=C date -u -d "@$(($(date +%s) - $2 * 86400))" '+%d %b %Y %H:%M UTC')" >"$SCRATCH/repo/src/adblock/lists/$1.txt"
}

# tools/adblock-lists in a tree of its own, with the extension and its
# sources, and each list last modified <days> ago.
lists_tree() { # days
  local tree=$SCRATCH/repo name
  mkdir -p "$tree/tools" "$tree/src/adblock/lists"
  cp "$REPO_ROOT/tools/adblock-lists" "$tree/tools/"
  cp -r "$REPO_ROOT"/src/adblock/{extension,src,build,Cargo.toml} "$tree/src/adblock/"
  # A version from before any test day: the repository's may be today's,
  # and --new-version then gives today's with a fourth number.
  local manifest=$tree/src/adblock/extension/manifest.json edited
  edited=$(jq --indent 2 '.version = "2025.1.1"' "$manifest")
  printf '%s\n' "$edited" >"$manifest"
  while read -r name; do
    list_modified "$name" "$1"
  done < <(jq -r '.declarative_net_request.rule_resources[].id' "$MANIFEST")
}

# A protobuf message's length-delimited fields: "<field> <offset> <length>"
# a line, the offset in <file> of each field's bytes.
fields() { # file
  local file=$1 size at=0 key length n
  size=$(stat -c %s "$file")
  while ((at < size)); do
    read -r key n < <(varint "$file" "$at")
    at=$((at + n))
    ((key % 8 == 2)) || return 1
    read -r length n < <(varint "$file" "$at")
    at=$((at + n))
    echo "$((key >> 3)) $at $length"
    at=$((at + length))
  done
}
varint() { # file offset: "<value> <bytes read>"
  local value=0 n=0 byte
  while :; do
    byte=$(od -An -tu1 -j "$(($2 + n))" -N1 "$1" | tr -d ' ')
    value=$((value | (byte & 127) << (7 * n)))
    n=$((n + 1))
    ((byte < 128)) && break
  done
  echo "$value $n"
}
cut_out() { head -c "$(($2 + $3))" "$1" | tail -c "$3"; } # file offset length
le32() { od -An -tu4 --endian=little -j "$2" -N4 "$1" | tr -d ' '; }

@test "the CRX is a CRX3 signed over its zip by the key its ID is made from, as Chrome checks it" {
  build "$SCRATCH/out"
  local crx=$SCRATCH/out/nova-adblock.crx field at length header_size id
  [ "$(head -c 4 "$crx")" = Cr24 ]
  [ "$(le32 "$crx" 4)" -eq 3 ]
  header_size=$(le32 "$crx" 8)
  cut_out "$crx" 12 "$header_size" >"$SCRATCH/header"
  tail -c +"$((12 + header_size + 1))" "$crx" >"$SCRATCH/archive.zip"
  # The header: one RSA proof (2) and the signed data (10000), nothing else.
  [ "$(fields "$SCRATCH/header" | cut -d' ' -f1 | tr '\n' ' ')" = "2 10000 " ]
  while read -r field at length; do
    case $field in
      2) cut_out "$SCRATCH/header" "$at" "$length" >"$SCRATCH/proof" ;;
      10000) cut_out "$SCRATCH/header" "$at" "$length" >"$SCRATCH/signed_data" ;;
    esac
  done < <(fields "$SCRATCH/header")
  while read -r field at length; do
    case $field in
      1) cut_out "$SCRATCH/proof" "$at" "$length" >"$SCRATCH/public.der" ;;
      2) cut_out "$SCRATCH/proof" "$at" "$length" >"$SCRATCH/signature" ;;
    esac
  done < <(fields "$SCRATCH/proof")
  read -r field at length < <(fields "$SCRATCH/signed_data")
  [ "$field" -eq 1 ]
  [ "$length" -eq 16 ]
  # The signed data's ID is the public key's hash, and the policy's ID too.
  [ "$(cut_out "$SCRATCH/signed_data" "$at" 16 | od -An -tx1 | tr -d ' \n')" = "$(sha256sum "$SCRATCH/public.der" | cut -c1-32)" ]
  id=$(sha256sum "$SCRATCH/public.der" | cut -c1-32 | tr '0-9a-f' 'a-p')
  [ "$(jq -r '.ExtensionSettings | keys[]' "$SCRATCH/out/policy.json")" = "$id" ]
  # The key is the repository's.
  cmp "$SCRATCH/public.der" <(openssl pkey -in "$REPO_ROOT/src/adblock/signing-key.pem" -pubout -outform DER)
  # Signed: "CRX3 SignedData", a zero byte, the signed data's length, it, the zip.
  {
    printf 'CRX3 SignedData\0'
    printf "$(printf '\\%03o' "$(stat -c %s "$SCRATCH/signed_data")" 0 0 0)"
    cat "$SCRATCH/signed_data" "$SCRATCH/archive.zip"
  } >"$SCRATCH/signed"
  openssl pkey -pubin -inform DER -in "$SCRATCH/public.der" -out "$SCRATCH/public.pem"
  run openssl dgst -sha256 -verify "$SCRATCH/public.pem" -signature "$SCRATCH/signature" "$SCRATCH/signed"
  [ "$status" -eq 0 ]
  [ "$output" = "Verified OK" ]
  # The zip is the extension: its manifest with the key and the hiding
  # entries as its content scripts, the sheets, the stand-ins the rules
  # redirect to, and a ruleset a list.
  bsdtar -xf "$SCRATCH/archive.zip" -C "$SCRATCH" manifest.json hiding.json
  [ "$(jq -r .key "$SCRATCH/manifest.json")" = "$(base64 -w0 "$SCRATCH/public.der")" ]
  [ "$(jq -c .content_scripts "$SCRATCH/manifest.json")" = "$(jq -c . "$SCRATCH/hiding.json")" ]
  [ "$(jq -c '.content_scripts[0].exclude_matches' "$SCRATCH/manifest.json")" = '["*://*.keeps-its-boxes.example/*"]' ]
  [ "$(jq -c '.content_scripts[0].exclude_globs' "$SCRATCH/manifest.json")" = '["*://keeps.*/*"]' ]
  [ "$(jq -c '[.content_scripts[].css[]]' "$SCRATCH/manifest.json")" = '["hiding/generic.css","hiding/sites/one.example.css"]' ]
  [ "$(jq -c '.web_accessible_resources[0].resources' "$SCRATCH/manifest.json")" = '["stand-ins/*"]' ]
  run bsdtar -tf "$SCRATCH/archive.zip"
  for name in hiding.json hiding/generic.css hiding/sites/one.example.css off.css \
    stand-ins/noop.js stand-ins/noop.json stand-ins/noop.txt stand-ins/1x1.gif stand-ins/blank.mp4 \
    background.js blocker.js popup.html popup.css popup.js managed.json \
    icons/16.png icons/128.png icons/star-dark-16.png icons/star-light-off-32.png \
    rules/easylist.json rules/easyprivacy.json rules/easylistitaly.json; do
    [[ $'\n'$output$'\n' == *$'\n'"$name"$'\n'* ]]
  done
  # hide.css's selectors are in the generic sheet; it is not shipped alone.
  [[ $'\n'$output$'\n' != *$'\n'hide.css$'\n'* ]]
}

@test "the build stops when a hiding entry names a sheet that was not written" {
  NO_SITE_SHEET=1 run build "$SCRATCH/out"
  [ "$status" -eq 1 ]
  grep -qF 'hiding.json names hiding/sites/one.example.css' "$SCRATCH/build.log"
}

@test "every stand-in a rule may redirect to is in the extension" {
  local path
  while read -r path; do
    [ -f "$REPO_ROOT/src/adblock/extension$path" ] || { echo "no $path"; return 1; }
  done < <(grep -oE '"/stand-ins/[^"]+"' "$REPO_ROOT/src/adblock/src/filter.rs" | tr -d '"' | sort -u)
}

@test "make install puts the CRX where the update manifest says, and the policy installs it in Chrome and Chromium" {
  make -s -C "$REPO_ROOT" DESTDIR="$SCRATCH/root" install-adblock
  local root=$SCRATCH/root browser policy update_url codebase id
  for browser in opt/chrome chromium; do
    policy=$root/etc/$browser/policies/managed/nova-adblock.json
    [ "$(jq -r '.ExtensionSettings[].installation_mode' "$policy")" = normal_installed ]
    update_url=$(jq -r '.ExtensionSettings[].update_url' "$policy")
    # The signing key is public: every update must come from the policy's
    # URL, under /usr, never from the update_url an installed copy's own
    # manifest names.
    [ "$(jq '.ExtensionSettings[].override_update_url' "$policy")" = true ]
  done
  # The manifest names the same file, for tidiness.
  [ "$update_url" = "$(jq -r .update_url "$MANIFEST")" ]
  [[ $update_url == file:///usr/share/nova/browser/adblock/updates.xml ]]
  [ -f "$root${update_url#file://}" ]
  codebase=$(sed -n "s/.*codebase='\([^']*\)'.*/\1/p" "$root${update_url#file://}")
  [ -f "$root${codebase#file://}" ]
  id=$(jq -r '.ExtensionSettings | keys[]' "$policy")
  grep -qF "appid='$id'" "$root${update_url#file://}"
  grep -qF "version='$(jq -r .version "$MANIFEST")'" "$root${update_url#file://}"
  [ "$(stat -c %a "$root${codebase#file://}")" = 644 ]
  # pacman keeps an edit of the policy (to turn it off for every profile).
  for browser in opt/chrome chromium; do
    grep -qxF "  etc/$browser/policies/managed/nova-adblock.json" "$REPO_ROOT/packaging/nova/PKGBUILD"
  done
  # The rules are adapted from EasyList, and carry its license; so does the
  # emoji data Unicode's, and the star Material Design Icons' (NOTICE says
  # all three).
  local licenses
  licenses=$(cd "$REPO_ROOT/packaging/nova" && env -i PATH="$PATH" bash -c 'source ./PKGBUILD >/dev/null 2>&1; printf "%s\n" "${license[@]}"')
  grep -qxF CC-BY-SA-3.0 <<<"$licenses"
  grep -qxF Unicode-3.0 <<<"$licenses"
  grep -qxF MIT <<<"$licenses"
  grep -qxF Apache-2.0 <<<"$licenses"
}

# So the package's CRX can be built again and compared, on any computer.
# A second apart: each build's files are new, with a change time (ctime) of
# their own, which no touch can set; the zip must hold none of it.
@test "two builds make the same bytes, and the zip names no builder" {
  build "$SCRATCH/one"
  sleep 1.1
  build "$SCRATCH/two"
  cmp "$SCRATCH/one/nova-adblock.crx" "$SCRATCH/two/nova-adblock.crx"
  # Each entry's Info-ZIP time field ("UT") holds its modification time
  # alone (flags 1): no access or change time.
  run grep -caP 'UT[\x05\x09\x0d]\x00[\x02-\x07]' "$SCRATCH/one/nova-adblock.crx"
  [ "$output" -eq 0 ]
  run grep -caP 'UT\x05\x00\x01' "$SCRATCH/one/nova-adblock.crx"
  [ "$output" -gt 0 ]
  # Each entry's Info-ZIP Unix field ("ux", version 1, 4-byte ids) holds
  # owner 0 and group 0, not the builder's.
  run grep -caP 'ux\x0b\x00\x01\x04' "$SCRATCH/one/nova-adblock.crx"
  [ "$output" -gt 0 ]
  run grep -caP 'ux\x0b\x00\x01\x04(?!\x00\x00\x00\x00\x04\x00\x00\x00\x00)' "$SCRATCH/one/nova-adblock.crx"
  [ "$output" -eq 0 ]
}

# The mtree spec bsdtar reads names each file relative to the extension's
# folder alone: the build's own folder, under TMPDIR, may hold anything.
@test "a TMPDIR with a space, a backslash and an é makes the same bytes" {
  build "$SCRATCH/plain"
  mkdir -p "$SCRATCH/tmp dir\\é"
  TMPDIR="$SCRATCH/tmp dir\\é" build "$SCRATCH/odd"
  cmp "$SCRATCH/plain/nova-adblock.crx" "$SCRATCH/odd/nova-adblock.crx"
}

# A name the spec would have to escape is refused, in any locale: under
# en_US.UTF-8 a range such as a-z can take in é. Without that locale,
# LC_ALL=en_US.UTF-8 is C again, so the test needs it (CI makes it).
@test "a file name beyond plain ASCII stops the build, whatever the locale" {
  local stub=$CARGO_TARGET_DIR/release/nova-adblock-rules
  locale -a 2>/dev/null | grep -qixE 'en_US\.utf-?8' || needs "an en_US.UTF-8 locale"
  sed -i 's|^out=\$1; shift$|out=$1; shift; mkdir -p "$out"; echo "[]" >"$out/é.json"|' "$stub"
  grep -qF 'é.json' "$stub"
  local locale
  for locale in C.UTF-8 en_US.UTF-8; do
    LC_ALL=$locale run build "$SCRATCH/out-$locale"
    [ "$status" -ne 0 ]
    grep -qF 'é.json: a name the mtree spec would have to escape' "$SCRATCH/build.log"
  done
}

@test "a ruleset the build made nothing for stops the build" {
  printf '#!/bin/sh\nexit 0\n' >"$CARGO_TARGET_DIR/release/nova-adblock-rules"
  run build "$SCRATCH/out"
  [ "$status" -ne 0 ]
  grep -q 'made no rules' "$SCRATCH/build.log"
}

@test "each ruleset the manifest names has its list, each list its ruleset, and every one is on" {
  local named lists
  named=$(jq -r '.declarative_net_request.rule_resources[] | .id' "$MANIFEST" | sort)
  lists=$(find "$REPO_ROOT/src/adblock/lists" -name '*.txt' -printf '%f\n' | sed 's/\.txt$//' | sort)
  [ "$named" = "$lists" ]
  [ "$(jq '[.declarative_net_request.rule_resources[] | select(.enabled != true or .path != "rules/\(.id).json")] | length' "$MANIFEST")" -eq 0 ]
  for list in "$REPO_ROOT"/src/adblock/lists/*.txt; do
    sed -n 1p "$list" | grep '^\[Adblock Plus [0-9.]*\]' >/dev/null
  done
}

# Chrome takes a new copy of the extension only when its version grows:
# tools/adblock-lists sets it to the day it brings the lists.
@test "the extension's version is no older than its newest list" {
  local version newest list modified
  version=$(jq -r .version "$MANIFEST")
  [[ $version =~ ^([0-9]{4})\.([0-9]{1,2})\.([0-9]{1,2})(\.[0-9]+)?$ ]]
  version=$(printf '%04d%02d%02d' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}")
  newest=0
  for list in "$REPO_ROOT"/src/adblock/lists/*.txt; do
    modified=$(sed -n 's/^! Last modified: //p' "$list" | sed -n 1p)
    [ -n "$modified" ]
    modified=$(date -u -d "${modified% UTC}" +%Y%m%d)
    ((modified > newest)) && newest=$modified
  done
  ((version >= newest))
}

# Chrome takes a new copy of the extension only when its version grows:
# whatever changes what it is made from moves the version on.
# tools/adblock-lists does, with new lists; --new-version does after a change
# by hand. version-sum pairs the two, and --check-version compares them with
# the last tag's (in CI's shallow clone there is none: candidate.yml runs it
# with the tags).
@test "the extension's version moves on with every change to what it is made from" {
  run "$REPO_ROOT/tools/adblock-lists" --check-version
  [ "$status" -eq 0 ]
}

@test "a change to the extension since the last tag needs a newer version" {
  lists_tree 1
  local repo=$SCRATCH/repo
  "$repo/tools/adblock-lists" --sum >"$repo/src/adblock/version-sum"
  run "$repo/tools/adblock-lists" --check-version
  [ "$status" -eq 0 ]
  [[ $output == *"no tag in this clone to compare with"* ]]
  git -C "$repo" init -q
  git -C "$repo" add -A
  git -C "$repo" -c user.name=t -c user.email=t@example.org commit -qm one
  git -C "$repo" tag v1.0.0
  run "$repo/tools/adblock-lists" --check-version
  [ "$status" -eq 0 ]
  # The stylesheet changed, the sum written again at the same version.
  echo 'amp-ad { display: none !important; }' >>"$repo/src/adblock/extension/hide.css"
  "$repo/tools/adblock-lists" --sum >"$repo/src/adblock/version-sum"
  run "$repo/tools/adblock-lists" --check-version
  [ "$status" -eq 1 ]
  [[ $output == *"the extension changed since v1.0.0, whose version was"* ]]
  # A version older than the tag's is no better.
  jq --indent 2 '.version = "2019.1.1"' "$MANIFEST" >"$repo/src/adblock/extension/manifest.json"
  "$repo/tools/adblock-lists" --sum >"$repo/src/adblock/version-sum"
  run "$repo/tools/adblock-lists" --check-version
  [ "$status" -eq 1 ]
  # A newer one is what Chrome takes.
  "$repo/tools/adblock-lists" --new-version
  run "$repo/tools/adblock-lists" --check-version
  [ "$status" -eq 0 ]
  # The pair broken: a sum that is not what the files make.
  echo '.OUTBRAIN { display: none !important; }' >>"$repo/src/adblock/extension/hide.css"
  run "$repo/tools/adblock-lists" --check-version
  [ "$status" -eq 1 ]
  [[ $output == *"src/adblock/version-sum is not"* ]]
}

@test "--new-version moves the version on to today's date and writes the sum" {
  lists_tree 1
  "$SCRATCH/repo/tools/adblock-lists" --new-version
  local version
  version=$(jq -r .version "$SCRATCH/repo/src/adblock/extension/manifest.json")
  [ "$version" = "$(date -u +%Y.%-m.%-d)" ]
  [ "$(cat "$SCRATCH/repo/src/adblock/version-sum")" = "$("$SCRATCH/repo/tools/adblock-lists" --sum)" ]
  # Again the same day: a fourth number.
  "$SCRATCH/repo/tools/adblock-lists" --new-version
  [ "$(jq -r .version "$SCRATCH/repo/src/adblock/extension/manifest.json")" = "$version.1" ]
  [ "$(stat -c %a "$SCRATCH/repo/src/adblock/extension/manifest.json")" = 644 ]
}

# candidate.yml runs the check before it tags: a candidate never ships lists
# more than three weeks old. In a job that waits for nothing, so it fails in
# seconds; the tag waits for it.
@test "a list last modified more than 21 days ago stops a candidate" {
  local workflow=$REPO_ROOT/.github/workflows/candidate.yml
  job() { awk -v job="$1" '$0 == "  " job ":" { on = 1; next } /^  [a-z-]+:$/ { on = 0 } on' "$workflow"; }
  grep -qxF '        run: tools/adblock-lists --check' <<<"$(job adblock)"
  grep -qxF '        run: tools/adblock-lists --check-version' <<<"$(job adblock)"
  run grep -E '^    needs:' <<<"$(job adblock)"
  [ "$status" -eq 1 ]
  grep -qE '^    needs: \[.*\<adblock\>.*\]$' <<<"$(job tag)"
  lists_tree 20
  run "$SCRATCH/repo/tools/adblock-lists" --check
  [ "$status" -eq 0 ]
  list_modified easyprivacy 22
  run "$SCRATCH/repo/tools/adblock-lists" --check
  [ "$status" -eq 1 ]
  grep -x 'adblock-lists: easyprivacy: more than 21 days old; .*' <<<"$output"
  # A list that says no date is no fresher.
  sed -i '/^! Last modified:/d' "$SCRATCH/repo/src/adblock/lists/easylist.txt"
  run "$SCRATCH/repo/tools/adblock-lists" --check
  [ "$status" -eq 1 ]
  [[ $output == *'easylist.txt has no "! Last modified:" line'* ]]
  # Nor is a date to come.
  list_modified easylist -3
  run "$SCRATCH/repo/tools/adblock-lists" --check
  [ "$status" -eq 1 ]
  [[ $output == *"lists/easylist.txt: last modified "*", after now"* ]]
}

# A check with no lists to look at would pass: a manifest that names none, or
# that jq cannot read, stops it.
@test "the list check stops at a manifest that names no lists" {
  lists_tree 1
  local manifest=$SCRATCH/repo/src/adblock/extension/manifest.json
  jq 'del(.declarative_net_request)' "$MANIFEST" >"$manifest"
  run "$SCRATCH/repo/tools/adblock-lists" --check
  [ "$status" -eq 1 ]
  [[ $output == *"names no rulesets, or is no JSON"* ]]
  echo '{' >"$manifest"
  run "$SCRATCH/repo/tools/adblock-lists" --check
  [ "$status" -eq 1 ]
  [[ $output == *"names no rulesets, or is no JSON"* ]]
}

# A class or id a site gives its own content ("ad", "ads", "banner",
# "sponsored") is not an ad network's: hiding it hides the site's own boxes.
@test "the stylesheet hides only what ad networks' markup names" {
  local css=$REPO_ROOT/src/adblock/extension/hide.css
  run grep -nE '(^|[ ,])[.#](ad|ads|advert|advertisement|banner|sponsor|sponsored|promo)([ ,{:]|$)' "$css"
  [ "$status" -eq 1 ]
  # Hidden for good: display none, which the page's own style cannot undo.
  grep -qF 'display: none !important;' "$css"
}

# The width and height of a PNG, from its header.
png_size() { # file
  [ "$(head -c 8 "$1" | od -An -tx1 | tr -d ' \n')" = 89504e470d0a1a0a ]
  echo "$(od -An -tu1 -j 16 -N 4 "$1" | awk '{print $1 * 16777216 + $2 * 65536 + $3 * 256 + $4}') $(od -An -tu1 -j 20 -N 4 "$1" | awk '{print $1 * 16777216 + $2 * 65536 + $3 * 256 + $4}')"
}

@test "the icons: the pink star for chrome://extensions, and the toolbar's star for each tone, filled and hollow" {
  build "$SCRATCH/out"
  local ext=$SCRATCH/out/extension size path tone
  for size in 16 32 48 128; do
    path=$(jq -r --arg s "$size" '.icons[$s]' "$ext/manifest.json")
    [ "$(png_size "$ext/$path")" = "$size $size" ]
  done
  # The toolbar's star until the service worker knows the toolbar's tone:
  # dark, for Nova's light toolbar.
  [ "$(jq -c '.action.default_icon' "$ext/manifest.json")" = '{"16":"icons/star-dark-16.png","32":"icons/star-dark-32.png"}' ]
  # Every picture background.js may set (blocker.js's starIcon).
  for tone in dark light dark-off light-off; do
    for size in 16 32; do
      [ "$(png_size "$ext/icons/star-$tone-$size.png")" = "$size $size" ]
    done
  done
  grep -qF 'const name = `icons/star-${tone === "dark" ? "light" : "dark"}${off ? "-off" : ""}`;' "$REPO_ROOT/src/adblock/extension/blocker.js"
  # All drawn from Material Design Icons' star-four-points, as Nova's bar.
  grep -qF 'd="M12,1L9,9L1,12L9,15L12,23L15,15L23,12L15,9L12,1Z"' "$REPO_ROOT/src/adblock/extension/star.svg"
}

@test "the star is pinned in the toolbar and opens the menu" {
  build "$SCRATCH/out"
  [ "$(jq -r '.ExtensionSettings[].toolbar_pin' "$SCRATCH/out/policy.json")" = force_pinned ]
  [ "$(jq -r '.action.default_popup' "$SCRATCH/out/extension/manifest.json")" = popup.html ]
  [ -f "$SCRATCH/out/extension/popup.html" ]
  [ "$(jq -r '.background.service_worker' "$SCRATCH/out/extension/manifest.json")" = background.js ]
}

# It runs no script in pages and sends nothing anywhere: no content script
# but stylesheets, in the manifest or put in while Chrome runs, no API that
# sends in its code, and its pages and service worker may connect to nothing
# (tools/adblock-check tries, in Chrome).
@test "the extension runs no script in pages and has no way to send anything" {
  build "$SCRATCH/out"
  local ext=$SCRATCH/out/extension
  [ "$(jq '[.content_scripts[] | select(has("js"))] | length' "$ext/manifest.json")" -eq 0 ]
  # The scripting API puts stylesheets in (insertCSS, content scripts of css
  # alone), never a script: no executeScript, no js in what
  # registerContentScripts or updateContentScripts takes.
  run grep -nE '\bexecuteScript\b|(^|[^A-Za-z0-9_$."'"'"'])js *:|["'"'"']js["'"'"'] *:' "$REPO_ROOT"/src/adblock/extension/*.js
  [ "$status" -eq 1 ]
  run grep -nE '\b(fetch|XMLHttpRequest|WebSocket|EventSource|sendBeacon|importScripts|RTCPeerConnection|WebTransport)\b' \
    "$REPO_ROOT"/src/adblock/extension/*.js "$REPO_ROOT"/src/adblock/extension/*.html
  [ "$status" -eq 1 ]
  local csp
  csp=$(jq -r '.content_security_policy.extension_pages' "$ext/manifest.json")
  [[ "; $csp;" == *"; connect-src 'none';"* ]]
  [[ "; $csp;" == *"; default-src 'self';"* ]]
  # Only the permissions it uses: no tabs (the host permissions show it a
  # page's address), no cookies, no history, no downloads.
  [ "$(jq -c '.permissions' "$ext/manifest.json")" = '["declarativeNetRequest","scripting","storage","webNavigation","webRequest"]' ]
  [ "$(jq -c '.host_permissions' "$ext/manifest.json")" = '["<all_urls>"]' ]
}

# The switch for one site goes by the site of the page, never a frame's own
# (tools/adblock-check shows it in Chrome): its rule is on pages alone, and
# Chrome takes it for their frame trees; its sheet is registered on pages
# alone, and the service worker puts it in each frame of such a page.
@test "the switch for one site goes by the page's site, and its frames follow" {
  grep -qF 'condition: { requestDomains: sites, resourceTypes: ["main_frame"] } }' "$REPO_ROOT/src/adblock/extension/blocker.js"
  grep -qF 'allFrames: false, runAt: "document_start",' "$REPO_ROOT/src/adblock/extension/blocker.js"
  grep -qF 'files: ["off.css"] })' "$REPO_ROOT/src/adblock/extension/background.js"
}

@test "every hiding sheet is wrapped in a query on the property off.css sets, a name of each version's" {
  build "$SCRATCH/out"
  local ext=$SCRATCH/out/extension name
  name=$(sed -n 's/^:root { \(--nova-off-[0-9a-f]\{12\}\): 1 !important; }$/\1/p' "$ext/off.css")
  [ -n "$name" ]
  local sheet
  for sheet in generic sites/one.example; do
    [ "$(sed -n 1p "$ext/hiding/$sheet.css")" = "@container not style($name: 1) {" ]
    [ "$(tail -n 1 "$ext/hiding/$sheet.css")" = "}" ]
  done
  [ "$(sed -n 2p "$ext/hiding/generic.css")" = '.ad-banner{display:none!important}' ]
  # The switch registers off.css by that file name (blocker.js).
  grep -qF 'css: ["off.css"]' "$REPO_ROOT/src/adblock/extension/blocker.js"
  # Another version, another name.
  mkdir -p "$SCRATCH/tree"
  cp -r "$REPO_ROOT/src/adblock" "$SCRATCH/tree/"
  jq '.version = "2000.1.1"' "$MANIFEST" >"$SCRATCH/tree/adblock/extension/manifest.json"
  "$SCRATCH/tree/adblock/build" "$SCRATCH/other" 2>"$SCRATCH/build.log"
  [ -n "$(sed -n 's/^:root { \(--nova-off-[0-9a-f]\{12\}\): 1.*/\1/p' "$SCRATCH/other/extension/off.css")" ]
  ! grep -qF -- "$name" "$SCRATCH/other/extension/off.css"
}

# hiding.json as nova-adblock-rules may write it, beside rules/: as many
# entries as it writes at most (MAX_ENTRIES, src/hiding.rs, whose own test
# shows it stops past them), with globs. All go into the manifest, each
# sheet wrapped.
@test "hiding.json from nova-adblock-rules: as many entries as it may write go in, wrapped" {
  ENTRIES=$(sed -n 's/^pub const MAX_ENTRIES: usize = \([0-9]\{1,\}\);$/\1/p' "$REPO_ROOT/src/adblock/src/hiding.rs")
  ((ENTRIES >= 100))
  export ENTRIES
  # The stub, writing <ENTRIES> sheets in place of its own, each on a site
  # of its own.
  cat >>"$CARGO_TARGET_DIR/release/nova-adblock-rules" <<'EOF'
mkdir -p "$out/../hiding"
for ((i = 0; i < ENTRIES; i++)); do
  echo ".s$i-ad { display: none !important; }" >"$out/../hiding/s$i.css"
done
jq -n --argjson n "$ENTRIES" '[range($n) | {css: ["hiding/s\(.).css"], matches: ["*://*.s\(.).example/*"],
  exclude_matches: [], exclude_globs: ["*://s\(.).example.*/x*"], all_frames: true,
  match_origin_as_fallback: true, run_at: "document_start"}]' >"$out/../hiding.json"
EOF
  build "$SCRATCH/out"
  local ext=$SCRATCH/out/extension name
  [ "$(jq '.content_scripts | length' "$ext/manifest.json")" -eq "$ENTRIES" ]
  [ "$(jq -r ".content_scripts[$((ENTRIES - 1))].exclude_globs[0]" "$ext/manifest.json")" = "*://s$((ENTRIES - 1)).example.*/x*" ]
  name=$(sed -n 's/^:root { \(--nova-off-[0-9a-f]\{12\}\): 1.*/\1/p' "$ext/off.css")
  [ "$(grep -l "^@container not style($name: 1) {$" "$ext"/hiding/s*.css | wc -l)" -eq "$ENTRIES" ]
}

@test "a list rule as high as the switch for one site stops the build" {
  sed -i 's/{"id":1,"priority":1,/{"id":1,"priority":1000000,/' "$CARGO_TARGET_DIR/release/nova-adblock-rules"
  run build "$SCRATCH/out"
  [ "$status" -ne 0 ]
  grep -qF 'which the switch for one site (priority 1000000) would not override' "$SCRATCH/build.log"
}
