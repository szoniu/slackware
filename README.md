# Instalator Slackware (TUI)

Interaktywny instalator Slackware64 `-current` w terminalu, z rodziny instalatorów `void`, `gentoo`, `alpine`, `nixos`, `chimeraos`, `porteux` i `freebsd`.

> **Stan: w budowie, sprawdzony tylko w maszynie wirtualnej.** Instaluje pełny zestaw pakietów z KDE Plasma na Waylandzie: btrfs, GRUB, szyfrowany dysk, migawki przed aktualizacją, logowanie przez SDDM. mango i niri są w planie; wybrane w kreatorze zatrzymują instalację, zanim ruszy dysk. Na prawdziwym komputerze nikt go jeszcze nie uruchomił.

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

- 64-bitowe UEFI z wyłączonym Secure Bootem (32-bitowe UEFI jest odrzucane),
- **cały dysk** od 40 GB; dual-bootu pierwsza wersja nie obsługuje,
- internet. Wi-Fi da się ustawić w kreatorze. Brakujące na live ISO narzędzia (`curl`, `xz`, `gpg`) instalator po pytaniu doinstaluje sam.

## Szyfrowanie dysku

Zaszyfrowane jest wszystko poza partycją EFI, także `/boot`. Hasło podajesz raz, w GRUB-ie. Pomiary i przepis na wypadek, gdy GRUB nie otwiera dysku: [`docs/luks.md`](docs/luks.md).

- **GRUB czyta klawiaturę jako US.** Układ polski daje te same znaki, ale na przykład na niemieckim `y` i `z` są zamienione. Hasło może mieć tylko znaki ASCII.
- Zgubionego hasła nie da się odzyskać.
- TRIM jest domyślnie wyłączony, kreator pyta o niego osobno.
- `./install.sh --resume` pyta o hasło, gdy przerwana instalacja leży w zamkniętym kontenerze.

Bez obsługi hasło idzie przez standardowe wejście: `./install.sh --install --config plik.conf --non-interactive --passphrase-stdin`.

## Pakiety i podpisy

Instalator ma zapisany odcisk klucza Slackware. Sprawdza nim listę pakietów i osobno każdy pakiet, a niezgodność zatrzymuje instalację bez możliwości pominięcia. Lista starsza niż 30 dni wymaga potwierdzenia.

## Po instalacji

- Serwer SSH jest zainstalowany, ale wyłączony. Włącza go `chmod +x /etc/rc.d/rc.sshd`, od razu `/etc/rc.d/rc.sshd start`.
- Aktualizacje na btrfs z migawkami: `slackpkg-snapshot`. Najpierw robi migawkę systemu razem z jądrem i dodaje ją do menu GRUB-a, potem uruchamia `slackpkg`.
- Gdy po aktualizacji coś nie działa: w GRUB-ie „Snapshots of the system”, a po zalogowaniu `slackpkg-snapshot rollback`. Katalogu `/home` to nie rusza. Szczegóły: [`docs/aktualizacja.md`](docs/aktualizacja.md).
- Bez migawek: `slackpkg update`, potem `slackpkg install-new` i `slackpkg upgrade-all`. Serwer i klucz są już ustawione.

## Preset

Kreator zapisuje ustawienia do pliku i wczytuje je na innej maszynie; przykład: [`presets/example.conf`](presets/example.conf). Haseł w presecie nie ma, instalator pyta o nie osobno. Wartości są czytane, nigdy wykonywane.

## Rozwój

- [Projekt](docs/projekt.md): decyzje, budowa, fakty ze źródłami, ryzyka.
- [Plan](docs/plan.md): etapy, usterki wzorca i ich testy, handoff.
- [`CLAUDE.md`](CLAUDE.md): budowa kodu i zasady.
- Testy: `tests/run.sh`. Próby na dysku tylko w maszynie wirtualnej: `tests/e2e/vm.sh`, prawdziwa instalacja z zimnym startem: `tests/e2e/instalacja.sh`, aktualizacja i cofanie: `tests/e2e/aktualizacja.sh`.
