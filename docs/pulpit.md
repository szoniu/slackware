# Pulpit: KDE Plasma i logowanie

Co instalator ustawia poza tym, co daje dystrybucja, i dlaczego. Próby z 29.12.2026 na `-current` z 28.12.2026.

## Kto za co odpowiada

| Sprawa | Dystrybucja | Instalator (`lib/desktop.sh`) | Wizard z dotfiles |
|---|---|---|---|
| Pakiety | komplet: Plasma 6.7.6, SDDM, X, Mesa, PipeWire, BlueZ | instaluje wszystkie 1917 | dodatki do rice'u |
| Ekran logowania | `rc.4` uruchamia SDDM | poziom 4 w `/etc/inittab`, gdy jest na czym rysować | zastaje włączony, nie zmienia |
| Klawiatura poza konsolą | US | układ z kreatora: X (SDDM) i `/etc/xdg/kxkbrc` (Plasma) | ustawienia konta |
| Tło | obraz Breeze | gładki `#4682B4`: SDDM, blokada, pulpit nowego konta | tapeta rice'u |
| Uprawnienia w oknach | hasło roota | hasło użytkownika z `wheel`, jak w `sudo` | bez zmian |
| Dźwięk | `/etc/xdg/autostart/pipewire.desktop` | nic | uruchamia go w swoich sesjach |
| Bluetooth, sieć | `rc.bluetooth` włączony, `rc.networkmanager` nie | włącza obie | nic |
| Inne sesje na liście SDDM | Plasma na X11, Xfce, labwc, Window Maker, Plasma Bigscreen | nic | mango, niri i inne, ze źródeł |

Instalator nie pisze do katalogu domowego. Wszystko jest ustawieniem domyślnym systemu, więc dostaje je też konto założone później, a wybór użytkownika ma pierwszeństwo.

## Dlaczego tak

- **Czarny ekran (void#38).** Pakiety nie zależą od karty graficznej. Przed włączeniem poziomu 4 instalator sprawdza, czy jest SDDM, serwer X, Mesa i sesja Plasmy. Gdy czegoś brakuje, system startuje do konsoli, a podsumowanie mówi dlaczego. Sama karta wyniku nie zmienia: bez 3D rysuje procesor, a bez sterownika w jądrze zostaje logowanie tekstowe (sprawdzone).
- **Klawiatura.** `rc.keymap` działa tylko na konsoli. SDDM rysuje na serwerze X, a Plasma na Waylandzie serwera X nie pyta, więc potrzebne są dwa pliki. Nazwy map konsoli i XKB się różnią: `et` to w XKB Etiopia, a `la` Laos. Przy cyrylicy i grece pierwszy jest układ US, bo inaczej nie da się wpisać nazwy konta; przełącza Alt+Shift.
- **Tło pulpitu** ustawia skrypt w `/usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates/`. Plasma uruchamia każdy taki skrypt raz na konto. Zmiana plików motywu wróciłaby przy aktualizacji pakietu.
- **Pierwsza sesja.** SDDM wymienia najpierw sesje X11, więc pierwsze logowanie trafiałoby do Plasmy na X11. Podpowiada jednak ostatnio używaną, dlatego instalator zapisuje w jego pliku stanu (`/var/lib/sddm/state.conf`) Plasmę na Waylandzie. Późniejszy wybór SDDM zapisuje tam sam, wspólnie dla wszystkich kont.
- **`theme.conf.user`** to plik, który SDDM czyta po `theme.conf` motywu i do którego zapisują też Ustawienia systemowe.

## mango i niri

Instalator ich nie buduje. Decyzja Macieja z 29.12.2026, zmienia plan z 28.12.2026: budowę ze źródeł na Slackware ma już wizard z prywatnych dotfiles, z przypiętymi wersjami, sumami i przebudową po aktualizacji. Druga lista wersji w tym repo oznaczałaby podwójne utrzymanie i dwa mechanizmy, które na jednym systemie nadpisują sobie pliki.

**Dla kogoś bez tego wizarda** zostaje Plasma i sesje z dystrybucji (między innymi labwc). mango i niri można zbudować samemu. Co o tym wiadomo na `-current` z 28.12.2026:

- **mango 0.19** potrzebuje wlroots 0.20 i wayland z dystrybucji oraz cJSON i scenefx 0.5 ze źródeł. cJSON z nowym CMake wymaga `-DCMAKE_POLICY_VERSION_MINIMUM=3.5`.
- **niri 26.04** nie przyjmuje `libdisplay-info` 0.4 z dystrybucji; pomaga 0.3 wlinkowana na stałe. Programy X11 potrzebują jeszcze `xwayland-satellite`. Portalu GNOME, przez który niri udostępnia ekran, w Slackware nie ma.
- Paska, terminala i menu dla nich (waybar, foot, fuzzel) też nie ma w dystrybucji.
- Sesja w `/usr/share/wayland-sessions` musi startować przez `dbus-run-session`, bo bez systemd nikt inny nie da jej magistrali.
- **Czas budowy** (29.12.2026, maszyna z 4 rdzeniami Core Ultra 9 285H i 5 GiB pamięci, razem z pobraniem źródeł): cJSON 3 s, scenefx 5 s, mango 15 s, niri 450 s, `xwayland-satellite` 98 s, waybar 180 s, foot z bibliotekami 18 s, fuzzel 8 s. Dla porównania Hyprland 864 s i Quickshell 389 s.
- Własne pakiety: znacznik w nazwie i wpis w `/etc/slackpkg/blacklist`. Po aktualizacji `slackpkg-snapshot` powie, które przebudować ([`aktualizacja.md`](aktualizacja.md)).

## Co słucha w sieci

Zapory instalator nie zakłada, a `sshd` jest wyłączony. Odpowiadają (`ntpd` włącza instalator, resztę dystrybucja):

| Program | Port | Jak wyłączyć |
|---|---|---|
| Avahi (nazwa komputera w sieci lokalnej, drukarki) | 5353/udp | `chmod -x /etc/rc.d/rc.avahidaemon /etc/rc.d/rc.avahidnsconfd` |
| `ntpd` (czas z `pool.ntp.org`, decyzja Macieja z 29.12.2026); innym komputerom podaje tylko czas, a pytań o stan i zmian nie przyjmuje | 123/udp | `chmod -x /etc/rc.d/rc.ntpd` |
| KDE Connect (łączność z telefonem), od zalogowania do Plasmy | 1716 tcp i udp | Ustawienia systemowe, uruchamianie w tle; plik `/etc/xdg/autostart/org.kde.kdeconnect.daemon.desktop` |

## Znane ograniczenia

- **Hibernacja jest wyłączona** (`/etc/elogind/sleep.conf.d/10-no-hibernation.conf`), uśpienie do pamięci zostaje. Instalator nie ustawia `resume=`, więc komputer po hibernacji startowałby od zera, bez niezapisanej pracy, a Plasma potrafi ją wybrać sama przy pustej baterii. Zmierzone 29.12.2026 na systemie bez tej blokady: maszyna zapisała pamięć, wyłączyła się po 7 s i wstała od zera (`pulpit.sh hibernacja`, zwykły VGA; z wirtualną kartą 3D jądro odmawia hibernacji od razu). Włączenie jej na dobre to osobne zadanie, #13.
- Monitor podłączony po pierwszym logowaniu dostaje domyślny obraz Breeze, a nie kolor. Plasma nie ma na to ustawienia systemowego bez podmiany całego motywu.
- Mapa konsoli bez dokładnego odpowiednika (na przykład `cz-lat2`, `fr-afnor`) dostaje najbliższy układ, a podsumowanie instalacji to mówi.
- Mapa bez żadnego odpowiednika (na przykład `neo`, `dvorak-de`) zostawia układ US, też ze wzmianką.

## Gdy ekran logowania jest czarny

Konsole tekstowe `Ctrl+Alt+F1` do `F6` działają także na poziomie 4. Start bez grafiki: w GRUB-ie `e`, na końcu wiersza `linux` dopisać `3`, potem Ctrl+X. Na stałe: `id:3:initdefault:` w `/etc/inittab`.
