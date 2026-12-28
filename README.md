# Instalator Slackware (TUI)

Interaktywny instalator Slackware64 `-current` w terminalu, z rodziny instalatorów `void`, `gentoo`, `alpine`, `nixos`, `chimeraos`, `porteux` i `freebsd`.

> **Stan: w budowie. Nie zainstaluje jeszcze systemu.** Działa kreator, wykrywanie sprzętu i próba na sucho. Dopóki brakuje faz z dalszych etapów, instalator odmawia startu i nie dotyka dysku.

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
- internet. Wi-Fi da się ustawić w kreatorze.

## Preset

Kreator zapisuje ustawienia do pliku i wczytuje je na innej maszynie; przykład: [`presets/example.conf`](presets/example.conf). Haseł w presecie nie ma, instalator pyta o nie osobno. Wartości są czytane, nigdy wykonywane.

## Rozwój

- [Projekt](docs/projekt.md): decyzje, budowa, fakty ze źródłami, ryzyka.
- [Plan](docs/plan.md): etapy, usterki wzorca i ich testy, handoff.
- [`CLAUDE.md`](CLAUDE.md): budowa kodu i zasady.
- Testy: `tests/run.sh`. Próby na dysku tylko w maszynie wirtualnej: `tests/e2e/vm.sh`.
