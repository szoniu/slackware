#!/usr/bin/env python3
"""udostepnianie.py <plik.png> — jedna klatka ekranu tą drogą, którą idzie przeglądarka:
portal ScreenCast (CreateSession, SelectSources, Start), a potem obraz z PipeWire."""
import subprocess, sys
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

bus = Gio.bus_get_sync(Gio.BusType.SESSION)
nadawca = bus.get_unique_name()[1:].replace(".", "_")
PORTAL = ("org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop", "org.freedesktop.portal.ScreenCast")
petla = GLib.MainLoop()
nr = 0

def popros(metoda, sygnatura, argumenty, opcje):
    """Portal odpowiada sygnałem na ścieżce, którą da się policzyć z góry."""
    global nr
    nr += 1
    zeton = f"proba{nr}"
    odp = {}
    def przyszla(_b, _s, _p, _i, _n, dane):
        odp["kod"], odp["wynik"] = dane.unpack()
        petla.quit()
    sub = bus.signal_subscribe(PORTAL[0], "org.freedesktop.portal.Request", "Response",
                               f"/org/freedesktop/portal/desktop/request/{nadawca}/{zeton}", None, 0, przyszla)
    opcje = dict(opcje, handle_token=GLib.Variant("s", zeton))
    bus.call_sync(*PORTAL, metoda, GLib.Variant(sygnatura, (*argumenty, opcje)), None, 0, 10000)
    stop = GLib.timeout_add_seconds(25, petla.quit)
    petla.run()
    GLib.source_remove(stop) if odp else None
    bus.signal_unsubscribe(sub)
    if odp.get("kod") != 0:
        sys.exit(f"{metoda}: kod {odp.get('kod', 'brak odpowiedzi')}")
    return odp["wynik"]

sesja = popros("CreateSession", "(a{sv})", (), {"session_handle_token": GLib.Variant("s", "proba")})["session_handle"]
popros("SelectSources", "(oa{sv})", (sesja,), {"types": GLib.Variant("u", 1), "multiple": GLib.Variant("b", False)})
strumienie = popros("Start", "(osa{sv})", (sesja, ""), {})["streams"]
wezel, opis = strumienie[0]
print(f"portal dał strumień {wezel}, rozmiar {opis.get('size')}")
_, fds = bus.call_with_unix_fd_list_sync(*PORTAL, "OpenPipeWireRemote", GLib.Variant("(oa{sv})", (sesja, {})), None, 0, 10000, None)
fd = fds.get(0)
subprocess.run(["timeout", "20", "gst-launch-1.0", "-q", "pipewiresrc", f"fd={fd}", f"path={wezel}", "num-buffers=1", "!",
                "videoconvert", "!", "pngenc", "!", "filesink", f"location={sys.argv[1]}"], check=True, pass_fds=[fd])
print("klatka z PipeWire zapisana")
