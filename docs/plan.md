# Instalator Slackware: plan etapów

Stan: zaakceptowany przez Macieja 28.12.2026, etap 0 zrobiony tego samego dnia. Projekt i uzasadnienia: [`projekt.md`](projekt.md). Szczegółowy plan kodu powstaje na początku każdego etapu. Terminów i nakładu tu nie ma: nie mam pomiarów, z których dałoby się je uczciwie policzyć.

## Podstawa kodu

Kod pochodzi z `void`, commit **b56e23d** (`main` po scaleniu `fix/kreator-preset`, PR #18). Plan zakładał czekanie na to scalenie; Maciej zdecydował 28.12.2026, żeby nie czekać, więc praca ruszyła od 8217f83. Drzewo plików obu commitów jest identyczne, nie było czego przenosić.

## Usterki, których nie wolno skopiować

Każda pozycja ma test, który czerwienieje po przywróceniu błędu. Sprawdzone 28.12.2026 mutacjami na kopii repo.

### Poprawione już w void, przejęte razem z testem

| Usterka | Test |
|---|---|
| Przeskok presetu omija ekran haseł | `test_preset_wizard` |
| Pętla bez wyjścia przy zapisie presetu | `test_preset_wizard` |
| Ekran kasuje wybór z presetu (w void pakiety, tu sesje) | `test_preset_wizard` |
| btrfs bez subwolumenów montowany z `subvol=@` | `test_disk` |
| Siatka bezpieczeństwa btrfs nadpisuje parametry LUKS w GRUB-ie | `test_luks` |
| Chroot dostaje konfigurację sprzed partycjonowania | `test_preset_wizard` |
| Konto bez pełnego imienia | `test_preset_wizard` |
| Hash hasła w logu i w argumentach procesu (gentoo#9) | `test_secrets` |
| Przecinki w zaznaczeniach `gum` | `test_gum`, prawdziwy `gum` |
| Czekanie na węzły po `sfdisk` | `test_disk` |
| `GRUB_ENABLE_CRYPTODISK` przed `grub-install` | `test_luks` |

### Nadal obecne w void (b56e23d), naprawione tutaj

| Usterka | Zgłoszenie | Test |
|---|---|---|
| Preset zapisywany z hashami haseł | gentoo#9 | `test_secrets` |
| `config_load` wykonuje wartości | void#40 | `test_config` |
| Unieważniony punkt kontrolny wraca z dysku | void#36 | `test_checkpoint` |
| Punkty z chroota pod zagnieżdżoną ścieżką | void#36 | `test_install`, prawdziwy `install.sh` |
| Instalacja w `@` niewidoczna dla `--resume` | void#36 | `test_resume`, także na prawdziwym btrfs |
| `HOSTNAME` ustawia bash, nazwa z dysku nieczytana | void#29 | `test_resume` |
| Brak wykrycia 32-bitowego UEFI | void#39 | `test_hardware` |
| Model dysku ze spacją przesuwa pola | void#39 | `test_hardware` |
| Podsumowanie obiecuje sterownik, którego nikt nie instaluje | void#38 | `test_hardware`; pakiet `mesa` w etapie 4 |
| Układ btrfs z presetu nadpisany domyślnym | void#41 | `test_preset_wizard` |
| Partycja wymiany formatowana drugi raz | void#42 | `test_system`, także na prawdziwym dysku |

### Zniknęły razem z kodem

Decyzja Macieja 28.12.2026: dual-boot, zmniejszanie partycji i tryb ręczny usunięte z kodu, nie tylko z kreatora. Odpadły przez to: numer nowej partycji w dual-boocie (void#30), podpowiedź `/dev/nvme0n11` i ginąca odpowiedź „tak” (void#37). Testy pilnują, że inny schemat niż cały dysk jest odrzucany przed zapisem (`test_validate`, `test_disk`).

### Znalezione przy etapie 0, nieznane w void

Wszystkie są też w void b56e23d (zgłoszone jako void#44, #45, #46 i zbiorczo #47), poza ostatnią, która dotyczy tylko Slackware.

| Usterka | Skutek |
|---|---|
| Po restarcie `/dev/sda` bywa innym dyskiem, a `--resume` bierze nazwy z zapisanej konfiguracji | instalacja bez pytania pisze po innym dysku, a gdy jego partycja się nie montuje, po „continue” partycjonuje go w całości (odtworzone na kodzie void) |
| Nieudane otwarcie kontenera LUKS przy wznawianiu to tylko ostrzeżenie | punkt `disks` traci ważność i faza formatuje instalację, którą miała wznowić |
| Stary nagłówek LUKS na tej samej partycji jest otwierany zamiast formatowany | reinstalacja pada po zapisaniu nowej tablicy partycji |
| Zajęta nazwa `/dev/mapper/cryptroot` uznawana za „już otwarty” | `mkfs` na kontenerze z innego dysku |
| Nazwa kontenera z cudzego `crypttab` wklejana do `bash -c` | wykonanie polecenia jako root |
| Partycja wymiany obok zaszyfrowanego roota jest jawna | strony pamięci, także klucze, na dysku |
| Plik wymiany w `@` przy włączonych migawkach | btrfs odmawia migawki subwolumenu z aktywnym plikiem wymiany (z dokumentacji btrfs, nie sprawdzone u nas) |
| Język, klawiatura i serwer z presetu giną po Enter, bo menu nie ma pozycji wybranej | instalacja z innymi ustawieniami niż w presecie |
| Plik `--config` o innej nazwie | `--resume` nie znajduje konfiguracji |
| `--non-interactive` nie dociera do chroota | instalacja bez obsługi staje na pytaniu |
| Nazwa sieci Wi-Fi w ścieżce pliku profilu | punkt dostępowy z `../` w nazwie wybiera, gdzie pisze root |
| `gum` rozpakowywany do stałego katalogu w `/tmp` | podłożony program uruchomi root |
| Root bez hasła, gdy pominięto jego ustawienie (Slackware) | każdy loguje się jako root |

Z dwóch przeglądów PR (28.12.2026) doszły usterki z tego samego kodu, wszystkie poprawione z testami: błąd `lsblk` traktowany jak pusty dysk, partycja albo nośnik live ISO jako `TARGET_DISK`, zignorowany błąd odczytu nowej tablicy partycji, ponowna próba z LUKS stająca na zamontowanym rootcie, `--help` rozbierający chroot trwającej instalacji, kroki pominięte przed chrootem bez śladu, próba na sucho kasująca punkty kontrolne i uruchamiająca haki, plik wymiany aktywny po odmontowaniu, Wstecz odbijające się od ekranu sieci, brak drogi bez sieci, nazwy Wi-Fi spoza ASCII, użytkownik o nazwie konta systemowego, „Preset Saved” bez zapisu. Większość jest też w void.

### Zasady na przyszłość z tej samej listy

- Weryfikacja podpisu nigdy nie idzie przez `try` z opcją „pomiń” (gentoo#9).
- Odmontowanie i ponowne rozpakowanie musi odtworzyć WSZYSTKIE subwolumeny (gentoo#12).
- Funkcja nie kończy się samym testem `[[ … ]] && …` (void, `CLAUDE.md`).

## Maszyna testowa na `nuc`

- `tests/e2e/vm.sh`, opis w nagłówku. QEMU z pakietu (na AlmaLinux 10 `/usr/libexec/qemu-kvm`) jako jednostka `systemd --user` o nazwie `vm-slackware`, z twardym limitem 4 rdzeni i 6 GB (gość ma 5 GB). Jedna maszyna naraz, przedtem `tailnet-wolne.sh`.
- Własne: katalog `~/vm/slackware`, SSH na 127.0.0.1:2231, VNC na 127.0.0.1:5903. Nietykalne: `~/vm/omarchy-port`, `~/vm/instalatory`, kontenery `vm-void-omarchy*` i `vm-instalatory`, porty 2229, 2230, 2239, 5901, 5902.
- Live ISO: `void-live-x86_64-20250202-base` z sumą SHA-256. Skrypt loguje się na konsoli szeregowej i wpuszcza klucz SSH.
- `gosc.sh` kasuje dysk, ale tylko ten z numerem seryjnym nadanym przez `vm.sh`.
- Dysk virtio przedstawia się jako obrotowy, więc kreator nie pyta o TRIM. Etap 2 potrzebuje innego typu dysku w maszynie.
- **Etapy pulpitu (4-6) w kontenerze** z obrazu `localhost/qemu-virgl`, który już jest na `nuc` (zgoda Macieja 28.12.2026: własna nazwa, bez roota, porty tylko na 127.0.0.1). QEMU z AlmaLinux nie ma `virtio-vga-gl`, a mango i niri potrzebują akceleracji 3D. Informacja od sesji koordynatora i z komentarza w `vm.sh`; sam tego jeszcze nie sprawdziłem.
- Pakiety z zamrożonej kopii drzewa (obraz DVD `-current` 5,5 GB z [slackware.nl](https://slackware.nl/slackware/slackware64-current-iso/)), żeby dwa przebiegi dawały ten sam wynik. Osobny przebieg z prawdziwego serwera przed końcem etapu 1 i 7.

## Etapy

Każdy etap to osobny PR. Zielony znaczy: test po **zimnym starcie zainstalowanego systemu**, nie kod wyjścia instalatora.

### Etap 0: szkielet i maszyna testowa (zrobiony 28.12.2026)

- Kopia z `void`, zmiana nazw, usunięcie modułów spoza zakresu, poprawki z listy usterek, `CLAUDE.md`, `README.md`, maszyna testowa.
- Od nowa: `lib/resume.sh`, odczyt konfiguracji bez wykonywania, `bootloader.sh` z własnym plikiem w `/etc/default/grub.d/`, zram według `/etc/default/zram`.
- Bramka: dopóki brakuje funkcji z `PLANNED_FUNCTIONS`, instalator odmawia startu, także z `--force`.
- **Wynik:** testy jednostkowe i `shellcheck` zielone na gospodarzu i w maszynie (tam bez `shellcheck`). Na `nuc` live ISO wstaje, skrypt wchodzi przez SSH, `gosc.sh` przechodzi 49 z 49 na prawdziwym dysku maszyny (btrfs, ext4, LUKS1, wznowienie, ponowna próba po nieudanej), a kreator przechodzi na konsoli od początku do końca na sucho.

### Etap 1: system konsolowy

- `lib/pkg.sh`, `lib/services.sh`, konta, język, `fstab`, GRUB na UEFI. btrfs z subwolumenami, bez szyfrowania, krótka lista pakietów.
- **Test:** system wstaje do logowania, root i użytkownik się logują, sieć działa, `findmnt` pokazuje `@` i `@home`, `slackpkg update` przechodzi.
- **Awaria:** przerwanie w połowie instalacji pakietów, potem `--resume`: dysk nie jest formatowany, instalacja się kończy.
- **Zepsuty most:** podmieniony pakiet i podmieniona lista sum zatrzymują instalację bez możliwości pominięcia.

- **Wiadomo z etapu 0:**
  - Live ISO Voida w wersji `base` nie ma `curl`, `xz` ani `gpg`. Dziś `preflight` tylko je wylicza i przerywa; do rozstrzygnięcia, czy instalator ma je doinstalować.
  - Konwencje plików ze źródeł `-current`: `/etc/HOSTNAME` z pełną nazwą, `/etc/localtime` jako dowiązanie, `/etc/profile.d/lang.sh`, `/etc/rc.d/rc.keymap` z `loadkeys`. Odczyt jest w `lib/resume.sh`; zapis ma dać plik, który ten odczyt rozumie.
  - Usługa jest włączona, gdy jej skrypt `rc.*` jest wykonywalny. `drop_dns_info` patrzy tak na `rc.networkmanager`.
  - `checkpoint_validate` dla faz `pkg_*` opiera się na bazie pakietów; po napisaniu `lib/pkg.sh` sprawdzić, czy warunki pasują.

### Etap 2: szyfrowanie

- LUKS, `crypttab`, plik klucza, `geninitrd` z `dracut`, TRIM jako świadomy wybór.
- **Test:** trzy warianty LUKS po kolei, wynik zapisany w `docs/`. Jedno pytanie o hasło, start po zimnym uruchomieniu, `cryptsetup luksDump` zgodny z wyborem, hasła nie ma w logu ani w `/tmp`.
- **Bramka:** gdy `dracut` nie da pewnego startu, sprawdzamy `mkinitrd`; zmiana wraca do Macieja z porównaniem.

- **Wiadomo z etapu 0:**
  - `/etc/default/geninitrd` ma domyślnie `GENERATOR=mkinitrd`, a dla dracuta `--hostonly` i `KERNEL=/boot/vmlinuz-generic`. Wynik to `/boot/initrd-<wersja>.img`.
  - `--resume` nie szuka instalacji w zamkniętym kontenerze LUKS: widzi tylko ext4, xfs i btrfs. Trzeba dodać pytanie o hasło dla partycji `crypto_LUKS`.
  - Plik klucza powstaje w `/tmp` live ISO. Po restarcie i `--resume` już go nie ma, więc gotowy system pyta o hasło dwa razy, a w kontenerze zostaje nieużywany slot. Do rozwiązania razem z `--resume` dla LUKS.

### Etap 3: aktualizacja i cofanie

- `slackpkg-snapshot`, wpisy migawek w GRUB-ie, czarna lista dla naszych pakietów.
- **Test:** instalacja ze starszej kopii drzewa, aktualizacja do nowszej z innym jądrem, start; potem start z migawki i trwałe cofnięcie razem z jądrem.
- **Zepsuty most:** uszkodzony initrd po aktualizacji, system wraca z migawki wybranej w menu.

### Etap 4: pełny zestaw i Plasma

- Pełna lista pakietów, poziom 4, SDDM, NetworkManager, PipeWire, polkit, Bluetooth.
- **Test:** logowanie przez SDDM do Plasmy na Waylandzie, zrzut ekranu, `wpctl status`, sieć z apletu, blokada i odblokowanie, wyłączenie z menu.
- Pomiar: rozmiar na dysku i czas instalacji trafiają do `README.md`.

- **Wiadomo z etapu 0:** pakiet `mesa` musi wejść dla każdej wartości `GPU_VENDOR`, także `unknown`; w void brak tej gałęzi dał czarny ekran logowania w maszynie wirtualnej (void#38). Domyślna tapeta: #9.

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

- **Zrobione 28.12.2026:** projekt i plan (rano), etap 0 (#1).
- **Repo:** kod na [GitHubie](https://github.com/szoniu/slackware), zadania w [Forgejo](https://git.szoniu.pl/szoniu/slackware/issues): #1 to etap 0, #2 to etap 1, #8 to etap 7.
- **Na `nuc`:** w `~/vm/slackware` leży obraz live ISO, wyjęte z niego jądro i klucz SSH maszyny. Maszyna jest wyłączona, dysków nie ma.
- **Następna sesja zaczyna od:** etapu 1 (#2). Najpierw plan kodu dla `lib/pkg.sh` i sekcja „Wiadomo z etapu 0”.
- **Znane ograniczenie:** gdy przerwane instalacje są na dwóch dyskach, `--resume` bierze pierwszą z `lsblk`. Przed startem pokazuje dysk, nazwę hosta i użytkownika, ale nie daje wyboru.
- **Otwarte:** skąd wziąć `curl`, `xz` i `gpg` na ubogim live ISO.
