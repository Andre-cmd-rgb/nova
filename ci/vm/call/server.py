"""The page of a call, and what it tells of itself: a line of JSON each time."""
import http.server
import pathlib
import sys

here = pathlib.Path(__file__).resolve().parent


class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        page = (here / "index.html").read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(page)

    def do_POST(self):
        said = self.rfile.read(int(self.headers["Content-Length"]))
        with open(sys.argv[1], "ab") as file:
            file.write(said + b"\n")
        self.send_response(204)
        self.end_headers()

    def log_message(self, *_):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", 8000), Page).serve_forever()
