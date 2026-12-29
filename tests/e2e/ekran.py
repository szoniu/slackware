#!/usr/bin/env python3
"""ekran.py — ekran maszyny testowej przez VNC, bez dodatkowych pakietów.

  ekran.py PORT zrzut plik.png        obraz całego ekranu
  ekran.py PORT kolor X,Y [X,Y...]    kolory punktów, #RRGGBB po spacji
  ekran.py PORT udzial #RRGGBB        ile procent ekranu ma dokładnie ten kolor

Zrzut z QMP (screendump) nie działa, gdy obraz rysuje karta gospodarza (virgl).
Punkty są w pikselach ekranu, takim, jaki właśnie jest: w GRUB-ie mniejszym.
"""
import socket
import struct
import sys
import zlib


class Vnc:
    def __init__(self, port):
        self.s = socket.create_connection(("127.0.0.1", port), timeout=20)
        self.czytaj(12)
        self.s.sendall(b"RFB 003.008\n")
        metody = self.czytaj(self.czytaj(1)[0])
        if 1 not in metody:
            sys.exit("VNC chce hasła")
        self.s.sendall(b"\x01")
        if self.czytaj(4) != b"\0\0\0\0":
            sys.exit("VNC odmówiło")
        self.s.sendall(b"\x01")
        self.w, self.h = struct.unpack(">HH", self.czytaj(4))
        self.czytaj(16)
        self.czytaj(struct.unpack(">I", self.czytaj(4))[0])
        # 32 bity na piksel, kolejność bajtów w pamięci: B G R 0
        self.s.sendall(struct.pack(">BxxxBBBBHHHBBBxxx", 0, 32, 24, 0, 1, 255, 255, 255, 16, 8, 0))
        # Surowe piksele i zmiana rozmiaru ekranu (-223)
        self.s.sendall(struct.pack(">BxHii", 2, 2, 0, -223))

    def czytaj(self, ile):
        dane = b""
        while len(dane) < ile:
            kawalek = self.s.recv(min(ile - len(dane), 1 << 20))
            if not kawalek:
                sys.exit("VNC rozłączyło")
            dane += kawalek
        return dane

    def ekran(self):
        """Cały ekran jako bytearray BGR0."""
        while True:
            self.s.sendall(struct.pack(">BBHHHH", 3, 0, 0, 0, self.w, self.h))
            obraz, zmiana, punkty = bytearray(self.w * self.h * 4), False, 0
            while punkty < self.w * self.h and not zmiana:
                rodzaj = self.czytaj(1)[0]
                if rodzaj == 2:
                    continue
                if rodzaj == 3:
                    self.czytaj(3)
                    self.czytaj(struct.unpack(">I", self.czytaj(4))[0])
                    continue
                if rodzaj != 0:
                    sys.exit(f"VNC: nieznany komunikat {rodzaj}")
                for _ in range(struct.unpack(">xH", self.czytaj(3))[0]):
                    x, y, w, h, kod = struct.unpack(">HHHHi", self.czytaj(12))
                    if kod == -223:
                        self.w, self.h, zmiana = w, h, True
                        continue
                    dane = self.czytaj(w * h * 4)
                    for i in range(h):
                        p = ((y + i) * self.w + x) * 4
                        obraz[p:p + w * 4] = dane[i * w * 4:(i + 1) * w * 4]
                    punkty += w * h
            if not zmiana:
                return obraz


def png(plik, w, h, bgr0):
    rgb = bytearray(w * h * 3)
    rgb[0::3], rgb[1::3], rgb[2::3] = bgr0[2::4], bgr0[1::4], bgr0[0::4]
    wiersze = b"".join(b"\0" + bytes(rgb[y * w * 3:(y + 1) * w * 3]) for y in range(h))

    def czesc(typ, dane):
        return struct.pack(">I", len(dane)) + typ + dane + struct.pack(">I", zlib.crc32(typ + dane))

    with open(plik, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + czesc(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) +
                czesc(b"IDAT", zlib.compress(wiersze, 6)) + czesc(b"IEND", b""))


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    v = Vnc(int(sys.argv[1]))
    obraz = v.ekran()
    if sys.argv[2] == "zrzut":
        png(sys.argv[3], v.w, v.h, obraz)
        print(f"{sys.argv[3]}: {v.w}x{v.h}")
    elif sys.argv[2] == "kolor":
        wynik = []
        for punkt in sys.argv[3:]:
            x, y = (int(n) for n in punkt.split(","))
            if not (0 <= x < v.w and 0 <= y < v.h):
                sys.exit(f"punkt {x},{y} poza ekranem {v.w}x{v.h}")
            b, g, r = obraz[(y * v.w + x) * 4:][:3]
            wynik.append(f"#{r:02X}{g:02X}{b:02X}")
        print(" ".join(wynik))
    elif sys.argv[2] == "udzial":
        kolor = bytes.fromhex(sys.argv[3].lstrip("#"))[::-1]
        ile = sum(1 for i in range(0, len(obraz), 4) if obraz[i:i + 3] == kolor)
        print(ile * 100 // (v.w * v.h))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
