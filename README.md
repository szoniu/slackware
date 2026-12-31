# Instalator Slackware (TUI)

Interaktywny instalator Slackware64 `-current` w terminalu, z rodziny instalatorów `void`, `gentoo`, `alpine`, `nixos`, `chimeraos`, `porteux` i `freebsd`.

> **Stan: w budowie, sprawdzony tylko w maszynie wirtualnej.** Instaluje pełny zestaw pakietów z KDE Plasma na Waylandzie: btrfs, GRUB, szyfrowany dysk, migawki przed aktualizacją, logowanie przez SDDM. Na prawdziwym komputerze nikt go jeszcze nie uruchomił.

## Jak uruchomić

Na dowolnym live ISO Linuksa (x86_64, start w trybie UEFI), jako root:

```bash
git clone https://github.com/szoniu/slackware.git && cd slackware
./install.sh --dry-run      # kreator i plan działań, bez zmian na dysku
./install.sh --configure    # sam kreator, wynik w /tmp/slackware-installer.conf
./install.sh                # kreator i instalacja; dysk kasuje dopiero po wpisaniu YES
./install.sh --resume       # dokończenie przerwanej instalacji
```

`./install.sh --help` pokazuje wszystkie opcje. Kreator potrzebuje terminala, przez SSH: `ssh -t`.

## Czego wymaga

- 64-bitowe UEFI z wyłączonym Secure Bootem (instalator sprawdza jedno i drugie, zanim ruszy dysk),
- **cały dysk** od 40 GB: z ext4 albo xfs większy o całą wymianę na dysku, z btrfs dopiero, gdy wymiana przekracza 14 GiB; dual-bootu pierwsza wersja nie obsługuje,
- internet. Wi-Fi da się ustawić w kreatorze. Brakujące na live ISO narzędzia (`curl`, `xz`, `gpg`) instalator po pytaniu doinstaluje sam.

## Ile to trwa i zajmuje

Pomiar z 29.12.2026: maszyna wirtualna, 4 rdzenie (Core Ultra 9 285H), 5 GiB pamięci, dysk w pliku na NVMe, pakiety z serwera na tym samym komputerze, LUKS2 i btrfs z kompresją zstd.

| | Pełny zestaw, 1917 pakietów |
|---|---|
| Instalacja od startu do końca | 13 min 26 s, z tego ok. 10 min rozpakowywanie pakietów |
| Pobranie | 5,3 GiB; tu ok. minuty, przez internet tyle, ile trwa pobranie |
| Zajęte po instalacji | 13 GiB na btrfs, ok. 26 GiB bez kompresji |
| Pamięć po zalogowaniu do Plasmy | 1,4 GiB |

W trakcie instalacji pobrane pakiety leżą na tym samym dysku i znikają dopiero na końcu.

Budowa innych kompozytorów po instalacji, poza instalatorem, na tej samej maszynie (4 rdzenie, 5 GiB pamięci): mango z cJSON i scenefx 23 s, niri 7,5 min, `xwayland-satellite` 1,5 min, waybar 3 min. Cały zestaw autora, 40 programów razem z Hyprlandem i Quickshellem: 40 min.

## Szyfrowanie dysku

Zaszyfrowane jest wszystko poza partycją EFI, także `/boot`. Hasło podajesz raz, w GRUB-ie. Pomiary, próba z pendrive'a przed instalacją i przepis na wypadek, gdy GRUB nie otwiera dysku (przy braku pamięci też pisze `Invalid passphrase`): [`docs/luks.md`](docs/luks.md).

- **GRUB czyta klawiaturę jako US.** Układ polski daje te same znaki, ale na przykład na niemieckim `y` i `z` są zamienione. Hasło może mieć tylko znaki ASCII.
- Zgubionego hasła nie da się odzyskać.
- TRIM jest domyślnie wyłączony, kreator pyta o niego osobno.
- `./install.sh --resume` pyta o hasło, gdy przerwana instalacja leży w zamkniętym kontenerze.

Bez obsługi hasło idzie przez standardowe wejście: `./install.sh --install --config plik.conf --non-interactive --passphrase-stdin`.

## Pakiety i podpisy

Instalator ma zapisany odcisk klucza Slackware. Sprawdza nim listę pakietów i osobno każdy pakiet, a niezgodność zatrzymuje instalację bez możliwości pominięcia. Lista starsza niż 30 dni wymaga potwierdzenia.

## Po instalacji

- Ekran logowania SDDM, sesja „Plasma (Wayland)”. Klawiatura jest ta sama co na konsoli, tło to gładki SteelBlue `#4682B4` jak w pierwszych wydaniach Slackware. Wszystko zmieniasz w Ustawieniach systemowych.
- Innych kompozytorów, na przykład mango i niri, instalator nie buduje, a dystrybucja ich nie ma. Można je dodać później ze źródeł: [`docs/pulpit.md`](docs/pulpit.md), „mango i niri”.
- Okna z prośbą o uprawnienia przyjmują Twoje hasło, tak jak `sudo`.
- Co z tego ustawia instalator, co słucha w sieci i co zrobić, gdy ekran logowania jest czarny: [`docs/pulpit.md`](docs/pulpit.md).
- Czas: zegar sprzętowy jest w UTC, a `ntpd` bierze czas z `pool.ntp.org` przy każdym starcie. Instalator zapisuje czas do zegara sprzętowego, gdy zgadza się z zegarem serwera pakietów; inaczej mówi o tym w podsumowaniu (typowo po Windows) i poprawi to `ntpd`, gdy komputer ma sieć. Bez `ntpd`: `chmod -x /etc/rc.d/rc.ntpd`.
- Hibernacja (zapis sesji na dysk i pełne wyłączenie) jest do wyboru w kreatorze przy pliku albo partycji wymiany, domyślnie „nie”. Zajmuje na dysku tyle, ile komputer ma pamięci. Włączenie później, `hibernation-setup on`, i czego nie robić z zahibernowanym komputerem: [`docs/hibernacja.md`](docs/hibernacja.md).
- Drukowanie jest wyłączone, tak jak w dystrybucji: `chmod +x /etc/rc.d/rc.cups`, od razu `/etc/rc.d/rc.cups start`.
- Serwer SSH jest zainstalowany, ale wyłączony. Włącza go `chmod +x /etc/rc.d/rc.sshd`, od razu `/etc/rc.d/rc.sshd start`.
- Aktualizacje na btrfs z migawkami: `slackpkg-snapshot`. Najpierw robi migawkę systemu razem z jądrem i dodaje ją do menu GRUB-a, potem uruchamia `slackpkg`.
- Programy zbudowane poza dystrybucją (SlackBuildy, własne pakiety) mogą po aktualizacji stracić bibliotekę. `slackpkg-snapshot` wypisuje na końcu, które trzeba zbudować od nowa.
- Gdy po aktualizacji coś nie działa: w GRUB-ie „Snapshots of the system”, a po zalogowaniu `slackpkg-snapshot rollback`. Katalogu `/home` to nie rusza. Szczegóły: [`docs/aktualizacja.md`](docs/aktualizacja.md).
- Bez migawek: `slackpkg update`, potem `slackpkg install-new` i `slackpkg upgrade-all`. Gdy `upgrade-all` skończy na „slackpkg was upgraded - you will need to start the upgrade process again”, wymienił dopiero sam siebie: uruchom je jeszcze raz. Na pytanie o pliki `.new` odpowiedz K (zostaw stare): w starych są ustawienia instalatora, między innymi logowanie graficzne i konsola. Serwer i klucz są już ustawione.

## Preset

Kreator zapisuje ustawienia do pliku i wczytuje je na innej maszynie; przykład: [`presets/example.conf`](presets/example.conf). Haseł w presecie nie ma, instalator pyta o nie osobno. Wartości są czytane, nigdy wykonywane.

## Rozwój

- [Projekt](docs/projekt.md): decyzje, budowa, fakty ze źródłami, ryzyka.
- [Plan](docs/plan.md): etapy, usterki wzorca i ich testy, handoff.
- [`CLAUDE.md`](CLAUDE.md): budowa kodu i zasady.
- Testy: `tests/run.sh`. Próby na dysku tylko w maszynie wirtualnej: `tests/e2e/vm.sh`, prawdziwa instalacja z zimnym startem: `tests/e2e/instalacja.sh`, aktualizacja i cofanie: `tests/e2e/aktualizacja.sh`, pulpit: `tests/e2e/pulpit.sh`, mango i niri: `tests/e2e/kompozytory.sh`.
