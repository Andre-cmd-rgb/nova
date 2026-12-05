#!/usr/bin/env bats

# Commons/picture-copy.sh, the one copy of a picture another program names
# (Commons/Pictures.qml, notifications' files.sh): a regular file alone,
# looked at without opening it and opened without waiting, 5 MiB at most
# read within 1 s, a copy taking its place only whole, the user's alone to
# read; a pipe, a link to one, a device, a file under a lease and a file too big
# get none, at once, and the jobs after them run. A copy is of a picture
# that names no other file: a PNG, a JPEG, a GIF, a WebP or an XPM as it
# is, anything else drawn as a PNG by librsvg from its standard input (an
# SVG, which Qt would let name a pipe), or none. A player's cover at an
# https address is fetched into such a copy, from an address on the
# internet alone, 1 MiB at most within 3 s, following no redirect, and not
# on a metered connection, nor one NetworkManager says nothing of: checked
# against a server of the test's own on 127.0.0.1, with a certificate of
# its own, which curl is told to trust (CURL_CA_BUNDLE) and the script, in
# its source tree alone, to take (NOVA_PICTURE_TEST_ADDRESS), and no
# network.

load ../test_helper

script=$REPO_ROOT/src/shell/Commons/picture-copy.sh

# A PNG of one pixel.
png='iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='

teardown() {
  [[ -z ${server:-} ]] || kill "$server" 2>/dev/null || true
  [[ -z ${holder:-} ]] || kill "$holder" 2>/dev/null || true
  teardown_scratch
}

setup() {
  setup_scratch
  local s=$SCRATCH/sent
  mkdir -p "$s" "$SCRATCH/icons" "$SCRATCH/out"
  base64 -d <<<"$png" >"$s/real.png"
  mkfifo "$s/pipe.png"
  ln -s "$s/pipe.png" "$s/link.png"
  { base64 -d <<<"$png"; head -c 5242881 /dev/zero; } | head -c 5242881 >"$s/big.png"
  { base64 -d <<<"$png"; head -c 5242880 /dev/zero; } | head -c 5242880 >"$s/most.png"
  # An SVG whose picture is the pipe, which Qt's SVG reader would open.
  printf '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="16" height="16"><rect width="16" height="16" fill="red"/><image width="16" height="16" xlink:href="%s"/></svg>\n' \
    "$s/pipe.png" >"$s/naming.svg"
}

# Whether <1> is a PNG, <2> px wide at most.
is_png() {
  [ "$(head -c 8 "$1" | od -An -tx1 | tr -d ' \n')" = 89504e470d0a1a0a ]
  (($(od -An -tu1 -j 16 -N 4 "$1" | awk '{ print $1 * 16777216 + $2 * 65536 + $3 * 256 + $4 }') <= ${2:-512}))
}

@test "a regular file that is a picture is copied, and a pipe, a link to one, a device, a file too big or none is not" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  SECONDS=0
  run bash "$script" file "$s/real.png" "$o/1" file "$s/pipe.png" "$o/2" file "$s/link.png" "$o/3" \
    file /dev/zero "$o/4" file "$s/big.png" "$o/5" file "$s/most.png" "$o/6" file "$s/gone.png" "$o/7"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok no no no no ok no)" ]
  # The pipe was never opened: no writer came, and nothing waited for one.
  ((SECONDS < 3))
  cmp "$o/1" "$s/real.png"
  [ "$(stat -c%s "$o/6")" -eq 5242880 ]
  # Nothing left of the jobs: no part of a copy, no folder of one.
  run ls -A "$o"
  [ "$output" = "$(printf '%s\n' 1 6)" ]
}

@test "a copy is of what was opened, and nothing waits: a pipe with a writer, a device and a file under a lease get none" {
  local s=$SCRATCH/sent
  open() { bash -c 'source "$1"; shift; timeout 10 python3 -I -c "$PICTURE_OPEN" "$@"' _ "$script" "$@"; }
  # A pipe with a writer, which an open would not wait on: looked at, it is
  # no regular file, and nothing reads it.
  exec 4<>"$s/pipe.png"
  printf 'PNG' >&4
  run open "$SCRATCH/out/x" 10 "$s/pipe.png"
  [ "$status" -eq 1 ]
  run open "$SCRATCH/out/y" 10 /dev/zero
  [ "$status" -eq 1 ]
  [ ! -e "$SCRATCH/out/x" ]
  [ ! -e "$SCRATCH/out/y" ]
  run timeout 5 head -c 3 <&4
  exec 4<&-
  [ "$output" = PNG ]
  # A file another program holds a write lease on, which a plain open would
  # wait on for 45 s, the lease's break time.
  cp "$s/real.png" "$s/leased.png"
  python3 -I -c '
import fcntl, os, signal, sys, time
fd = os.open(sys.argv[1], os.O_RDWR)
fcntl.fcntl(fd, fcntl.F_SETLEASE, fcntl.F_WRLCK)
signal.signal(signal.SIGIO, lambda *a: None)
open(sys.argv[2], "w").close()
time.sleep(60)' "$s/leased.png" "$SCRATCH/held" &
  holder=$!
  local i
  for ((i = 0; i < 100; i++)); do
    [[ -e $SCRATCH/held ]] && break
    sleep 0.1
  done
  [ -e "$SCRATCH/held" ]
  local began=$EPOCHREALTIME
  run bash "$script" file "$s/leased.png" "$SCRATCH/out/z" file "$s/real.png" "$SCRATCH/out/w"
  [ "$output" = "$(printf '%s\n' no ok)" ]
  # Refused at once, not at the end of the copy's second.
  (((${EPOCHREALTIME/./} - ${began/./}) / 1000 < 800))
  # A regular file, and the first of several that is one.
  run open "$SCRATCH/out/v" 100 "$s/gone.png" "$s/pipe.png" "$s/real.png"
  [ "$status" -eq 0 ]
  cmp "$SCRATCH/out/v" "$s/real.png"
  # Its copy is made new: a link left where it goes is not followed.
  ln -s "$SCRATCH/elsewhere" "$SCRATCH/out/u"
  run open "$SCRATCH/out/u" 100 "$s/real.png"
  [ "$status" -ne 0 ]
  [ ! -e "$SCRATCH/elsewhere" ]
}

@test "an SVG is drawn as a PNG, never opening a file it names, and what is no picture gets no copy" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  cp "$s/naming.svg" "$s/svg-named.png"
  gzip -c "$s/naming.svg" >"$s/naming.svgz"
  printf '<svg xmlns="http://www.w3.org/2000/svg" width="100000" height="50000"/>\n' >"$s/huge.svg"
  printf 'not a picture\n' >"$s/words.png"
  printf '/* XPM */\nstatic char *x[] = { "1 1 1 1", "a c #ff0000", "a" };\n' >"$s/old.xpm"
  SECONDS=0
  run bash "$script" file "$s/naming.svg" "$o/1" file "$s/svg-named.png" "$o/2" file "$s/naming.svgz" "$o/3" \
    file "$s/huge.svg" "$o/4" file "$s/words.png" "$o/5" file "$s/old.xpm" "$o/6"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok ok ok ok no ok)" ]
  # The pipe was never opened: rsvg-convert would have waited on it.
  ((SECONDS < 3))
  is_png "$o/1"
  is_png "$o/2"
  is_png "$o/3"
  is_png "$o/4"
  cmp "$o/6" "$s/old.xpm"
  [ "$(bash -c 'source "$1"; picture_type "$2"' _ "$script" "$o/6")" = xpm ]
}

# A PNG of noise, <2> by <3>, at <1>: as big as its pixels, 3 bytes each.
noise() {
  python3 -I -c '
import os, struct, sys, zlib
w, h = int(sys.argv[2]), int(sys.argv[3])
def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
rows = b"".join(b"\0" + os.urandom(w * 3) for _ in range(h))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 0)) + chunk(b"IEND", b""))' "$@"
}

# <1>'s width and height, a PNG's, by its header.
png_size() {
  od -An -tu1 -j 16 -N 8 "$1" | awk '{ print $1 * 16777216 + $2 * 65536 + $3 * 256 + $4, $5 * 16777216 + $6 * 65536 + $7 * 256 + $8 }'
}

@test "a thumbnail is kept as it is when small, drawn smaller when not, and a pipe, an SVG's pipe or a file past 64 MiB gets none" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  noise "$s/photo.png" 600 400
  noise "$s/wide.png" 300 100
  cp "$s/naming.svg" "$s/drawn.png"
  truncate -s 67108865 "$s/huge.png"
  printf '\x89PNG\r\n\x1a\n' | dd of="$s/huge.png" conv=notrunc status=none
  SECONDS=0
  run bash "$script" thumb 64 "$s/real.png" "$o/1" thumb 64 "$s/photo.png" "$o/2" thumb 64 "$s/naming.svg" "$o/3" \
    thumb 64 "$s/drawn.png" "$o/4" thumb 64 "$s/pipe.png" "$o/5" thumb 64 "$s/link.png" "$o/6" thumb 64 "$s/huge.png" "$o/7" \
    thumb 1000 "$s/photo.png" "$o/8" thumb 0 "$s/real.png" "$o/9" thumb 5000 "$s/real.png" "$o/10" thumb x "$s/real.png" "$o/11"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok ok ok ok no no no ok no no no)" ]
  # The pipe was never opened, nor the one the SVG names.
  ((SECONDS < 5))
  # A small picture as it is; a photo of 720 KB drawn 64 px wide, at its
  # proportions; an SVG, whatever its name, drawn as a PNG; the photo kept
  # as it is where a thumbnail of 1000 px would be bigger.
  cmp "$o/1" "$s/real.png"
  [ "$(png_size "$o/2")" = "64 43" ]
  is_png "$o/3" 64
  is_png "$o/4" 64
  cmp "$o/8" "$s/photo.png"
  run ls -A "$o"
  [ "$output" = "$(printf '%s\n' 1 2 3 4 8)" ]
}

@test "Quick Look's copy of a photo up to its room squared in bytes is the photo itself" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  # 6.3 MB, past the 5 MiB a file job keeps, under a room of 3000 px
  # squared: Qt decodes it at the room's size sooner than librsvg would
  # draw it, so it is kept as it is. A room of 2000 px is smaller: drawn.
  noise "$s/photo.png" 1500 1400
  run bash "$script" thumb 3000 "$s/photo.png" "$o/1" thumb 2000 "$s/photo.png" "$o/2"
  [ "$output" = "$(printf '%s\n' ok ok)" ]
  cmp "$o/1" "$s/photo.png"
  [ "$(png_size "$o/2")" = "1500 1400" ]
  run cmp -s "$o/2" "$s/photo.png"
  [ "$status" -ne 0 ]
}

@test "a thumbnail drawn smaller is turned as the camera says" {
  local s=$SCRATCH/sent o=$SCRATCH/out turn
  # A JPEG of 400 by 200, black with its left quarter white, said by its
  # EXIF to be turned (1 as it is, 3 upside down, 6 a quarter clockwise, 8
  # a quarter back), past 256 KiB so that it is drawn.
  (cd "$s" && vips black black.v 400 200 --bands 3 && vips draw_rect black.v 255 0 0 100 200 --fill && vips copy black.v plain.jpg) 2>/dev/null
  python3 -I -c '
import struct, sys
plain = open(sys.argv[1] + "/plain.jpg", "rb").read()
for turn in (1, 3, 6, 8):
    tiff = b"II*\x00\x08\x00\x00\x00" + struct.pack("<H", 1) + struct.pack("<HHIHH", 0x0112, 3, 1, turn, 0) + b"\x00" * 4
    app1 = b"Exif\x00\x00" + tiff
    with open("%s/turned-%d.jpg" % (sys.argv[1], turn), "wb") as out:
        out.write(plain[:2] + b"\xff\xe1" + struct.pack(">H", len(app1) + 2) + app1 + plain[2:] + b"\x00" * 300000)
' "$s"
  run bash -c 'source "$1"; for turn in 1 3 6 8; do python3 -I -c "$PICTURE_SIZE" "$2/turned-$turn.jpg"; done' _ "$script" "$s"
  [ "$output" = "$(printf '%s\n' '400 200 1' '400 200 3' '400 200 6' '400 200 8')" ]
  for turn in 1 3 6 8; do
    run bash "$script" thumb 64 "$s/turned-$turn.jpg" "$o/$turn"
    [ "$output" = ok ]
  done
  [ "$(png_size "$o/1") $(png_size "$o/3") $(png_size "$o/6") $(png_size "$o/8")" = "64 32 64 32 32 64 32 64" ]
  # Where the white quarter is: left, right, top, bottom.
  white() { vips getpoint "$1" "$2" "$3" 2>/dev/null | awk '{ print ($1 > 200) ? "white" : "black" }'; }
  [ "$(white "$o/1" 4 16) $(white "$o/1" 60 16)" = "white black" ]
  [ "$(white "$o/3" 4 16) $(white "$o/3" 60 16)" = "black white" ]
  [ "$(white "$o/6" 16 4) $(white "$o/6" 16 60)" = "white black" ]
  [ "$(white "$o/8" 16 4) $(white "$o/8" 16 60)" = "black white" ]
}

@test "the copies are the user's alone to read, of a file all may read and of a key through a link" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  chmod 644 "$s/real.png"
  cp "$s/real.png" "$s/key"
  chmod 600 "$s/key"
  ln -s "$s/key" "$s/key.png"
  rmdir "$o"
  run bash -c 'umask 022; bash "$@"' _ "$script" clear "$o" file "$s/real.png" "$o/1" file "$s/key.png" "$o/2" file "$s/naming.svg" "$o/3"
  [ "$output" = "$(printf '%s\n' ok ok ok)" ]
  [ "$(stat -c %a "$o" "$o/1" "$o/2" "$o/3" | paste -sd ' ')" = "700 600 600 600" ]
  # Sourced, as files.sh does, under the caller's umask.
  run bash -c 'umask 022; source "$1"; copy "$2" "$3"' _ "$script" "$s/real.png" "$o/4"
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$o/4")" = 600 ]
}

@test "an app's icon is found in its folders as Quickshell looks, by a plain name alone" {
  local i=$SCRATCH/icons o=$SCRATCH/out
  cp "$SCRATCH/sent/real.png" "$i/app"
  cp "$SCRATCH/sent/naming.svg" "$i/other.svg"
  mkfifo "$i/piped.png"
  cp "$SCRATCH/sent/real.png" "$i/piped.svg"
  cp "$SCRATCH/sent/real.png" "$SCRATCH/sent/escape.png"
  run bash "$script" icon "/nowhere:$i" app "$o/1" icon "$i" other "$o/2" icon "$i" piped "$o/3" \
    icon "$i" ../sent/escape "$o/4" icon "relative:$i" missing "$o/5"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok ok ok no no)" ]
  cmp "$o/1" "$i/app"
  is_png "$o/2"
  cmp "$o/3" "$i/piped.svg"
}

@test "the first run empties the folder, and a copy no longer kept goes" {
  local o=$SCRATCH/out
  printf 'old' >"$o/9"
  mkdir "$o/.copy.left"
  printf 'old' >"$o/.copy.left/read"
  run bash "$script" clear "$o" file "$SCRATCH/sent/real.png" "$o/1" drop "$o/1"
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  run ls -A "$o"
  [ "$output" = "" ]
}

@test "files.sh copies a notification's pictures with it" {
  run grep -c 'Commons/picture-copy.sh' "$REPO_ROOT/src/shell/plugins/notifications/files.sh"
  [ "$output" -ge 1 ]
  run bash -c 'source "$1"; declare -F copy picture_type' _ "$script"
  [ "$status" -eq 0 ]
}

@test "files.sh's sweep leaves a notification's copies the user's alone, each a picture that names no file" {
  local n=$SCRATCH/notifications
  local i=$n/images
  mkdir -p "$n/history" "$i/.copy.left"
  chmod 755 "$i"
  cp "$SCRATCH/sent/real.png" "$i/1-2-image"
  chmod 644 "$i/1-2-image"
  # Kept by a Nova before: an SVG as it was sent, and a copy cut short.
  cp "$SCRATCH/sent/naming.svg" "$i/1-2-appIcon"
  printf 'x' >"$i/.copy.left/read"
  printf 'x' >"$i/1-2-image.tmp"
  printf '{}\n' >"$n/1-2.json"
  run bash "$REPO_ROOT/src/shell/plugins/notifications/files.sh" sweep "$n" "$n/history" "$i" ""
  [ "$status" -eq 0 ]
  [ "$(ls -A "$i")" = 1-2-image ]
  [ "$(stat -c %a "$i" "$i/1-2-image" | paste -sd ' ')" = "700 600" ]
}

@test "only an address on the internet is fetched from: not this computer's, a private network's, nor one inside another" {
  run bash -c 'source "$1"; for host in "${@:2}"; do python3 -I -c "$PICTURE_PUBLIC" "$host" 443 || echo "no $host"; done' _ "$script" \
    127.0.0.1 ::1 0.0.0.0 10.1.2.3 172.16.0.1 192.168.1.1 169.254.169.254 100.64.0.1 fd00::1 fe80::1 \
    ::ffff:127.0.0.1 64:ff9b::7f00:1 192.0.2.1 224.0.0.251 233.252.0.1 ff0e::1 fec0::1 ::8.8.8.8 ::7f00:1 \
    ::ffff:0:127.0.0.1 ::ffff:0:8.8.8.8 8.8.8.8 2606:4700:4700::1111 ::ffff:8.8.8.8
  [ "$output" = "$(printf '%s\n' 'no 127.0.0.1' 'no ::1' 'no 0.0.0.0' 'no 10.1.2.3' 'no 172.16.0.1' 'no 192.168.1.1' \
    'no 169.254.169.254' 'no 100.64.0.1' 'no fd00::1' 'no fe80::1' 'no ::ffff:127.0.0.1' 'no 64:ff9b::7f00:1' 'no 192.0.2.1' \
    'no 224.0.0.251' 'no 233.252.0.1' 'no ff0e::1' 'no fec0::1' 'no ::8.8.8.8' 'no ::7f00:1' \
    'no ::ffff:0:127.0.0.1' 'no ::ffff:0:8.8.8.8' 8.8.8.8 2606:4700:4700::1111 ::ffff:8.8.8.8)" ]
}

# A server on 127.0.0.1, https on $https and plain http on $http, with a
# certificate of its own: a picture (/good.png), an SVG naming a pipe
# (/naming.svg), a redirect to the picture by https (/moved), by http
# (/to-http) and to a file:// (/to-file), a picture that says it is 1.5 MiB
# (/big) and one that says nothing of its size and goes on (/endless, 64
# MiB of chunks, unless the client lets go first, which the server notes),
# a page that is no picture (/page), one that starts a picture and then
# waits 10 s (/slow), and a 404 (/gone). Every answer says its length or
# comes in chunks: a body that ends with the connection is one that TLS
# says was cut short. The machine's own network has no say: no proxy, and
# busctl a stand-in that says the connection is not metered.
serve() {
  local s=$SCRATCH/server
  mkdir -p "$s"
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 -subj /CN=127.0.0.1 \
    -addext subjectAltName=IP:127.0.0.1 -keyout "$s/key.pem" -out "$s/cert.pem" 2>/dev/null
  base64 -d <<<"$png" >"$s/good.png"
  cp "$SCRATCH/sent/naming.svg" "$s/naming.svg"
  cat >"$s/server.py" <<'PY'
import http.server, os, ssl, sys, threading, time

folder = sys.argv[1]
png = open(os.path.join(folder, "good.png"), "rb").read()
svg = open(os.path.join(folder, "naming.svg"), "rb").read()

def note(line):
    with open(os.path.join(folder, "asked"), "a") as log:
        log.write(line + "\n")

class Answer(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        note(self.path)

    def send(self, code, body=b"", headers=(), length=None):
        self.send_response(code)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body) if length is None else length))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/good.png":
            self.send(200, png, [("Content-Type", "image/png")])
        elif self.path == "/naming.svg":
            self.send(200, svg, [("Content-Type", "image/svg+xml")])
        elif self.path == "/moved":
            self.send(302, png, [("Location", "/good.png")])
        elif self.path == "/to-http":
            self.send(302, headers=[("Location", "http://127.0.0.1:%d/good.png" % plain.server_address[1])])
        elif self.path == "/to-file":
            self.send(302, headers=[("Location", "file://" + os.path.join(folder, "good.png"))])
        elif self.path == "/big":
            self.send(200, png + b"\0" * (3 << 19), [("Content-Type", "image/png")])
        elif self.path == "/endless":
            self.send_response(200)
            self.send_header("Content-Type", "image/png")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            try:
                for chunk in [png] + [b"\0" * 65536] * 1024:
                    self.wfile.write(b"%x\r\n%s\r\n" % (len(chunk), chunk))
                self.wfile.write(b"0\r\n\r\n")
                note("/endless sent whole")
            except OSError:
                note("/endless let go")
        elif self.path == "/page":
            self.send(200, b"<html>not a picture</html>", [("Content-Type", "image/png")])
        elif self.path == "/slow":
            self.send(200, png[:8], [("Content-Type", "image/png")], length=len(png))
            self.wfile.flush()
            time.sleep(10)
            self.wfile.write(png[8:])
        else:
            self.send(404)

class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

secure = Server(("127.0.0.1", 0), Answer)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(os.path.join(folder, "cert.pem"), os.path.join(folder, "key.pem"))
secure.socket = context.wrap_socket(secure.socket, server_side=True)
plain = Server(("127.0.0.1", 0), Answer)
threading.Thread(target=plain.serve_forever, daemon=True).start()
with open(os.path.join(folder, "ports.tmp"), "w") as ports:
    ports.write("%d %d\n" % (secure.server_address[1], plain.server_address[1]))
os.rename(os.path.join(folder, "ports.tmp"), os.path.join(folder, "ports"))
secure.serve_forever()
PY
  python3 -I "$s/server.py" "$s" &
  server=$!
  local i
  for ((i = 0; i < 100; i++)); do
    [[ -f $s/ports ]] && break
    sleep 0.1
  done
  read -r https http <"$s/ports"
  export CURL_CA_BUNDLE=$s/cert.pem NOVA_PICTURE_TEST_ADDRESS=127.0.0.1
  export DBUS_SYSTEM_BUS_ADDRESS=unix:path=/nonexistent/nova-test-system-bus
  mkdir -p "$SCRATCH/bin"
  printf '#!/bin/sh\necho "u 2"\n' >"$SCRATCH/bin/busctl"
  chmod +x "$SCRATCH/bin/busctl"
  export PATH=$SCRATCH/bin:$PATH
  unset https_proxy HTTPS_PROXY http_proxy HTTP_PROXY all_proxy ALL_PROXY
}

# How many times the server was asked for <path>.
asked() {
  [[ -f $SCRATCH/server/asked ]] || { echo 0; return; }
  grep -cx -- "$1" "$SCRATCH/server/asked" || true
}

@test "a cover at an https address is fetched into a copy of its own, when it is a picture, following no redirect" {
  serve
  local u=https://127.0.0.1:$https o=$SCRATCH/out
  run bash -c 'umask 022; bash "$@"' _ "$script" web "$u/good.png" "$o/1" web "$u/naming.svg" "$o/2" \
    web "$u/moved" "$o/3" web "http://127.0.0.1:$http/good.png" "$o/4" web "$u/to-http" "$o/5" web "$u/to-file" "$o/6" \
    web "$u/page" "$o/7" web "$u/gone" "$o/8" web "file://$SCRATCH/server/good.png" "$o/9" \
    web "https://user@127.0.0.1:$https/good.png" "$o/10"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok ok no no no no no no no no)" ]
  cmp "$o/1" "$SCRATCH/server/good.png"
  is_png "$o/2"
  [ "$(stat -c %a "$o/1" "$o/2" | paste -sd ' ')" = "600 600" ]
  run ls -A "$o"
  [ "$output" = "$(printf '%s\n' 1 2)" ]
  # The picture was asked for once, by https: no redirect was followed to
  # it, by https or by http, and the address by http never asked.
  [ "$(asked /good.png)" -eq 1 ]
  [ "$(asked /moved)" -eq 1 ]
}

@test "a cover bigger than 1 MiB is refused, said or not, and one that does not come within 3 s" {
  serve
  local u=https://127.0.0.1:$https o=$SCRATCH/out began took
  run bash "$script" web "$u/big" "$o/1" web "$u/endless" "$o/2"
  [ "$output" = "$(printf '%s\n' no no)" ]
  # curl let go of the endless one at 1 MiB: it never read the 64 MiB.
  [ "$(asked '/endless let go')" -eq 1 ]
  began=$EPOCHREALTIME
  run bash "$script" web "$u/slow" "$o/3" web "$u/good.png" "$o/4"
  took=$(((${EPOCHREALTIME/./} - ${began/./}) / 1000))
  [ "$output" = "$(printf '%s\n' no ok)" ]
  # Cut at 3 s, not at the 10 s the server would take.
  ((took >= 2900 && took < 6000))
  run ls -A "$o"
  [ "$output" = 4 ]
}

@test "a cover is not fetched from this computer's own address, nor on a metered connection" {
  serve
  local o=$SCRATCH/out
  # Without the test's word, its own server is this computer's.
  run env -u NOVA_PICTURE_TEST_ADDRESS bash "$script" web "https://127.0.0.1:$https/good.png" "$o/1" \
    web "https://localhost:$https/good.png" "$o/2" web "https://[::1]:$https/good.png" "$o/3"
  [ "$output" = "$(printf '%s\n' no no no)" ]
  # NetworkManager says the connection is metered, or says nothing.
  printf '#!/bin/sh\necho "u 1"\n' >"$SCRATCH/bin/busctl"
  run bash "$script" web "https://127.0.0.1:$https/good.png" "$o/4"
  [ "$output" = no ]
  printf '#!/bin/sh\nexit 1\n' >"$SCRATCH/bin/busctl"
  run bash "$script" web "https://127.0.0.1:$https/good.png" "$o/5"
  [ "$output" = no ]
  [ "$(asked /good.png)" -eq 0 ]
  # The test's word is taken by the script in its source tree alone: a copy
  # of it elsewhere, as installed, fetches nothing from this computer.
  printf '#!/bin/sh\necho "u 2"\n' >"$SCRATCH/bin/busctl"
  mkdir -p "$SCRATCH/installed/Commons"
  cp "$script" "$SCRATCH/installed/Commons/"
  run bash "$SCRATCH/installed/Commons/picture-copy.sh" web "https://127.0.0.1:$https/good.png" "$o/6"
  [ "$output" = no ]
  [ "$(asked /good.png)" -eq 0 ]
  run ls -A "$o"
  [ "$output" = "" ]
}

@test "python and librsvg read and draw with their memory capped, and dump no core" {
  local s=$SCRATCH/sent o=$SCRATCH/out cmd
  # Stand-ins that note the limits they run under, then run the real one.
  mkdir -p "$SCRATCH/bin"
  for cmd in python3 rsvg-convert; do
    cat >"$SCRATCH/bin/$cmd" <<STUB
#!/bin/sh
{ printf '%s ' $cmd; awk '/^Max (core file size|address space)/ { printf "%s ", \$(NF-2) }' /proc/self/limits; echo; } >>"$SCRATCH/limits"
exec /usr/bin/$cmd "\$@"
STUB
    chmod +x "$SCRATCH/bin/$cmd"
  done
  noise "$s/photo.png" 600 400
  # An SVG whose pattern, drawn, would take some 3 GB.
  printf '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1" width="512" height="512"><pattern id="p" patternUnits="userSpaceOnUse" width="60" height="60"><rect width="60" height="60" fill="red"/></pattern><rect width="1" height="1" fill="url(#p)"/></svg>\n' >"$s/pattern.svg"
  run env PATH="$SCRATCH/bin:$PATH" bash "$script" file "$s/real.png" "$o/1" file "$s/naming.svg" "$o/2" thumb 64 "$s/photo.png" "$o/3" \
    file "$s/pattern.svg" "$o/4"
  [ "$output" = "$(printf '%s\n' ok ok ok no)" ]
  # Every run of either was capped: python at 256 MiB, librsvg at 1 GiB.
  run sort -u "$SCRATCH/limits"
  [ "$output" = "$(printf '%s\n' 'python3 0 268435456 ' 'rsvg-convert 0 1073741824 ')" ]
}

@test "a cover is fetched past any proxy, straight from the address looked up" {
  serve
  # A proxy that is not there: curl, sent to it, would get no cover, and a
  # proxy that is would be sent the host's name to look up as it pleases.
  run env https_proxy=http://127.0.0.1:1 HTTPS_PROXY=http://127.0.0.1:1 ALL_PROXY=http://127.0.0.1:1 all_proxy=http://127.0.0.1:1 \
    bash "$script" web "https://127.0.0.1:$https/good.png" "$SCRATCH/out/1"
  [ "$output" = ok ]
  [ "$(asked /good.png)" -eq 1 ]
}

@test "a decoder that will not end when told is killed a second later" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  mkdir -p "$SCRATCH/bin"
  # librsvg as one that ignores SIGTERM.
  printf '#!/bin/sh\ntrap "" TERM\nwhile :; do /usr/bin/sleep 1; done\n' >"$SCRATCH/bin/rsvg-convert"
  chmod +x "$SCRATCH/bin/rsvg-convert"
  SECONDS=0
  run timeout -k 1 20 env PATH="$SCRATCH/bin:$PATH" bash "$script" file "$s/naming.svg" "$o/1" file "$s/real.png" "$o/2"
  [ "$output" = "$(printf '%s\n' no ok)" ]
  ((SECONDS < 5))
}
