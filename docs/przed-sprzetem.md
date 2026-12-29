# Całość przed sprzętem: co sprawdzone i czym

Etap 7 (#8). Sprawdzenie całego instalatora w maszynie wirtualnej, zanim ruszy na prawdziwy komputer. Zasada: „sprawdzone” znaczy zimny start zainstalowanego systemu albo prawdziwy przebieg w maszynie. Wynik z testu jednostkowego na zaślepkach jest osobno oznaczony, bo dowodzi tylko logiki.

## Tabela dowodów

Dowód z etapów 0-6 to przebieg z 28-29.12.2026 na live ISO Voida (`void-live-x86_64-20250202-base`) i `-current` z 28.12.2026, chyba że napisano inaczej.

| Obietnica | Dowód sprzed etapu 7 | Etap 7 |
|---|---|---|
| **Start** | | |
| Dowolny live ISO z siecią | tylko Void; nazwy pakietów innych dystrybucji ze spisów, nieuruchomione | |
| Brakujące narzędzia instalator doinstaluje | Void (`curl`, `xz`, `gpg`, `cryptsetup`) | |
| Podpisy sprawdzają się na każdym live ISO | Void (GnuPG 2.5.24); ryzyko z Fedorą tylko opisane | GnuPG 2.4.9 z domyślną polityką Fedory 45 przyjmuje podpis Slackware (kontener) |
| Odmowa przy 32-bitowym UEFI | test na zaślepkach | testy na zaślepkach, z mutacją; firmware 32-bitowego nie ma w maszynie |
| Odmowa przy włączonym Secure Boocie | test na zaślepkach | **tak**, live ISO Fedory przez podpisany shim, dysk nietknięty (`klopoty.sh secureboot`) |
| Wi-Fi w kreatorze | test na zaślepkach i wektor klucza z normy; prawdziwe połączenie nie | |
| **Kreator** | | |
| Kreator i instalacja jednym ciągiem | tylko krótka lista (etap 1); od etapu 2 kreator tylko na sucho | |
| Wstecz i zmiana wyborów | test na zaślepkach | |
| `--dry-run` nie zmienia dysku | maszyna, każdy etap | |
| `--configure` zapisuje plik, a `--install` go bierze | test na zaślepkach | |
| Preset zapisany na jednej maszynie działa na drugiej | test na zaślepkach | |
| **Dysk** | | |
| Nietknięte inne dyski | logika wyboru dysku; maszyna z jednym dyskiem | **tak**, suma całego obcego dysku z trzema brudnymi systemami bez zmian (`dwa-dyski.sh`) |
| Kolejność dysków inna po restarcie | odtworzone na kodzie i pętlach, nie na dwóch dyskach maszyny | **tak**, przerwana na `/dev/sda`, dokończona na `/dev/sdb` |
| ext4 i xfs z pełnym zestawem | nie; ext4 tylko partycjonowanie i montowanie | |
| Próg 40 GB i zapas na pakiety | policzone z pomiaru, dysk maszyny ma 45 GB | |
| **Pakiety** | | |
| Zły podpis albo suma zatrzymuje instalację | maszyna (`instalacja.sh most`), krótka lista | |
| Prawdziwy serwer pakietów | krótka lista (etap 1); pełny zestaw tylko z kopii | |
| Lista starsza niż 30 dni wymaga zgody | test na zaślepkach | |
| Brak sieci w trakcie pobierania | test na zaślepkach | **tak**: 15 s przerwy przechodzi samo; bez powrotu sieci koniec po 3 min z nazwą kroku, potem `--resume` i te same pliki |
| Pełny dysk w trakcie | test na zaślepkach | |
| **Wznowienie** | | |
| `--resume` w każdej fazie | odcięcie tylko w `pkg_install` (krótka lista) | **tak**, po fazie i po zapisaniu punktu: 16 odcięć w jednej instalacji, dwa razy (`fazy.sh`) |
| Po wznowieniu żaden plik nie jest pusty ani stary | baza pakietów i `po-starcie.sh`; treści plików nikt nie porównał z pakietami | **tak**, suma każdego pliku z zawartością pakietów (`pakiety.py`), różnice jak po instalacji bez awarii |
| `--resume` z zamkniętego kontenera, także po złym haśle | maszyna, etap 2 | |
| **System** | | |
| LUKS2 z Argon2id, jedno hasło, trzy warianty | maszyna, zimny start, etap 2 | |
| Plasma, SDDM, dźwięk, sieć, polkit, blokada, wyłączenie | maszyna, etap 4 | |
| mango i niri po wizardzie z dotfiles | maszyna, system ze stanu z 19.10.2026, etap 5 | |
| Aktualizacja, start z migawki, cofnięcie | maszyna, pełny zestaw z Plasmą, etap 4 | |
| Aktualizacja i cofnięcie, gdy są też mango i niri | aktualizacja tak (etap 5), cofnięcie nie | |
| Zegar sprzętowy i `ntpd` (#12) | nie było | **tak**, zimny start z zegarem o godzinę do przodu, poprawiony po ok. 14 s |
| Drukowanie i SSH włączane tak, jak mówi README | SSH w każdej próbie; CUPS nie | **tak** (`obietnice.sh`) |
| Aktualizacja bez migawek, zwykłym `slackpkg` | `slackpkg update` tak, `upgrade-all` nie | |

## Czego maszyna wirtualna nie sprawdzi

| Rzecz | Dlaczego nie tutaj | Co się stanie, gdy zawiedzie |
|---|---|---|
| Pamięć dla GRUB-a na Argon2id | firmware laptopa dzieli pamięć inaczej niż OVMF | GRUB nie otworzy dysku mimo dobrego hasła; ratunek bez reinstalacji: PBKDF2 z live ISO ([`luks.md`](luks.md)) |
| Karta Wi-Fi i jej firmware | w maszynie działa tylko wirtualny nadajnik | instalacja po kablu albo telefonie USB; system bez sieci do czasu dogrania firmware |
| Bateria, usypianie, wybudzanie, klapa | maszyna ich nie ma | praca do rozładowania, zawieszenie po wybudzeniu |
| Prawdziwa karta graficzna, jasność, dwa monitory | sprawdzone tylko virtio z 3D, zwykły VGA i brak sterownika | w najgorszym razie logowanie tekstowe zamiast czarnego ekranu |
| Wpis startowy w firmware | OVMF przyjmuje każdy; część laptopów gubi wpisy albo startuje tylko `EFI/BOOT` | kopia programu GRUB-a leży w `EFI/BOOT/BOOTX64.EFI` od instalacji, tam zagląda każdy firmware |
| Dysk, który przy braku prądu gubi własną pamięć podręczną | dysk maszyny zapisuje wszystko, co dostał | niepełne pliki mimo `sync`; wykryje je `fazy.sh zgodnosc`, nie baza pakietów |
| Bluetooth z prawdziwym urządzeniem, kamera, czytnik linii papilarnych | brak w maszynie | brak funkcji, system działa |
| Klawisze funkcyjne i mikrofon | brak w maszynie | jak wyżej |

## Co zebrać z wybranego komputera przed instalacją

Z live ISO na tym komputerze, bez zapisu na dysk:

1. **Model i firmware:** `dmidecode -t system -t bios -t baseboard`, tryb startu (`ls /sys/firmware/efi`, `cat /sys/firmware/efi/fw_platform_size`), stan Secure Bootu (`mokutil --sb-state`).
2. **Wpisy startowe:** `efibootmgr -v`, przed i po próbie dodania wpisu z pendrive'a.
3. **Dyski:** `lsblk -o NAME,SIZE,MODEL,SERIAL,TRAN,ROTA,DISC-GRAN,PHY-SEC,LOG-SEC,FSTYPE,LABEL`. Co na nich jest i czy jest kopia. Dysk jest kasowany w całości.
4. **Karty:** `lspci -nnk` i `lsusb`, osobno sieć, grafika, dźwięk. Do tego `dmesg | grep -iE 'firmware|error|failed'` z live ISO z nowym jądrem.
5. **Pamięć:** `free -h`, a przy GRUB-ie próba z pendrive'a: mały kontener LUKS2 z Argon2id 256 MB, otwarcie z menu GRUB-a na tym firmware.
6. **Zasilanie:** `cat /sys/power/state /sys/power/mem_sleep`, `upower -d`, czy klapa i przycisk zgłaszają zdarzenia (`acpi_listen`).
7. **Zegar:** czy był tam Windows (`hwclock -r` a prawdziwa godzina).
8. **Wi-Fi:** czy karta widzi sieć domową, w tym 5 i 6 GHz, i czy sieć wymaga WPA3. Kreator zna WPA2 i sieci otwarte.
