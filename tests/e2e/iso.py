#!/usr/bin/env python3
"""iso.py obraz.iso /ścieżka/w/obrazie plik — wyjmij jeden plik z ISO 9660.
iso.py --drzewo obraz.iso katalog — wypakuj cały obraz (długie nazwy Rock Ridge).

Bez montowania i bez roota; xorriso i bsdtar nie ma w AlmaLinux 10. Przy jednym
pliku nazwy są porównywane bez wielkości liter i bez końcówki ";1", którą dokłada
ISO 9660.
"""
import os
import struct
import sys

SECTOR = 2048


def rock_ridge(iso, area):
    """Pełna nazwa i cel dowiązania z pól NM i SL; CE wskazuje dalszy ciąg pól."""
    name, link = b"", None
    while area:
        more = b""
        pos = 0
        while pos + 4 <= len(area):
            sig, length = area[pos:pos + 2], area[pos + 2]
            if length < 4:
                break
            data = area[pos + 4:pos + length]
            if sig == b"NM" and not data[0] & 6:
                name += data[1:]
            elif sig == b"SL":
                link = link or []
                part = 1
                while part + 2 <= len(data):
                    flags, size = data[part], data[part + 1]
                    link.append({2: b".", 4: b"..", 8: b""}.get(flags & 14, data[part + 2:part + 2 + size]))
                    part += 2 + size
            elif sig == b"CE":
                lba, off, size = (struct.unpack_from("<I", data, i)[0] for i in (0, 8, 16))
                iso.seek(lba * SECTOR + off)
                more = iso.read(size)
            pos += length
        area = more
    return name.decode("utf-8", "replace"), None if link is None else b"/".join(link).decode()


def entries(iso, lba, size, long_names=False):
    iso.seek(lba * SECTOR)
    data = iso.read(size)
    pos = 0
    while pos < len(data):
        length = data[pos]
        if length == 0:  # reszta sektora jest pusta
            pos = (pos // SECTOR + 1) * SECTOR
            continue
        rec = data[pos:pos + length]
        lba, = struct.unpack_from("<I", rec, 2)
        size, = struct.unpack_from("<I", rec, 10)
        raw = rec[33:33 + rec[32]]
        name, link = raw.decode("ascii", "replace").split(";")[0].rstrip(".").lower(), None
        if long_names:
            if raw in (b"\0", b"\1"):  # . i ..
                pos += length
                continue
            start = 33 + rec[32] + (rec[32] + 1) % 2
            rr_name, link = rock_ridge(iso, rec[start:])
            name = rr_name or name
        yield (name, lba, size, bool(rec[25] & 2)) + ((link,) if long_names else ())
        pos += length


def copy(iso, lba, size, out):
    iso.seek(lba * SECTOR)
    with open(out, "wb") as dst:
        while size > 0:
            chunk = iso.read(min(size, 1 << 20))
            if not chunk:
                sys.exit("urwany obraz przy %s" % out)
            dst.write(chunk)
            size -= len(chunk)


def unpack(iso, lba, size, out):
    os.makedirs(out, exist_ok=True)
    count = 0
    for name, e_lba, e_size, is_dir, link in list(entries(iso, lba, size, True)):
        if "/" in name or name in ("", ".", ".."):
            sys.exit("podejrzana nazwa w obrazie: %r" % name)
        path = os.path.join(out, name)
        if is_dir:
            count += unpack(iso, e_lba, e_size, path)
        elif link is None:
            copy(iso, e_lba, e_size, path)
            count += 1
    return count


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    tree = sys.argv[1] == "--drzewo"
    path, wanted, out = sys.argv[2:] + [""] if tree else sys.argv[1:]
    with open(path, "rb") as iso:
        iso.seek(16 * SECTOR)
        pvd = iso.read(SECTOR)
        if pvd[1:6] != b"CD001":
            sys.exit("%s: to nie jest obraz ISO 9660" % path)
        lba, = struct.unpack_from("<I", pvd, 156 + 2)
        size, = struct.unpack_from("<I", pvd, 156 + 10)
        if tree:
            print("%d plików" % unpack(iso, lba, size, wanted))
            return
        for part in wanted.strip("/").lower().split("/"):
            for name, e_lba, e_size, _ in entries(iso, lba, size):
                if name == part:
                    lba, size = e_lba, e_size
                    break
            else:
                sys.exit("%s: brak %s" % (path, wanted))
        copy(iso, lba, size, out)


if __name__ == "__main__":
    main()
