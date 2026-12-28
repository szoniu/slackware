# Instalator Slackware (TUI)

Interaktywny instalator Slackware64 `-current` w terminalu, z rodziny instalatorów `void`, `gentoo`, `alpine`, `nixos`, `chimeraos`, `porteux` i `freebsd`.

> **Stan: w budowie, tylko do maszyny wirtualnej.** Instaluje już system konsolowy z krótkiej listy pakietów (btrfs, GRUB, sieć), który służy testom. Pełny zestaw z pulpitem, szyfrowanie i migawki powstają w dalszych etapach; do tego czasu instalator odmawia ich instalacji i nie dotyka dysku.

## Co da się uruchomić

Na dowolnym live ISO Linuksa (x86_64, start w trybie UEFI), jako root:

```bash
git clone https://github.com/szoniu/slackware.git && cd slackware
./install.sh --dry-run      # kreator i plan działań, bez zmian na dysku
./install.sh --configure    # sam kreator, wynik w /tmp/slackware-installer.conf
```

Docelowo: `./install.sh` instaluje, a `./install.sh --resume` kończy przerwaną instalację. `./install.sh --help` pokazuje wszystkie opcje.

## Czego będzie wymagał

- 64-bitowe UEFI z wyłączonym Secure Bootem (32-bitowe UEFI jest odrzucane),
- **cały dysk** od 40 GB; dual-bootu pierwsza wersja nie obsługuje,
- internet. Wi-Fi da się ustawić w kreatorze. Brakujące na live ISO narzędzia (`curl`, `xz`, `gpg`) instalator po pytaniu doinstaluje sam.

## Pakiety i podpisy

Instalator ma zapisany odcisk klucza Slackware. Sprawdza nim listę pakietów i osobno każdy pakiet, a niezgodność zatrzymuje instalację bez możliwości pominięcia. Lista starsza niż 30 dni wymaga potwierdzenia.

## Po instalacji

- Serwer SSH jest zainstalowany, ale wyłączony. Włącza go `chmod +x /etc/rc.d/rc.sshd`, od razu `/etc/rc.d/rc.sshd start`.
- Aktualizacje: `slackpkg update`, potem `slackpkg install-new` i `slackpkg upgrade-all`. Serwer i klucz są już ustawione.

## Preset

Kreator zapisuje ustawienia do pliku i wczytuje je na innej maszynie; przykład: [`presets/example.conf`](presets/example.conf). Haseł w presecie nie ma, instalator pyta o nie osobno. Wartości są czytane, nigdy wykonywane.

## Rozwój

- [Projekt](docs/projekt.md): decyzje, budowa, fakty ze źródłami, ryzyka.
- [Plan](docs/plan.md): etapy, usterki wzorca i ich testy, handoff.
- [`CLAUDE.md`](CLAUDE.md): budowa kodu i zasady.
- Testy: `tests/run.sh`. Próby na dysku tylko w maszynie wirtualnej: `tests/e2e/vm.sh`, prawdziwa instalacja z zimnym startem: `tests/e2e/instalacja.sh`.
