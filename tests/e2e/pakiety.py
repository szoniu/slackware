#!/usr/bin/env python3
"""pakiety.py — czy pliki na dysku są takie, jak w pakietach.

Baza pakietów mówi, co instalator próbował zainstalować, a nie co leży na dysku:
po odcięciu zasilania plik bywa pusty, choć ma wpis (void#51). Tu porównywana jest
treść każdego pliku z treścią w pakiecie, z którego pochodzi.

  pakiety.py spis <drzewo> <plik>             sumy plików ze wszystkich pakietów drzewa
  pakiety.py sciezki <plik> <lista pakietów>  ścieżki do policzenia w maszynie
  pakiety.py porownaj <plik> <lista pakietów> <sumy z maszyny>
                                              różnice: "brak", "pusty", "inny" i ścieżka

Lista pakietów to nazwy z /var/lib/pkgtools/packages, sumy to wynik md5sum. Część
różnic jest zawsze (pliki zmieniane przez skrypty pakietów i instalator), dlatego
wynik porównuje się z tym samym spisem po instalacji bez awarii.
"""
import hashlib
import os
import sys
import tarfile
from concurrent.futures import ProcessPoolExecutor


def sumy_pakietu(sciezka):
    nazwa = os.path.basename(sciezka)[:-4]
    wynik = []
    # Strumieniem: pliki po kolei, bez rozpakowywania na dysk
    with tarfile.open(sciezka, "r|xz") as tar:
        for wpis in tar:
            plik = wpis.name.lstrip("./")
            if not wpis.isreg() or plik.startswith("install/"):
                continue
            suma = hashlib.md5()
            f = tar.extractfile(wpis)
            while kawalek := f.read(1 << 20):
                suma.update(kawalek)
            wynik.append(f"{suma.hexdigest()}\t{wpis.size}\t{nazwa}\t{plik}")
    return wynik


def spis(drzewo, cel):
    pakiety = sorted(
        os.path.join(kat, plik)
        for kat, _, pliki in os.walk(os.path.join(drzewo, "slackware64"))
        for plik in pliki if plik.endswith(".txz"))
    if not pakiety:
        sys.exit(f"pakiety.py: w {drzewo} nie ma pakietów")
    # Największe na początek, żeby na końcu nie czekać na jeden
    pakiety.sort(key=os.path.getsize, reverse=True)
    ile = 0
    with ProcessPoolExecutor(max_workers=4) as pula, open(cel + ".nowe", "w", encoding="utf-8") as f:
        for wiersze in pula.map(sumy_pakietu, pakiety):
            ile += len(wiersze)
            f.writelines(w + "\n" for w in wiersze)
    os.replace(cel + ".nowe", cel)
    print(f"{len(pakiety)} pakietów, {ile} plików")


def wczytaj(plik, lista):
    """ścieżka -> (dozwolone sumy, czy w którymś pakiecie jest pusta)"""
    with open(lista, encoding="utf-8") as f:
        zainstalowane = {w.strip() for w in f if w.strip()}
    znane, wynik = set(), {}
    with open(plik, encoding="utf-8") as f:
        for wiersz in f:
            suma, rozmiar, pakiet, sciezka = wiersz.rstrip("\n").split("\t", 3)
            if pakiet not in zainstalowane:
                continue
            znane.add(pakiet)
            # Skrypt pakietu przenosi plik.new na miejsce, gdy nie było tam innego
            if sciezka.endswith(".new"):
                sciezka = sciezka[:-4]
            sumy, pusty = wynik.get(sciezka, (set(), False))
            sumy.add(suma)
            wynik[sciezka] = (sumy, pusty or rozmiar == "0")
    # Pakiet z samych katalogów i dowiązań nie ma wierszy, więc to tylko uwaga
    for pakiet in sorted(zainstalowane - znane):
        print(f"bez-plików {pakiet}")
    return wynik


def porownaj(plik, lista, z_maszyny):
    oczekiwane = wczytaj(plik, lista)
    if not oczekiwane:
        sys.exit("pakiety.py: spis nie zna żadnego z zainstalowanych pakietów")
    pusta = hashlib.md5().hexdigest()
    jest = {}
    with open(z_maszyny, encoding="utf-8", errors="surrogateescape") as f:
        for wiersz in f:
            suma, sciezka = wiersz.rstrip("\n").split("  ", 1)
            jest[sciezka] = suma
    ile = {"zgodny": 0, "brak": 0, "pusty": 0, "inny": 0}
    for sciezka, (sumy, moze_pusty) in sorted(oczekiwane.items()):
        suma = jest.get(sciezka)
        if suma is None:
            co = "brak"
        elif suma in sumy:
            co = "zgodny"
        elif suma == pusta and not moze_pusty:
            co = "pusty"
        else:
            co = "inny"
        ile[co] += 1
        if co != "zgodny":
            print(co, sciezka)
    print("sprawdzone: " + ", ".join(f"{k} {v}" for k, v in ile.items()), file=sys.stderr)


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "spis":
        spis(*sys.argv[2:])
    elif len(sys.argv) == 4 and sys.argv[1] == "sciezki":
        with open(os.devnull, "w", encoding="utf-8") as sys.stdout:
            znane = wczytaj(*sys.argv[2:])
        sys.stdout = sys.__stdout__
        sys.stdout.reconfigure(errors="surrogateescape")
        for sciezka in sorted(znane):
            print(sciezka)
    elif len(sys.argv) == 5 and sys.argv[1] == "porownaj":
        porownaj(*sys.argv[2:])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
