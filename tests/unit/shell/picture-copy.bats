#!/usr/bin/env bats

# Commons/picture-copy.sh, the one copy of a picture another program names
# (Commons/Pictures.qml, notifications' files.sh): a regular file alone, by
# what was opened, 5 MiB at most within 1 s, a copy taking its place only
# whole, the user's alone to read; a pipe, a link to one, a device and a
# file too big get none, at once, and the jobs after them run. A player's
# cover at an https address is fetched into such a copy, by https alone,
# 5 MiB at most within 3 s, when it is a picture: checked against a server
# of the test's own on 127.0.0.1, with a certificate of its own, which curl
# is told to trust (CURL_CA_BUNDLE), and no network.

load ../test_helper

script=$REPO_ROOT/src/shell/Commons/picture-copy.sh

teardown() {
  [[ -z ${server:-} ]] || kill "$server" 2>/dev/null || true
  teardown_scratch
}

setup() {
  setup_scratch
  mkdir -p "$SCRATCH/sent" "$SCRATCH/icons" "$SCRATCH/out"
  printf 'PNG' >"$SCRATCH/sent/real.png"
  mkfifo "$SCRATCH/sent/pipe.png"
  ln -s "$SCRATCH/sent/pipe.png" "$SCRATCH/sent/link.png"
  head -c 5242881 /dev/zero >"$SCRATCH/sent/big.png"
  head -c 5242880 /dev/zero >"$SCRATCH/sent/most.png"
}

@test "a regular file is copied, and a pipe, a link to one, a device, a file too big or none is not" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  SECONDS=0
  run bash "$script" file "$s/real.png" "$o/1" file "$s/pipe.png" "$o/2" file "$s/link.png" "$o/3" \
    file /dev/zero "$o/4" file "$s/big.png" "$o/5" file "$s/most.png" "$o/6" file "$s/gone.png" "$o/7"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok no no no no ok no)" ]
  # The pipe was never opened: no writer came, and nothing waited for one.
  ((SECONDS < 3))
  [ "$(cat "$o/1")" = PNG ]
  [ "$(stat -c%s "$o/6")" -eq 5242880 ]
  run ls -A "$o"
  [ "$output" = "$(printf '%s\n' 1 6)" ]
}

@test "a copy is of what was opened: one that turns out a pipe or a device gets none" {
  # What a file swapped between the look and the open meets: the read of
  # what was opened, given a pipe with a writer (which opens at once) and a
  # device, reads none of either.
  local pipe=$SCRATCH/sent/pipe.png
  exec 4<>"$pipe"
  printf 'PNG' >&4
  run timeout 10 bash -c 'source "$1"; bash -c "$PICTURE_READ" _ "$2" "$3" 10' _ "$script" "$pipe" "$SCRATCH/out/x"
  [ "$status" -eq 1 ]
  [ ! -s "$SCRATCH/out/x" ]
  run timeout 10 bash -c 'source "$1"; bash -c "$PICTURE_READ" _ /dev/zero "$2" 10' _ "$script" "$SCRATCH/out/y"
  [ "$status" -eq 1 ]
  [ ! -s "$SCRATCH/out/y" ]
  # The pipe still holds what was written: nothing read it.
  run timeout 5 head -c 3 <&4
  exec 4<&-
  [ "$output" = PNG ]
  # A regular file is read.
  run bash -c 'source "$1"; bash -c "$PICTURE_READ" _ "$2" "$3" 10' _ "$script" "$SCRATCH/sent/real.png" "$SCRATCH/out/z"
  [ "$status" -eq 0 ]
  [ "$(cat "$SCRATCH/out/z")" = PNG ]
}

@test "the copies are the user's alone to read, of a file all may read and of a key through a link" {
  local s=$SCRATCH/sent o=$SCRATCH/out
  chmod 644 "$s/real.png"
  printf 'KEY' >"$s/key"
  chmod 600 "$s/key"
  ln -s "$s/key" "$s/key.png"
  rmdir "$o"
  run bash -c 'umask 022; bash "$@"' _ "$script" clear "$o" file "$s/real.png" "$o/1" file "$s/key.png" "$o/2"
  [ "$output" = "$(printf '%s\n' ok ok)" ]
  [ "$(stat -c %a "$o" "$o/1" "$o/2" | paste -sd ' ')" = "700 600 600" ]
  # Sourced, as files.sh does, under the caller's umask.
  run bash -c 'umask 022; source "$1"; copy "$2" "$3"' _ "$script" "$s/real.png" "$o/3"
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$o/3")" = 600 ]
}

@test "an app's icon is found in its folders as Quickshell looks, by a plain name alone" {
  local i=$SCRATCH/icons o=$SCRATCH/out
  printf 'A' >"$i/app"
  printf 'B' >"$i/other.svg"
  mkfifo "$i/piped.png"
  printf 'C' >"$i/piped.svg"
  printf 'D' >"$SCRATCH/sent/escape.png"
  run bash "$script" icon "/nowhere:$i" app "$o/1" icon "$i" other "$o/2" icon "$i" piped "$o/3" \
    icon "$i" ../sent/escape "$o/4" icon "relative:$i" missing "$o/5"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok ok ok no no)" ]
  [ "$(cat "$o/1" "$o/2" "$o/3")" = ABC ]
}

@test "the first run empties the folder, and a copy no longer kept goes" {
  local o=$SCRATCH/out
  printf 'old' >"$o/9"
  printf 'old' >"$o/8.tmp"
  run bash "$script" clear "$o" file "$SCRATCH/sent/real.png" "$o/1" drop "$o/1"
  [ "$status" -eq 0 ]
  [ "$output" = ok ]
  run ls -A "$o"
  [ "$output" = "" ]
}

@test "files.sh copies a notification's pictures with it" {
  run grep -c 'Commons/picture-copy.sh' "$REPO_ROOT/src/shell/plugins/notifications/files.sh"
  [ "$output" -ge 1 ]
  run bash -c 'source "$1"; declare -F copy' _ "$script"
  [ "$status" -eq 0 ]
}

# A server on 127.0.0.1, https on $https and plain http on $http, with a
# certificate of its own: a picture (/good.png), a redirect to it by https
# (/moved), to it by http (/to-http) and to a file:// (/to-file), a picture
# that says it is 6 MiB (/big) and one that says nothing of its size and
# goes on past 5 MiB (/endless), a page that is no picture (/page), one
# that starts a picture and then waits 10 s (/slow), and a 404 (/gone).
# Every answer says its length, or comes in chunks (/endless, 64 MiB of
# them, unless the client lets go first, which the server notes): a body
# that ends with the connection is one that TLS says was cut short.
serve() {
  local s=$SCRATCH/server
  mkdir -p "$s"
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 -subj /CN=127.0.0.1 \
    -addext subjectAltName=IP:127.0.0.1 -keyout "$s/key.pem" -out "$s/cert.pem" 2>/dev/null
  cat >"$s/server.py" <<'PY'
import http.server, os, ssl, sys, threading, time

folder = sys.argv[1]
png = b"\x89PNG\r\n\x1a\n" + b"\0" * 64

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
        here = self.server.server_address[1]
        if self.path == "/good.png":
            self.send(200, png, [("Content-Type", "image/png"), ("Content-Length", str(len(png)))])
        elif self.path == "/moved":
            self.send(302, headers=[("Location", "/good.png")])
        elif self.path == "/to-http":
            self.send(302, headers=[("Location", "http://127.0.0.1:%d/good.png" % plain.server_address[1])])
        elif self.path == "/to-file":
            self.send(302, headers=[("Location", "file://" + os.path.join(folder, "local.png"))])
        elif self.path == "/big":
            self.send(200, png + b"\0" * (6 << 20), [("Content-Type", "image/png")])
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
  printf 'PNG' >"$s/local.png"
  python3 -I "$s/server.py" "$s" &
  server=$!
  local i
  for ((i = 0; i < 100; i++)); do
    [[ -f $s/ports ]] && break
    sleep 0.1
  done
  read -r https http <"$s/ports"
  export CURL_CA_BUNDLE=$s/cert.pem
  # Nothing of the machine's on the way: no proxy.
  unset https_proxy HTTPS_PROXY http_proxy HTTP_PROXY all_proxy ALL_PROXY
}

@test "a cover at an https address is fetched into a copy of its own, by https alone, when it is a picture" {
  serve
  local u=https://127.0.0.1:$https o=$SCRATCH/out
  run bash -c 'umask 022; bash "$@"' _ "$script" web "$u/good.png" "$o/1" web "$u/moved" "$o/2" \
    web "http://127.0.0.1:$http/good.png" "$o/3" web "$u/to-http" "$o/4" web "$u/to-file" "$o/5" \
    web "$u/page" "$o/6" web "$u/gone" "$o/7" web "file://$SCRATCH/server/local.png" "$o/8"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '%s\n' ok ok no no no no no no)" ]
  cmp "$o/1" "$o/2"
  [ "$(head -c 4 "$o/1" | od -An -tx1 | tr -d ' ')" = 89504e47 ]
  [ "$(stat -c %a "$o/1")" = 600 ]
  run ls -A "$o"
  [ "$output" = "$(printf '%s\n' 1 2)" ]
  # The picture was asked for twice, by https: neither the address by http
  # nor the redirect to it reached the server's http.
  [ "$(grep -c '^/good.png$' "$SCRATCH/server/asked")" -eq 2 ]
}

@test "a cover bigger than 5 MiB is refused, said or not, and one that does not come within 3 s" {
  serve
  local u=https://127.0.0.1:$https o=$SCRATCH/out
  local began
  run bash "$script" web "$u/big" "$o/1" web "$u/endless" "$o/2"
  [ "$output" = "$(printf '%s\n' no no)" ]
  # curl let go of the endless one at 5 MiB: it never read the 64 MiB.
  [ "$(grep -c '^/endless let go$' "$SCRATCH/server/asked")" -eq 1 ]
  began=$EPOCHREALTIME
  run bash "$script" web "$u/slow" "$o/3" web "$u/good.png" "$o/4"
  local took=$(((${EPOCHREALTIME/./} - ${began/./}) / 1000))
  [ "$output" = "$(printf '%s\n' no ok)" ]
  # Cut at 3 s, not at the 10 s the server would take.
  ((took >= 2900 && took < 6000))
  run ls -A "$o"
  [ "$output" = 4 ]
}
