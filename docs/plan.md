# Instalator Slackware: plan etapów

Stan: zaakceptowany przez Macieja 28.12.2026. Projekt i uzasadnienia: [`projekt.md`](projekt.md). Szczegółowy plan kodu (pliki, funkcje, testy) powstaje na początku każdego etapu, bo wzór w `void` jeszcze się zmienia. Terminów i nakładu tu nie ma: nie mam pomiarów, z których dałoby się je uczciwie policzyć.

## Warunek startu

Kod bierze wzór z `void` **dopiero po scaleniu** gałęzi `fix/kreator-preset` (dziś lokalna, commit a3973d7; void#35, porteux#3 i siostrzane). Do tego czasu nie powstaje kopia. Przy kopiowaniu zapisujemy w `CLAUDE.md` commit `void`, z którego wzięto kod, żeby późniejsze wspólne poprawki dało się nanieść.

## Usterki, których nie wolno skopiować

Każda pozycja dostaje test, który czerwienieje po przywróceniu błędu.

### Poprawione w `fix/kreator-preset`: brać kod stamtąd, nie z `main`

| Usterka | Gdzie |
|---|---|
| Przeskok presetu omija ekran haseł | `lib/dialog.sh`, `run_wizard` |
| Pętla bez wyjścia przy zapisie presetu (whiptail ignoruje Esc) | `lib/dialog.sh`, `tui/preset_save.sh` |
| Ekran pakietów kasuje listę z presetu | `tui/extra_packages.sh`, `_extra_pkg_state` |
| btrfs bez subwolumenów montowany z `subvol=@` | `lib/utils.sh`, `btrfs_root_on_subvolume`; `lib/disk.sh` |
| Siatka bezpieczeństwa btrfs nadpisuje parametry LUKS w GRUB-ie | `lib/bootloader.sh` |
| Chroot dostaje konfigurację sprzed partycjonowania | `lib/chroot.sh`, `config_save` zamiast `cp` |
| Konto bez pełnego imienia | `USER_FULLNAME` |

Wcześniej poprawione w `void`, a nadal obecne w części rodzeństwa: przecinki w zaznaczeniach `gum`, czekanie na węzły po `sfdisk`, `GRUB_ENABLE_CRYPTODISK` przed `grub-install`.

### Nadal w kodzie `void` (sprawdzone w a3973d7): naprawić przy kopiowaniu

| Usterka | Gdzie w `void` | Zgłoszenie |
|---|---|---|
| Hash hasła trafia do logu, bo `try` zapisuje całe polecenie, a log nie ma ograniczonych praw | `lib/utils.sh:26,50,107`, `lib/system.sh:278,318`, `lib/logging.sh` | gentoo#9 |
| Preset zapisywany z hashami haseł i bez `umask 077` | `lib/preset.sh`, `preset_export` | gentoo#9 |
| `config_load` filtruje nazwy zmiennych, ale wykonuje wartości (`source`) | `lib/config.sh:80` | gentoo#9 |
| Unieważniony punkt kontrolny wraca z dysku przy wznowieniu | `lib/utils.sh:323`, `tui/progress.sh:80` | gentoo#12 |
| `CHECKPOINT_DIR` z hosta przechodzi do chroota, więc punkty wewnętrzne lądują pod złą ścieżką | `lib/utils.sh:325`, `lib/chroot.sh`, `lib/constants.sh:18` | gentoo#12 |
| `HOSTNAME` ustawia sam bash, więc nazwa z dysku nigdy nie jest czytana | `lib/utils.sh:727` | void#29 |
| Nowa partycja w dual-boocie zgadywana jako „najwyższy numer + 1” | `lib/disk.sh:521-537` | void#30 |
| Brak wykrycia 32-bitowego UEFI | brak `fw_platform_size` w całym repo | gentoo#11 |
| Model dysku ze spacją rozjeżdża pola listy | `lib/hardware.sh:546` | gentoo#16 |
| Tryb ręczny podpowiada `/dev/nvme0n11` zamiast `/dev/nvme0n1p1` | `tui/disk_select.sh:485-499` | gentoo#16 |
| `$(dialog_yesno …)` łapie własny ekran, odpowiedź „tak” ginie (potwierdzone w `gentoo`, w `void` ten sam zapis) | `tui/disk_select.sh:493,503` | gentoo#16 |

### Zasady na przyszłość z tej samej listy

- Weryfikacja podpisu nigdy nie idzie przez `try` z opcją „pomiń” (gentoo#9).
- Odmontowanie i ponowne rozpakowanie musi odtworzyć WSZYSTKIE subwolumeny (gentoo#12).
- Funkcja nie kończy się samym testem `[[ … ]] && …` (void, `CLAUDE.md`).

## Maszyna testowa na `nuc`

- Baza: `omarchy-port/prototyp/vm/` (`vm.sh`, `qmp.py`, `shot.sh`, `hx.sh`), skopiowana do `tests/e2e/`, bo oryginał ma na sztywno nazwę kontenera, porty i obraz Voida.
- Własne: katalog `~/vm/slackware`, nazwa `vm-slackware`, SSH na 127.0.0.1:2231, VNC na 127.0.0.1:5903. Zajęte i nietykalne: `~/vm/omarchy-port`, kontenery `vm-void-omarchy*`, porty 2229, 2230, 5901, 5902.
- Limit ze zgody Macieja: 4 rdzenie i 6 GB pamięci, jedna maszyna naraz, przedtem `tailnet-wolne.sh`.
- Etapy konsolowe (1-3): QEMU z pakietu, na AlmaLinux 10 `/usr/libexec/qemu-kvm`.
- **Etapy pulpitu (4-6) w kontenerze** z obrazu `localhost/qemu-virgl`, który już jest na `nuc` (zgoda Macieja 28.12.2026: własna nazwa, bez roota, porty tylko na 127.0.0.1). QEMU z AlmaLinux nie ma `virtio-vga-gl`, a mango i niri potrzebują akceleracji 3D. Informacja od sesji koordynatora i z komentarza w `vm.sh`; sam tego jeszcze nie sprawdziłem.
- Pakiety z zamrożonej kopii drzewa (obraz DVD `-current` 5,5 GB z [slackware.nl](https://slackware.nl/slackware/slackware64-current-iso/)), żeby dwa przebiegi dawały ten sam wynik. Osobny przebieg z prawdziwego serwera przed końcem etapu 1 i 7.

## Etapy

Każdy etap to osobny PR. Zielony znaczy: test po **zimnym starcie zainstalowanego systemu**, nie kod wyjścia instalatora.

### Etap 0: szkielet i maszyna testowa

- Kopia z `void` po scaleniu poprawek, zmiana nazw, usunięcie modułów spoza zakresu, poprawki z listy usterek, `CLAUDE.md` i `README.md`.
- **Test:** testy jednostkowe i `shellcheck` zielone; na `nuc` live ISO wstaje w maszynie wirtualnej, a skrypt wchodzi do niej przez SSH.

### Etap 1: system konsolowy

- `lib/pkg.sh`, `lib/services.sh`, konta, język, `fstab`, GRUB na UEFI. btrfs z subwolumenami, bez szyfrowania, krótka lista pakietów.
- **Test:** system wstaje do logowania, root i użytkownik się logują, sieć działa, `findmnt` pokazuje `@` i `@home`, `slackpkg update` przechodzi.
- **Awaria:** przerwanie w połowie instalacji pakietów, potem `--resume`: dysk nie jest formatowany, instalacja się kończy.
- **Zepsuty most:** podmieniony pakiet i podmieniona lista sum zatrzymują instalację bez możliwości pominięcia.

### Etap 2: szyfrowanie

- LUKS, `crypttab`, plik klucza, `geninitrd` z `dracut`, TRIM jako świadomy wybór.
- **Test:** trzy warianty LUKS po kolei, wynik zapisany w `docs/`. Jedno pytanie o hasło, start po zimnym uruchomieniu, `cryptsetup luksDump` zgodny z wyborem, hasła nie ma w logu ani w `/tmp`.
- **Bramka:** gdy `dracut` nie da pewnego startu, sprawdzamy `mkinitrd`; zmiana wraca do Macieja z porównaniem.

### Etap 3: aktualizacja i cofanie

- `slackpkg-snapshot`, wpisy migawek w GRUB-ie, czarna lista dla naszych pakietów.
- **Test:** instalacja ze starszej kopii drzewa, aktualizacja do nowszej z innym jądrem, start; potem start z migawki i trwałe cofnięcie razem z jądrem.
- **Zepsuty most:** uszkodzony initrd po aktualizacji, system wraca z migawki wybranej w menu.

### Etap 4: pełny zestaw i Plasma

- Pełna lista pakietów, poziom 4, SDDM, NetworkManager, PipeWire, polkit, Bluetooth.
- **Test:** logowanie przez SDDM do Plasmy na Waylandzie, zrzut ekranu, `wpctl status`, sieć z apletu, blokada i odblokowanie, wyłączenie z menu.
- Pomiar: rozmiar na dysku i czas instalacji trafiają do `README.md`.

### Etap 5: mango

- `slackbuilds/` dla cJSON, scenefx, mango, waybar, foot, fuzzel, dunst; sesja z magistralą D-Bus; kontrola bibliotek i przebudowa.
- **Test:** logowanie do mango, terminal, pasek, menu, aplikacja X11, udostępnianie ekranu; w domu użytkownika nic nie należy do roota.
- **Zepsuty most:** brak źródeł mango: instalacja kończy się jawnym ostrzeżeniem i działającą Plasmą.

### Etap 6: niri

- `slackbuilds/` dla niri i xwayland-satellite, sesja obok mango.
- **Test:** jak w etapie 5. Do zmierzenia: czas budowy i zużycie pamięci przy limicie 6 GB.

### Etap 7: całość przed sprzętem

- Pełny przebieg z presetu i z kreatora, `--resume` w każdej fazie, drugi live ISO z innej rodziny niż Void (sprawdza też politykę podpisów), przebieg z prawdziwego serwera.
- **Bramka:** dopiero po zielonym wyniku wybór komputera; wtedy osobny projekt dla Wi-Fi, baterii, usypiania, dual-bootu i modułów danego modelu.

Po wydaniu Slackware 16.0: osobne zadanie na przejście z `-current` i test instalacji z drzewa stabilnego.

## Handoff

- **Zrobione 28.12.2026:** rozpoznanie `void` i `porteux`, fakty z oficjalnych źródeł, ankieta, projekt i plan. Bez kodu.
- **Repo:** kod na [GitHubie](https://github.com/szoniu/slackware), zadania po jednym na etap w [Forgejo](https://git.szoniu.pl/szoniu/slackware/issues). Lustro w Forgejo zakłada Maciej (token na `void-oneau` nie ma prawa zakładania repo), zadania powstają zaraz potem.
- **Na `nuc`:** nic nie uruchomiono ani nie zapisano, tylko odczyt `/dev/kvm` i narzędzi.
- **Następna sesja zaczyna od:** sprawdzenia, czy `fix/kreator-preset` jest scalone w `void`; jeśli tak, etap 0.
