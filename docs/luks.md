# Szyfrowanie: co zmierzono

Próby z 28.12.2026 w maszynie wirtualnej na `nuc` (`tests/e2e/instalacja.sh`). Dysk udaje SSD na SATA: nieobrotowy, z TRIM, sektor logiczny 512 B, fizyczny 4 KB. GRUB 2.16, `cryptsetup` 2.8.9, dracut 113, jądro 7.3.11. Każdy wynik pochodzi z **zimnego startu** zainstalowanego systemu.

## Trzy warianty

Hasło wpisują klawisze maszyny, a czas liczy się od Enter do odpowiedzi GRUB-a.

| Wariant (`LUKS_VARIANT`) | GRUB otwiera dysk | Czas | System wstaje | Pytań o hasło |
|---|---|---|---|---|
| `luks2-argon2id` | tak | 6,0-7,0 s (635 MB pamięci) | tak | 1 |
| `luks2-pbkdf2` | WYNIK_PBKDF2 |
| `luks1` | WYNIK_LUKS1 |

## Argon2id i pamięć

`cryptsetup` dobiera pamięć sam: najwyżej 1 GB i nie więcej, niż jest wolne na live ISO. W maszynie z 5 GB wybrał 635 MB, więc na innym komputerze wybierze co innego. GRUB musi dostać tę pamięć od firmware'u, zanim ruszy system.

| Pamięć Argon2id | Maszyna 5 GB | 2 GB | 1,5 GB | 1 GB |
|---|---|---|---|---|
| 1 GB | 11,2 s | 10,6 s | 10,9 s | niesprawdzone |
| 256 MB | 3,3 s | niesprawdzone | 3,7 s | 3,6 s |

**Na prawdziwym komputerze to jest niesprawdzone.** Firmware laptopa dzieli pamięć na kawałki inaczej niż maszyna wirtualna. Przed pierwszą instalacją na sprzęcie potrzebna jest próba z pendrive'a (`plan.md`, etap 7).

## Gdy GRUB nie otwiera dysku mimo dobrego hasła

RATUNEK

## Złe hasło

GRUB wypisuje `Invalid passphrase` i pyta jeszcze raz. Sprawdzone: jedna pomyłka, potem dobre hasło, system wstaje.

## Klawiatura

GRUB czyta klawiaturę jako **US**, niezależnie od układu wybranego dla systemu. Hasło testowe `y Z @ # [ ; ' / ~` wpisane pozycjami US otwiera dysk. Skrypt `tests/e2e/uklady.sh` naciska wszystkie 94 klawisze znaków na live ISO i porównuje:

UKLADY

Hasło ustawione na układzie z różnicami i wpisane tymi samymi klawiszami w GRUB-ie będzie więc inne. Kreator mówi o tym przy haśle i przyjmuje tylko znaki ASCII, bo liter spoza niego w GRUB-ie nie da się wpisać.

## Klucz w initrd

GRUB nie przekazuje hasła dalej, więc initrd pytałby drugi raz. Dlatego w drugim slocie kontenera jest losowy klucz (4096 bajtów), a jego kopia leży w initrd.

- Powstaje od razu na zamontowanym, zaszyfrowanym dysku (`/boot/luks-keyfile`, prawa 000) i nigdzie indziej. Najpierw plik i zapis na dysk, potem slot: odwrotna kolejność po awarii zostawia slot, do którego nikt nie ma klucza.
- Do initrd trafia tylko wtedy, gdy `/boot` leży w naszym kontenerze. initrd ma prawa 600, także ten zbudowany później przez `geninitrd` w gotowym systemie (sprawdzone).
- Slot klucza ma PBKDF2 z 1000 iteracji. Losowych 4096 bajtów nie trzeba chronić przed zgadywaniem.
- Zwykły użytkownik nie przeczyta klucza, initrd ani `crypttab` (sprawdzone na koncie `jan`).

## TRIM

Domyślnie wyłączony, kreator pyta wprost. Po zgodzie `cryptroot` ma `allow_discards`, a cotygodniowy `fstrim` dociera do `/`. BEZ_ZGODY

## Skąd GRUB i dracut biorą ustawienia

- `grub-mkconfig` czyta `/etc/default/grub` i `/etc/default/grub.d/*.cfg`, ale **`grub-install` tylko `/etc/default/grub`**. `GRUB_ENABLE_CRYPTODISK=y` jest więc w obu miejscach. Kto po aktualizacji pakietu przyjmie `grub.new`, straci tę linię; `grub-install` odmówi wtedy z jasnym komunikatem.
- dracut przepisuje `crypttab` do initrd, zostawia tylko nasz kontener i zamienia `UUID=` na `/dev/disk/by-uuid/`. Opcje i ścieżka klucza zostają.
- `rc.luks` przy starcie pomija kontener otwarty już w initrd.
