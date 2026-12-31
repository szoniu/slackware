# Instalator Slackware: projekt

Stan: zaakceptowany przez Macieja 28.12.2026 razem z założeniami. Etapy, testy, lista usterek wzorca i stan prac: [`plan.md`](plan.md).

## Cel

Klon repo na dowolnym live ISO z siecią, `./install.sh`, kreator w terminalu i na końcu działający Slackware64 z zaszyfrowanym dyskiem, migawkami i pulpitem. Po awarii `./install.sh --resume`. Ten sam sposób użycia co w `void` i `gentoo`.

## Decyzje Macieja (ankieta 28.12.2026)

| Temat | Decyzja |
|---|---|
| Wydanie | `-current`, a po wydaniu 16.0 przejście na stabilny serwer pakietów |
| Rola | najpierw maszyna wirtualna; sprzęt dopiero po pełnym zielonym przebiegu |
| Pulpit | Plasma 6; mango i niri buduje po instalacji wizard z dotfiles (ankieta 29.12.2026, wcześniej: instalator) |
| Dysk | LUKS + btrfs, zaszyfrowany także `/boot`; LUKS2, jeśli test w maszynie wirtualnej go potwierdzi, inaczej LUKS1 jak na Voidzie |
| Nośnik | dowolny live ISO z siecią |
| Podstawa kodu | kopia `void` z nową warstwą dystrybucji |
| Pakiety spoza dystrybucji | żadnych (ankieta 29.12.2026, wcześniej: budowane na instalowanej maszynie) |
| Testy | `nuc`, QEMU z pakietu, a do etapów pulpitu własny kontener z obrazu `localhost/qemu-virgl`; najwyżej 4 rdzenie i 6 GB pamięci, dyski w plikach w katalogu domowym, bez zmian sieci hosta oraz istniejących kontenerów i usług |

## Rozważone podejścia

1. **Kopia `void` z nową warstwą (wybrane).** Kreator, dyski, wznawianie i wykrywanie sprzętu są sprawdzone na prawdziwych maszynach. Cena: ósma kopia wspólnego kodu, więc każdą wspólną poprawkę trzeba nanieść jeszcze raz.
2. **Nakładka na oficjalny `setup`.** Najmniej kodu, ale działa tylko z oficjalnego nośnika, `setup` zadaje własne pytania i nie umie wznawiać.
3. **Najpierw wspólna biblioteka rodziny.** Poprawki robi się raz, ale zmiana dotyka wszystkich instalatorów naraz, a Slackware czeka.

## Założenia sesji (zaakceptowane razem z projektem)

1. **Pełny zestaw pakietów.** Slackware nie rozwiązuje zależności, a `Slackware-HOWTO` zaleca pełną instalację. To 1917 pakietów: 5,4 GB pobierania, 25 GB po rozpakowaniu (przed kompresją btrfs). `Slackware-HOWTO` mówi o prawie 30 GB, więc instalator wymaga dysku od 40 GB (próg własny). Krótka lista służy tylko testom etapów konsolowych.
2. **initrd robi `dracut`, nie domyślny `mkinitrd`.** `dracut 113` jest w `-current` i `geninitrd` go wspiera (`GENERATOR=dracut`), a `lib/luks.sh` z `void` ma pod niego sprawdzoną obsługę klucza i TRIM. `mkinitrd` zostaje planem awaryjnym.
3. **Migawki własnym skryptem.** `snapper` i `grub-btrfs` nie ma ani w dystrybucji, ani w zbiorze SlackBuildów dla `-current`.
4. **Subwolumeny `@`, `@home`, `@var-log`, `@snapshots`, a przy pliku wymiany także `@swap`.** `/var` nigdy osobno: baza pakietów leży w `/var/lib/pkgtools` i musi cofać się razem z systemem.
5. **Jeden ekran logowania SDDM** (poziom uruchomienia 4). Nasza sesja to Plasma; pełny zestaw dokłada własne (Xfce, labwc, Plasma na X11), a wizard swoje.
6. **Pierwsza wersja: cały dysk, UEFI 64-bit, bez Secure Boot i dual-bootu.** `README_UEFI.TXT` mówi wprost, że Slackware nie działa z włączonym Secure Bootem.
7. **Bez konfiguracji z dotfiles.** Pulpit dostaje działające minimum, resztę Maciej stawia po instalacji, jak ustalono dla `void` (void#33).

## Co już mamy, co przejmujemy, co powstaje od nowa

Liczby linii z `void`, gałąź `fix/kreator-preset` (a3973d7).

| Obszar | Skąd | Co zrobić |
|---|---|---|
| Okna dialogowe, konfiguracja, logi, haki, `gum` | `dialog.sh` 931, `config.sh` 467, `logging.sh` 80, `hooks.sh` 40 | przejąć po poprawkach z listy usterek |
| Wykrywanie sprzętu | `hardware.sh` 984 | przejąć; baza sterowników NVIDIA pominięta, bo te sterowniki są poza zakresem |
| Dyski, btrfs, montowanie | `disk.sh` 935 | przejąć tylko tryb „cały dysk”, zmienić minimalny rozmiar dysku |
| Punkty kontrolne, `try`, wznawianie | `utils.sh` 1172 | przejąć; od nowa `lib/resume.sh`: szukanie instalacji i odczyt jej ustawień |
| Ekrany kreatora | `tui/` 2754 | przejąć; zmienić pulpit, pakiety i serwer, usunąć wybór jądra i nonfree |
| LUKS | `luks.sh` 247 | przejąć i dopasować do `geninitrd` i `rc.luks` |
| GRUB | `bootloader.sh` 369 | uprościć: własny plik w `/etc/default/grub.d/` zamiast zmian w `/etc/default/grub` |
| Konta, język, strefa | `system.sh` 724; w `porteux` `lib/system.sh` | konta z `void`, a `/etc/HOSTNAME`, `lang.sh`, `rc.keymap` i `localtime` według `porteux` |
| Maszyna testowa | `omarchy-port/prototyp/vm/` | własna kopia z inną nazwą, portami i katalogiem |
| Pakiety | `rootfs.sh` 160, `xbps.sh` 347 | **od nowa**: `lib/pkg.sh` |
| Usługi | runit | **od nowa**: `lib/services.sh` (bit wykonywania w `/etc/rc.d`, `/etc/inittab`) |
| Pulpit | `desktop.sh` 1636 | **od nowa**; przejąć wiedzę o sesjach bez systemd |
| Migawki i aktualizacja | `snapper.sh` 243 | **od nowa** |
| Secure Boot, Apple, Surface, UMPC, ROG, WWAN | osobne moduły | nie kopiować w pierwszej wersji |

Z `porteux` bierzemy tylko konwencje plików Slackware. Jego sposób instalacji (moduły `.xzm`, AUFS, syslinux) tu nie pasuje.

## Przebieg instalacji

Proces zewnętrzny, na live ISO:

1. `preflight`: architektura, UEFI 64-bit, sieć, zegar, narzędzia i próba podpisu GPG na tym nośniku.
2. `disks`: partycje, LUKS, btrfs, subwolumeny, montowanie.
3. `pkg_index`: `CHECKSUMS.md5` z podpisem i lista pakietów, zapamiętane na dysku docelowym.
4. `pkg_download` i `pkg_verify`: pobranie, suma i osobny podpis `.asc` każdego pakietu.
5. `pkg_install`: `pkgtools` rozpakowane do katalogu tymczasowego, potem `installpkg --root /mnt`.

Proces wewnętrzny, w chroocie: `system_config`, `users`, `fstab`, `swap`, `initrd`, `bootloader`, `services`, `desktop`, `snapshots`, `finalize`. Wymiana jest przed initrd i GRUB-em, bo przy hibernacji oba muszą znać jej miejsce na dysku ([`hibernacja.md`](hibernacja.md)).

### Pakiety

- Odcisk klucza Slackware zapisany w repo: `EC56 49DA 401E 22AB FA67 36EF 6A44 63C0 4010 2233`.
- **Weryfikacja poza `try`.** Menu „pomiń ten krok” nie może przepuścić pakietu bez podpisu.
- **Serwer zmienia się w trakcie.** Po pobraniu instalator porównuje `CHECKSUMS.md5` z początkiem i dociąga tylko różnice.
- Podczas `installpkg` ustawione `INSIDE_INSTALLER=1`, bo inaczej pakiet jądra buduje initrd, zanim istnieje `crypttab`. initrd powstaje raz, w swojej fazie.
- `installpkg` wymaga sensownego `TERM`: bez niego działa, ale sypie błędami `tput`.

### Rozruch i szyfrowanie

- ESP w `/boot/efi`, jądro i initrd w `/boot` na zaszyfrowanym `@`. Migawka systemu obejmuje więc jądro.
- Kolejność prób w teście: LUKS2 z Argon2id, LUKS2 z PBKDF2, LUKS1. Wygrywa pierwsza, przy której GRUB otwiera dysk po zimnym starcie. **Zmierzone 28.12.2026: działają wszystkie trzy, domyślny jest LUKS2 z Argon2id** ([`luks.md`](luks.md)).
- `GRUB_ENABLE_CRYPTODISK=y` musi być zapisane PRZED `grub-install`, i to w `/etc/default/grub`: katalogu `grub.d` ten program nie czyta.
- Plik klucza w initrd usuwa drugie pytanie o hasło, jak w `void`.
- TRIM: `dracut` czyta z `crypttab` `allow-discards`, a `rc.luks` rozumie tylko `discard`. Dla dysku systemowego liczy się pierwszy zapis, bo `rc.luks` pomija otwarte kontenery.

### Aktualizacja i cofanie

W `-current` jest jeden pakiet jądra, więc aktualizacja usuwa poprzednie. Dlatego system dostaje polecenie `slackpkg-snapshot`, które:

1. pobiera listy (`slackpkg update`), a gdy jest co aktualizować, robi migawkę `@` i dodaje ją do menu GRUB-a;
2. uruchamia `slackpkg install-new` i `upgrade-all`;
3. wypisuje pliki `.new` do przejrzenia;
4. uruchamia `grub-install`, gdy zmieniła się wersja GRUB-a (wymóg z `UPGRADE.TXT`);
5. wypisuje pakiety spoza dystrybucji, którym aktualizacja zabrała bibliotekę.

Budowa, cofanie i pomiary: [`aktualizacja.md`](aktualizacja.md). Przejście na 16.0 to zmiana adresu w `/etc/slackpkg/mirrors`; sprawdzimy je dopiero po wydaniu.

### Pulpit

Plasma 6.7 w całości z dystrybucji; instalator niczego nie buduje. mango, niri i ich pasek, terminal oraz menu buduje po instalacji wizard: podział pracy i to, co wiadomo o budowie, w [`pulpit.md`](pulpit.md).

## Fakty i dowody (sprawdzone 28.12.2026)

| Fakt | Źródło |
|---|---|
| Ostatnie stabilne to 15.0 z 02.2022, nadal łatane; `-current` zmieniony 28.12.2026 | [ChangeLog 15.0](https://mirrors.slackware.com/slackware/slackware64-15.0/ChangeLog.txt), [ChangeLog -current](https://mirrors.slackware.com/slackware/slackware64-current/ChangeLog.txt) |
| Drzewo szykuje 16.0, daty wydania nie podano | [UPGRADE.TXT](https://mirrors.slackware.com/slackware/slackware64-current/UPGRADE.TXT) |
| Autor odradza `-current` do produkcji i nie obiecuje biuletynów bezpieczeństwa | [CURRENT.WARNING](https://mirrors.slackware.com/slackware/slackware64-current/CURRENT.WARNING) |
| Brak rozwiązywania zależności | [README.global_tagfile](https://mirrors.slackware.com/slackware/slackware64-current/slackware64/README.global_tagfile) |
| Oficjalny opis btrfs z `@` i `@home` | [README_BTRFS.TXT](https://mirrors.slackware.com/slackware/slackware64-current/README_BTRFS.TXT) |
| Jądro 7.3.11, GRUB 2.16, cryptsetup 2.8.9, Plasma 6.7.6, wlroots 0.20.3 | [PACKAGES.TXT](https://mirrors.slackware.com/slackware/slackware64-current/PACKAGES.TXT) |
| GRUB zna Argon2 od 2.14 | plik `NEWS` w źródłach GRUB-a 2.16 z drzewa `-current` |
| mango wymaga wlroots od 0.20.0, scenefx od 0.5.0 i wayland od 1.23.1; 15.0 ma wayland 1.20 i nie ma wlroots | [meson.build mango](https://github.com/mangowm/mango/blob/main/meson.build), PACKAGES.TXT |
| Zbiór SlackBuildów dla `-current` jest nieoficjalny; Hyprland tylko 0.10.3, niri i mango brak | [Ponce/slackbuilds](https://github.com/Ponce/slackbuilds) |

**Próby wykonane u nas:**

- 28.12.2026, etap 1: instalacja z live ISO Voida do pustej maszyny, zimny start, wznowienie po odcięciu zasilania. Opis i pułapki: [`plan.md`](plan.md), „Etap 1”.

- `installpkg --root` uruchomiony z Debiana (jednorazowy kontener) zainstalował 13 pakietów z `-current`, a `chroot` do wyniku działał. To pokazuje, że droga „dowolny live ISO” jest możliwa; pełnego zestawu i startu systemu to nie dowodzi.
- Podpis `CHECKSUMS.md5` sprawdza się w GnuPG 2.5.24 na Voidzie.

## Ryzyka

| Ryzyko | Co robimy |
|---|---|
| GRUB z Argon2 sprawdzony tylko w maszynie wirtualnej; na laptopie firmware może nie dać mu pamięci | stałe 256 MB zamiast doboru do 1 GB, próba z pendrive'a przed instalacją na sprzęcie, przepis na PBKDF2 bez reinstalacji ([`luks.md`](luks.md)) |
| Podpisy Slackware to DSA-1024 z SHA-1; system z zaostrzoną polityką (np. Fedora) może je odrzucić | próba podpisu w `preflight`, przed ruszeniem dysku, i jasny komunikat, bez obejścia. Fedora 45 (GnuPG 2.4.9, domyślna polityka) podpis przyjmuje, instalacja z niej przeszła 29.12.2026 |
| Podpis nie mówi, czy lista pakietów jest aktualna | lista starsza niż 30 dni (próg własny) wymaga potwierdzenia, a cofnięcie się listy w trakcie zatrzymuje instalację |
| Aktualizacja `-current` zrywa zgodność bibliotek | migawka przed, po niej lista programów do przebudowania, Plasma zawsze z dystrybucji |
| `nuc` niesie DNS domu | limity pamięci i rdzeni, jedna maszyna naraz, przedtem `tailnet-wolne.sh` |
| Ósma kopia wspólnych błędów | testy na każdą pozycję z listy usterek, sprawdzone mutacjami |

## Poza zakresem pierwszej wersji

Dual-boot i zmniejszanie partycji, Secure Boot, BIOS, moduły pod konkretne laptopy, sterowniki NVIDIA, tryb serwerowy, oficjalny instalator Slackware jako nośnik, własny obraz ISO.
