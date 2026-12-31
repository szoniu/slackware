# Szyfrowanie: co zmierzono

Próby z 28.12.2026 w maszynie wirtualnej na `nuc` (`tests/e2e/instalacja.sh`). Dysk udaje SSD na SATA: nieobrotowy, z TRIM, sektor logiczny 512 B, fizyczny 4 KB. GRUB 2.16, `cryptsetup` 2.8.9, dracut 113, jądro 7.3.11. Każdy wynik pochodzi z **zimnego startu** zainstalowanego systemu.

## Trzy warianty

Hasło wpisują klawisze maszyny, a czas liczy się od Enter do odpowiedzi GRUB-a.

| Wariant (`LUKS_VARIANT`) | GRUB otwiera dysk | Czas | System wstaje | Pytań o hasło |
|---|---|---|---|---|
| `luks2-argon2id` | tak | 6,0-7,0 s (635 MB pamięci, dobrane przez `cryptsetup`); 2,6-4,2 s ze stałymi 256 MB | tak | 1 |
| `luks2-pbkdf2` | tak | 8,3 s (3,3 mln iteracji) | tak | 1 |
| `luks1` | tak | 8,8 s (3,0 mln iteracji) | tak | 1 |

Każdy przeszedł pełną instalację i wszystkie kontrole z `po-starcie.sh`, w tym zgodność `luksDump` z wyborem. Hasła ani klucza nie było w argumentach procesów, w logach ani w `/tmp`. **Domyślny jest pierwszy**, zgodnie z planem. Pozostałe ustawia się w pliku konfiguracji (`LUKS_VARIANT='luks1'`), kreator o nie nie pyta.

## Argon2id i pamięć

Zostawiony sam sobie `cryptsetup` dobiera pamięć do tego, co jest wolne na live ISO, najwyżej 1 GB. W maszynie z 5 GB wybrał 635 MB, na innym komputerze wybrałby co innego. GRUB musi dostać tyle samo od firmware'u, zanim ruszy system.

Dlatego instalator podaje stałe parametry: **256 MB, 4 iteracje, 4 wątki**. To więcej niż drugi z zalecanych zestawów w RFC 9106 (64 MB, 3 iteracje, 4 wątki).

| Pamięć Argon2id | Maszyna 5 GB | 2 GB | 1,5 GB | 1 GB |
|---|---|---|---|---|
| 1 GB | 11,2 s | 10,6 s | 10,9 s | niesprawdzone |
| 256 MB | 2,6-4,2 s | niesprawdzone | 3,7 s | 3,6 s |

**Na prawdziwym komputerze to jest niesprawdzone.** Firmware laptopa dzieli pamięć na kawałki inaczej niż maszyna wirtualna. Przed pierwszą instalacją na sprzęcie potrzebna jest próba z pendrive'a (niżej).

## Próba na prawdziwym komputerze

`tests/e2e/pendrive.sh` buduje obraz pendrive'a: GRUB z podpisanego pakietu Slackware, te same moduły co po instalacji i pusty kontener z parametrami instalatora (moduły i parametry skrypt czyta z plików instalatora). Nie potrzebuje roota i zapisuje tylko do nowego pliku. Próba niczego nie zmienia na dysku komputera.

1. **Obraz**, na Linuksie x86_64 z `glibc`. Potrzebne `cryptsetup`, `sfdisk`, `mkfs.vfat`, `mtools`, `gpg`, `tar`, `xz` i `curl`:

   ```bash
   tests/e2e/pendrive.sh obraz pendrive.img
   ```

2. **Nagranie.** To, co jest na pendrivie, przepada. Zła litera kasuje inny dysk, więc sprawdź rozmiar i model, a nie samą nazwę (zewnętrzny dysk też ma `TRAN` równe `usb`), i odmontuj partycje, które pulpit zamontował sam (`umount /dev/sdX1`):

   ```bash
   lsblk -o NAME,SIZE,MODEL,TRAN,MOUNTPOINTS
   sudo dd if=pendrive.img of=/dev/sdX bs=4M conv=fsync
   ```

3. **Start** z pendrive'a przez menu startowe firmware'u, z wyłączonym Secure Bootem (ten GRUB nie jest podpisany, tak samo jak ten z instalacji). Wpisz hasło z ekranu (`slackware`, klawiatura US), policz sekundy do odpowiedzi i zrób zdjęcie.

Liczy się pierwsze otwarcie, przed menu, bo zainstalowany system innego nie ma. Drugie podaje hasło samo i mówi, czy winna mogła być literówka.

| Na ekranie | Co to znaczy |
|---|---|
| `PASS` | firmware daje GRUB-owi 256 MB, domyślny wariant zadziała |
| `NOT PROVEN` | pierwsze otwarcie się nie udało, drugie tak: literówka albo pamięć na granicy. Uruchom jeszcze raz; gdy przy pewnym haśle wychodzi to samo, traktuj jak `FAIL` |
| `FAIL` | najpewniej brakuje pamięci. W menu wybierz „Rescue variant” |
| `RESCUE PASS` po `FAIL` | instaluj z `LUKS_VARIANT='luks2-pbkdf2'` w pliku konfiguracji |
| `RESCUE FAIL` | źle nagrany pendrive albo kłopot z jego odczytem; o pamięci to nic nie mówi |

W maszynie (`pendrive.sh proba`, 31.12.2026, GRUB 2.16-5): z 5 GB i z 512 MB `PASS`, po literówce `NOT PROVEN`, z 256 MB `FAIL`, a PBKDF2 otwiera się także wtedy. Pendrive był tam dyskiem SATA o rozmiarze 4 GB; startu z USB maszyna nie sprawdza.

## Gdy GRUB nie otwiera dysku mimo dobrego hasła

**Przy braku pamięci GRUB 2.16 pisze `Invalid passphrase`, tak samo jak przy złym haśle** (zmierzone 31.12.2026, maszyna z 256 MB). O pamięci nie wspomina.

Najpierw sprawdź układ klawiatury (niżej). Jeśli hasło na pewno jest dobre, zmień sposób liczenia hasła na PBKDF2, który pamięci nie potrzebuje. Z live ISO, bez reinstalacji:

```bash
cryptsetup luksConvertKey --key-slot 0 --pbkdf pbkdf2 /dev/sdXN
```

`/dev/sdXN` to partycja z kontenerem (`lsblk -f`, typ `crypto_LUKS`). Dane i klucz w drugim slocie zostają. Sprawdzone: po zmianie z live ISO GRUB otworzył dysk w 5,0 s i system wstał z jednym pytaniem o hasło.

## Złe hasło

GRUB wypisuje `Invalid passphrase` i pyta jeszcze raz. Sprawdzone: jedna pomyłka, potem dobre hasło, system wstaje.

## Klawiatura

GRUB czyta klawiaturę jako **US**, niezależnie od układu wybranego dla systemu. Hasło testowe `y Z @ # [ ; ' / ~` wpisane pozycjami US otwiera dysk. Skrypt `tests/e2e/uklady.sh` naciska wszystkie 94 klawisze znaków na live ISO i porównuje:

| Układ | Klawiszy z innym znakiem niż na US |
|---|---|
| `us`, `pl`, `ru` (przed przełączeniem na cyrylicę) | 0 |
| `uk` | 6 |
| `br-abnt2` | 15 |
| `jp106` | 20 |
| `es` | 25 |
| `it` | 27 |
| `de` | 29 (między innymi zamienione `y` i `z`) |
| `fr` | 50 |

Hasło ustawione na układzie z różnicami i wpisane tymi samymi klawiszami w GRUB-ie będzie więc inne. Kreator mówi o tym przy haśle i przyjmuje tylko znaki ASCII, bo liter spoza niego w GRUB-ie nie da się wpisać.

## Klucz w initrd

GRUB nie przekazuje hasła dalej, więc initrd pytałby drugi raz. Dlatego w drugim slocie kontenera jest losowy klucz (4096 bajtów), a jego kopia leży w initrd.

- Powstaje od razu na zamontowanym, zaszyfrowanym dysku (`/boot/luks-keyfile`, prawa 000) i nigdzie indziej. Najpierw plik i zapis na dysk, potem slot: odwrotna kolejność po awarii zostawia slot, do którego nikt nie ma klucza.
- Do initrd trafia tylko wtedy, gdy `/boot` leży w naszym kontenerze. initrd ma prawa 600, także ten zbudowany później przez `geninitrd` w gotowym systemie (sprawdzone).
- Slot klucza ma PBKDF2 z 1000 iteracji. Losowych 4096 bajtów nie trzeba chronić przed zgadywaniem.
- W LUKS2 slot klucza jest oznaczony jako preferowany. Bez tego initrd przy każdym starcie najpierw liczy na kluczu Argon2id ze slotu hasła: 1,4 s zamiast 0,05 s (zmierzone na kontenerze w pliku). LUKS1 priorytetów nie zna.
- Zwykły użytkownik nie przeczyta klucza, initrd ani `crypttab` (sprawdzone na koncie `jan`).

## TRIM

Domyślnie wyłączony, kreator pyta wprost. Po zgodzie `cryptroot` ma `allow_discards`, a cotygodniowy `fstrim` dociera do `/`. Bez zgody `allow_discards` nie ma, a `fstrim` obejmuje tylko partycję EFI. Sprawdzone oba przypadki.

`--resume` otwiera kontener, zanim przeczyta konfigurację, więc TRIM włącza mu dopiero potem (`cryptsetup refresh`).

## Skąd GRUB i dracut biorą ustawienia

- `grub-mkconfig` czyta `/etc/default/grub` i `/etc/default/grub.d/*.cfg`, ale **`grub-install` tylko `/etc/default/grub`**. `GRUB_ENABLE_CRYPTODISK=y` jest więc w obu miejscach. 
- `rd.luks.key` ma na końcu `:/`, czyli „w initrd”. Bez tego dracut montuje po kolei wszystkie dyski i szuka na nich klucza.
- dracut przepisuje `crypttab` do initrd, zostawia tylko nasz kontener i zamienia `UUID=` na `/dev/disk/by-uuid/`. Opcje i ścieżka klucza zostają.
- `rc.luks` przy starcie pomija kontener otwarty już w initrd.

**Pliki `.new` po aktualizacji.** Dwa z nich zawierają naszą zmianę, której nie wolno stracić:

| Plik | Co musi zostać | Co się dzieje bez tego |
|---|---|---|
| `/etc/default/grub` | `GRUB_ENABLE_CRYPTODISK=y` | `grub-install` odmawia z komunikatem, system nadal startuje |
| `/etc/default/geninitrd` | `GENERATOR=dracut` | initrd następnego jądra robi `mkinitrd`: drugie pytanie o hasło i brak TRIM, po cichu |

Od etapu 3 obu pilnuje `/etc/geninitrd.d/pre-install/10-slackware-installer.sh`, wołany przed każdym initrd ([`aktualizacja.md`](aktualizacja.md)).

**Nasz plik dla dracuta musi być ostatni.** Nazywa się `/etc/dracut.conf.d/zz-luks.conf`, bo `elogind.conf` z dracuta 112 przypisuje `install_items=` zamiast dopisywać i kasuje wszystko, co dodały pliki przed nim. Z nazwą `10-luks.conf` klucza nie było w initrd (29.12.2026, instalacja ze starszego `-current`; wykryła to kontrola initrd).
