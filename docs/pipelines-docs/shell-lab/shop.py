# A pretend shop. Usage: shop.py <port> <version>   one kitchen
#                        shop.py <port> sign        the public website, which follows the sign
import os, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

port, version = int(sys.argv[1]), sys.argv[2]

def read(name):
    with open(os.path.join(os.environ["STATE"], name)) as file:
        return file.read().strip()

class Shop(BaseHTTPRequestHandler):
    def do_GET(self):
        shown = version
        good = self.path in ("/", "/shopflow/health", "/shopflow/isalive")
        if version == "sign":
            try:
                shown = read("image.shopflow-" + read("ingress.shopflow.active-slot")).split(":")[-1]
            except FileNotFoundError:   # there is no sign yet
                shown, good = "none", False
        self.send_response(200 if good else 404)
        self.end_headers()
        self.wfile.write(f"<p>Version {shown}</p>".encode())

    def log_message(self, *args):
        pass

HTTPServer(("127.0.0.1", port), Shop).serve_forever()
