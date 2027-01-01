# Runs in the virtual machine: a website that knows who signed in, for what a
# browser keeps of it. /tmp/website.log has each page asked for, with "known"
# or "stranger" after it.
import http.server


class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        known = "person=sam" in (self.headers.get("Cookie") or "")
        with open("/tmp/website.log", "a") as log:
            print(self.path, "known" if known else "stranger", file=log)
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        if self.path == "/sign-in":
            self.send_header("Set-Cookie", "person=sam; Max-Age=31536000")
        self.end_headers()
        self.wfile.write(f"<title>{self.path}</title><h1>{'Hello, Sam' if known else 'Who are you?'}</h1>".encode())

    def log_message(self, *_):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", 8123), Page).serve_forever()
