#!/usr/bin/env python3
"""serwer.py katalog port — serwer pakietów dla maszyny testowej (HTTPS, 127.0.0.1).

  https://10.0.2.2:PORT/dobre/slackware64-current/...       -> katalog/drzewo/...
  https://10.0.2.2:PORT/starsze/slackware64-current/...     -> katalog/starsze/... (vm.sh starsze),
                                                              tak samo starsze-pelne
  https://10.0.2.2:PORT/<nazwa>/slackware64-current/...     -> katalog/nakladki/<nazwa>/...,
                                                              a gdy pliku tam nie ma, katalog/drzewo/...

Plik katalog/wolno spowalnia wysyłanie (ok. 1 MB/s na połączenie): bez tego krótka
lista pobiera się w dwie sekundy i nie ma kiedy zerwać sieci.

Nakładka zmienia pojedyncze pliki, więc podmieniony pakiet nie wymaga drugiej kopii
drzewa. Certyfikat (serwer.crt, serwer.key) robi "vm.sh setup".
"""
import http.server
import os
import re
import shutil
import ssl
import sys
import time


class Obsluga(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def plik(self):
        m = re.fullmatch(r"/([a-z0-9-]+)/slackware64-current/([A-Za-z0-9_+./-]+)", self.path)
        if not m or ".." in m.group(2):
            return None
        # Starsze drzewo jest osobne: brakujący plik nie może przyjść z nowszego
        bazy = [m.group(1)] if m.group(1) in ("starsze", "starsze-pelne") else [os.path.join("nakladki", m.group(1)), "drzewo"]
        for baza in bazy:
            p = os.path.join(baza, m.group(2))
            if os.path.isfile(p):
                return p
        return None

    def do_HEAD(self):
        self.do_GET(tresc=False)

    def do_GET(self, tresc=True):
        p = self.plik()
        if p is None:
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        with open(p, "rb") as f:
            self.send_response(200)
            self.send_header("Content-Length", str(os.fstat(f.fileno()).st_size))
            self.end_headers()
            if tresc and os.path.exists("wolno"):
                while kawalek := f.read(1 << 16):
                    self.wfile.write(kawalek)
                    time.sleep(0.06)
            elif tresc:
                shutil.copyfileobj(f, self.wfile, 1 << 20)

    def log_message(self, *args):
        pass


class Serwer(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, client_address):
        pass  # zerwane połączenie to przy przerywaniu instalacji nic dziwnego


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    os.chdir(sys.argv[1])
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain("serwer.crt", "serwer.key")
    srv = Serwer(("127.0.0.1", int(sys.argv[2])), Obsluga)
    srv.socket = ctx.wrap_socket(srv.socket, server_side=True, do_handshake_on_connect=False)
    srv.serve_forever()


if __name__ == "__main__":
    main()
