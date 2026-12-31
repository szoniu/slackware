# Instalator Slackware: plan etapów

Stan: zaakceptowany przez Macieja 28.12.2026, etapy 0-2 zrobione tego samego dnia, etapy 3 i 4 w nocy na 29.12.2026, etapy 5 i 6 zamknięte 29.12.2026 inaczej, niż zakładał plan. Projekt i uzasadnienia: [`projekt.md`](projekt.md). Szczegółowy plan kodu powstaje na początku każdego etapu. Terminów i nakładu tu nie ma: nie mam pomiarów, z których dałoby się je uczciwie policzyć.

## Podstawa kodu

Kod pochodzi z `void`, commit **b56e23d** (`main` po scaleniu `fix/kreator-preset`, PR #18). Plan zakładał czekanie na to scalenie; Maciej zdecydował 28.12.2026, żeby nie czekać, więc praca ruszyła od 8217f83. Drzewo plików obu commitów jest identyczne, nie było czego przenosić.

Przed etapem 2 przeczytana gałąź `fix/wznowienie-dysk-luks` (void#44-#48). Przeniesione: przeszukiwanie zamkniętych kontenerów, plik konfiguracji tworzony od nowa zamiast nadpisywania i zapis danych na dysk przed punktem kontrolnym. Kopiowania klucza przez `/tmp` nie przenosiłem, bo tutaj klucz nigdy tam nie trafia.

Przed etapem 1 porównane z `void` do **f84156b** (PR #19). Nic do przeniesienia: poprawka partycji wymiany (void#42) i sterownik `mesa` (void#38) były tu od etapu 0, a rozpoznawanie nowej partycji dotyczy dual-bootu, którego tu nie ma.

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
| Plik wymiany w `@` przy włączonych migawkach | btrfs odmawia migawki subwolumenu z aktywnym plikiem wymiany (sprawdzone w etapie 3: `Text file busy`) |
| Język, klawiatura i serwer z presetu giną po Enter, bo menu nie ma pozycji wybranej | instalacja z innymi ustawieniami niż w presecie |
| Plik `--config` o innej nazwie | `--resume` nie znajduje konfiguracji |
| `--non-interactive` nie dociera do chroota | instalacja bez obsługi staje na pytaniu |
| Nazwa sieci Wi-Fi w ścieżce pliku profilu | punkt dostępowy z `../` w nazwie wybiera, gdzie pisze root |
| `gum` rozpakowywany do stałego katalogu w `/tmp` | podłożony program uruchomi root |
| Root bez hasła, gdy pominięto jego ustawienie (Slackware) | każdy loguje się jako root |

Z dwóch przeglądów PR (28.12.2026) doszły usterki z tego samego kodu, wszystkie poprawione z testami: błąd `lsblk` traktowany jak pusty dysk, partycja albo nośnik live ISO jako `TARGET_DISK`, zignorowany błąd odczytu nowej tablicy partycji, ponowna próba z LUKS stająca na zamontowanym rootcie, `--help` rozbierający chroot trwającej instalacji, kroki pominięte przed chrootem bez śladu, próba na sucho kasująca punkty kontrolne i uruchamiająca haki, plik wymiany aktywny po odmontowaniu, Wstecz odbijające się od ekranu sieci, brak drogi bez sieci, nazwy Wi-Fi spoza ASCII, użytkownik o nazwie konta systemowego, „Preset Saved” bez zapisu. Większość jest też w void.

### Znalezione w etapie 1

Wyszły w maszynie wirtualnej, z odczytu pakietów `-current` i z dwóch przeglądów PR; każda ma test, który czerwienieje po przywróceniu błędu.

| Usterka | Skutek | Test |
|---|---|---|
| `grub-install` 2.16 zostawia stary wpis EFI, gdy zgadza się sama ścieżka programu („already registered”) | po reinstalacji maszyna nie startuje, choć instalator kończy z kodem 0. `void` ma GRUB 2.12 bez tego zachowania | `test_bootloader` |
| `mirrors.slackware.com` część żądań obsługuje sam, a część przekierowuje; `curl` bez `-L` zapisuje stronę HTML z kodem 0 | lista z jednego serwera, pakiety z drugiego | `test_pkg` |
| `installpkg` wpisuje pakiet do bazy przed rozpakowaniem i ukrywa błędy `tar` | po awarii albo przy pełnym dysku pakiet wygląda na zainstalowany | `test_pkg` |
| Skrypt pakietu `openssh` uruchamia ponownie `sshd`, a `sysvinit` budzi init, jeśli nie rozpoznają instalatora | działają na live ISO, nie w systemie docelowym | `test_pkg` |
| `geninitrd` zwraca kod `update-grub`, nie generatora | brak initrd wygląda na sukces | `test_configure` |
| Grupy użytkownika sprawdzane programem `getent` | bez pełnego pakietu `glibc` użytkownik dostaje tylko `wheel` | `test_system` |
| Drugie `--install` z nową konfiguracją przy zamontowanym celu | praca bez znajomości partycji, `fstab` bez roota | `test_progress` |
| Poprawnie podpisana, ale stara lista pakietów | porzucony serwer albo podsunięty dawny stan ze znanymi lukami | `test_pkg` |
| Lista pakietów zamrażana dopiero po pierwszym zapisie dziennika (20 pakietów) | awaria przed nim miesza dwie wersje drzewa | `test_pkg` |
| Serwer pytany drugi raz po wyczyszczeniu dysku i przy każdym wznowieniu | inny, starszy serwer albo jego awaria zatrzymuje instalację, która go nie potrzebuje | `test_pkg` |
| `! cmp -s` na live ISO bez `cmp` | pobieranie w nieskończonej pętli | `test_pkg` |
| Kontrola końcowa pada, ale faza GRUB-a zostaje zaliczona | każde `--resume` staje w tym samym miejscu | `test_configure` |
| `--non-interactive` bez terminala pada na okienku postępu | instalacja przez SSH albo z crona nie rusza | `test_livetools` |

### Znalezione w etapie 2

Wyszły w maszynie wirtualnej i w przeglądzie ultracode. Każda ma test, sprawdzony mutacją na kopii repo.

| Usterka | Skutek | Test | W void |
|---|---|---|---|
| Klucz dla initrd czeka w `/tmp` live ISO na fazę w chroocie | po awarii ginie: drugie pytanie o hasło na zawsze i osierocony slot | `test_keyfile` | tak |
| `grub-install` czyta tylko `/etc/default/grub`, a `GRUB_ENABLE_CRYPTODISK` było w `grub.d` | instalacja z LUKS staje na GRUB-ie | `test_luks` | nie, tam jest jeden plik |
| `rd.luks.key` bez `:/` | dracut przy każdym starcie montuje po kolei wszystkie dyski, także innych systemów | `test_keyfile` | tak, zgłoszone tam |
| Przerwana instalacja z innego dysku wciąż zamontowana, a kreator dostaje drugi dysk | pakiety idą do starego celu, a jego punkty kontrolne znikają | `test_progress` | tak, poprawiane tam |
| `grep -q` w potoku przy `pipefail` | „jest” czytane jako „nie ma”: fałszywy alarm o TRIM | `test_luks` | niesprawdzone |
| Hasło cudzego albo starego kontenera zostaje w pamięci | nowy dysk dostaje je bez pytania i bez sprawdzenia znaków | `test_resume`, `test_progress` | tak, poprawiane tam |
| Hasło ze znakami spoza ASCII | GRUB go nie przeczyta, system nie do uruchomienia | `test_luks` | tak |
| `--resume` na live ISO bez `cryptsetup` | trzy pytania o hasło, każde „złe” | `test_resume` | niesprawdzone |
| Cudzy kontener z LVM nie daje się zamknąć i zajmuje nazwę | właściwego nie da się otworzyć, a komunikat radzi podać hasło | `test_resume` | niesprawdzone |
| Kopie ustawień zgrane przez `--resume` zostają na live ISO po odmowie, z nazwami dysków z innego startu | następne `--install` bierze je za własny postęp | `test_install` | tak, z przeglądu void |
| Nazwa `/dev/mapper/cryptroot` zajęta przez inny kontener | przy szukaniu wygląda jak złe hasło | `test_resume` | tak, z przeglądu void |
| initrd próbuje klucza najpierw na slocie hasła | każdy start dłuższy o czas liczenia hasła | `test_keyfile` | prawdopodobnie, niesprawdzone |
| Kreator na live ISO bez `cryptsetup` wyłącza szyfrowanie, choć instalator umie go doinstalować | niezaszyfrowany dysk mimo presetu | `test_luks` | niesprawdzone |
| `--dry-run --resume` zostawia otwarty kontener | odblokowany dysk po próbie na sucho | `test_progress` | niesprawdzone |

### Znalezione w etapie 3

Pierwsza wyszła przy instalacji ze starszego drzewa, reszta w przeglądzie ultracode i w próbach. Każda ma test sprawdzony mutacją.

| Usterka | Skutek | Test |
|---|---|---|
| `elogind.conf` z dracuta 112 przypisuje `install_items=`, a nasz `10-luks.conf` ładował się przed nim | initrd bez klucza: drugie pytanie o hasło (instalator to wykrył i stanął) | `test_luks` |
| `slackpkg` kończy z 0 przy złym podpisie, milczącym serwerze, cudzej blokadzie i Ctrl+C | „nic do aktualizacji” albo „gotowe”, choć nie jest | `test_snapshots` |
| Aktualizacja przerwana między pakietami nie zostawia śladu w bazie | ponowienie kończy się sukcesem na mieszance dwóch stanów | `test_snapshots` |
| `installpkg` ukrywa błędy `tar` przy pełnym dysku | nowe pakiety bez części plików, a kontrola mówi „wstanie” | `test_snapshots` |
| Migawki czytelne dla użytkowników | stare programy suid ze znanymi lukami do uruchomienia | `test_snapshots` |
| Plik blokady w `/run` do odczytu dla wszystkich | zwykły użytkownik blokuje aktualizacje i cofanie | `test_snapshots` |
| GRUB instalowany z uruchomionej migawki | po cofnięciu dalej czyta menu z migawki | `test_snapshots` |
| Kopia zapasowa GRUB-a nadpisywana programem urwanym albo takim, z którego maszyna jeszcze nie wstała | żadnego działającego programu na partycji EFI | `test_snapshots` |
| Zdjęcie znacznika bez zapisu na dysk | brak prądu tuż po „Done” każe cofać udaną aktualizację (wyszło w maszynie) | `test_snapshots` |
| Kilka aktualizacji bez restartu | znika ostatnia migawka z jądrem, na którym maszyna wstaje | `test_snapshots` |
| Na pełnym dysku nie da się zapisać menu, więc nie da się usunąć migawki | nie ma jak zwolnić miejsca | `test_snapshots` |
| Zerwane połączenie przy pytaniu `slackpkg` znaczy dla niego „tak” | aktualizacja całego systemu bez zgody | `test_snapshots` |
| Odmowa nowych pakietów liczona jako błąd | następne aktualizacje bez własnej migawki, droga powrotu coraz starsza | `test_snapshots` |
| Drugie `rollback` przed restartem | odwraca pierwsze, wraca uszkodzony system | `test_snapshots` |
| `comm` w języku powłoki na listach posortowanych w `C` | fałszywy alarm „system może nie wstać” | `test_snapshots` |
| `/boot` albo `/usr` na osobnym subwolumenie razem z migawkami | migawka bez jądra albo programów | `test_validate` |
| Demon kluczy `gpg` z gniazdem w `/run/user/0` | po wylogowaniu roota każdy pakiet czeka 20 s (wyszło w maszynie) | `test_configure` |
| Układ btrfs z dwukropkiem na końcu przechodził walidację | instalacja staje po skasowaniu dysku | `test_validate` |

### Znalezione w etapie 4

Pierwsze trzy wyszły dopiero na pełnym zestawie albo na zrzucie ekranu; usypianie i `rpm` przy aktualizacji pełnego systemu, reszta w przeglądzie ultracode. Każda ma test sprawdzony mutacją.

| Usterka | Skutek | Test |
|---|---|---|
| Kontrola końcowa zakłada jeden plik w linii `initrd`, a pakiety z mikrokodem procesora dokładają dwa | dobra instalacja kończy się błędem | `test_configure` |
| SDDM pokazuje najpierw sesje X11 | nowe konto trafia do Plasmy na X11 | `test_desktop` |
| Okna administratora chcą hasła roota, choć użytkownik ma `sudo` | dwa różne hasła do tego samego | `test_desktop` |
| Kreator bez terminala (np. `ssh` bez `-t`) wraca w kółko do pierwszego ekranu | log zapełnia pamięć live ISO; dotąd zasłaniała to bramka | `test_install` |
| Mapy konsoli `et` i `la-latin1` mają w XKB nazwy innych krajów, a `cz`, `sk` i `hu` bez wariantu to QWERTZ | na ekranie logowania inna klawiatura niż na konsoli, hasło nie przechodzi | `test_desktop` |
| Jedyny preset w repo wybiera mango i niri | instalacja z niego zawsze kończy się odmową, dopiero po wpisaniu YES | `test_install`, `test_preset_wizard` |
| Prawa plików z `umask` live ISO | przy 077 Plasma nie czyta układu klawiatury ani koloru | `test_install` |
| Włączony Secure Boot niesprawdzany, a wymóg był tylko zdaniem na ekranie | cała instalacja, po której firmware odrzuca GRUB-a | `test_hardware` |
| Próg 40 GB nie liczy wymiany ani tego, że ext4 nie kompresuje | brak miejsca przy końcu instalacji, na dysku już skasowanym | `test_validate` |
| Bezczynna Plasma usypia komputer po 15 minutach, także w środku `slackpkg-snapshot` | wymiana pakietów staje w połowie do obudzenia, a przy pustej baterii zostaje mieszanka dwóch stanów | `test_snapshots` |
| Kontrola po aktualizacji bierze plik, który skrypt `rpm` sam usuwa, za niepełny pakiet | „THE SYSTEM MAY NOT START” po dobrej aktualizacji | `test_snapshots` |
| Skrypty `pipewire` i `kscreenlocker` wołają `killall` bez warunku | kończą programy live ISO | `test_pkg` |

### Znalezione w etapie 5

| Usterka | Skutek | Test |
|---|---|---|
| Aktualizacja zabiera biblioteki programom spoza dystrybucji i nic o tym nie mówi | kompozytor nie wstaje, dowiadujesz się przy logowaniu | `test_snapshots` |
| `upgrade-all` zostawia pakiety, które Slackware usunął; z czasem tracą biblioteki | rada „zbuduj od nowa” dla czegoś, czego nikt nie buduje (wyszło w maszynie: `kcalutils`) | `test_snapshots` |

Poza etapem, w ekranie Wi-Fi (PR 9). Obie usterki są też w kodzie, z którego powstał (`void`):

| Usterka | Skutek | Test |
|---|---|---|
| `wpa_passphrase` 2.11 z live ISO Voida (02.2025) czyta hasło tylko z terminala, nie z potoku | każde hasło do Wi-Fi odrzucone jako złe | `test_wifi` |
| Działający na live ISO `wpa_supplicant -M` trzyma kartę, a w argumentach nie ma jej nazwy | nasz nie rusza (kod 255), połączenie nieudane mimo dobrego hasła | `test_wifi` |

### Znalezione w etapie 7

| Usterka | Skutek | Test | W void |
|---|---|---|---|
| Podgląd cudzych partycji przez `mount -o ro` odtwarza dziennik ext4, xfs i btrfs, czyli zapisuje | kreator i `--resume` zmieniają inne dyski w komputerze; pod zahibernowanym systemem niszczy to jego pliki | `test_hardware`, `test_resume`, `dwa-dyski.sh` | tak, ten sam kod |
| Prąd odcięty zaraz po `useradd`: konto jest już na dysku, `/home/<konto>` (osobny subwolumen) jeszcze nie, a `--resume` uznaje konto za gotowe | instalacja kończy się sukcesem, użytkownik nie ma katalogu domowego (wyszło w maszynie, `fazy.sh`) | `test_system` | tak, ten sam kod |
| `ntpd` ze źródłem `127.127.1.0` z pakietu po pięciu minutach bez sieci zużywa na nie jedyną dużą poprawkę | laptop po Windows, który łączy się z Wi-Fi po zalogowaniu: `ntpd` kończy pracę, zegar zostaje przesunięty o godzinę (#12) | `test_clock`, próba w maszynie | nie dotyczy |
| `--install`, gdy pod `/mnt/slackware` wisi inny system | wybrany dysk sformatowany, a Slackware instaluje się na tym drugim, bez zgody | `test_progress` | tak samo zbudowane, niesprawdzone |
| `lsblk` podaje w `MOUNTPOINT` jeden z kilku punktów montowania | dysk z działającym systemem na btrfs przechodzi jako cel | `test_hardware` | prawdopodobnie |
| `tar` live ISO ustala właścicieli plików po nazwie, według własnego `/etc/passwd` | po instalacji z Fedory albo Debiana pliki `polkitd` i `messagebus` należą do nikogo; na Voidzie prawie nie widać | `test_pkg` | nie dotyczy (`xbps`) |
| `--resume` wymaga sieci, choć wszystkie pakiety są na dysku, i nie ma jak ustawić Wi-Fi; profil sieci ginie razem z `/tmp` | laptop z samym Wi-Fi nie dokończy instalacji po odcięciu prądu | `test_hardware`, `test_install`, `test_progress` | niesprawdzone |
| Pod systemd montowania są wspólne: kopia celu trafia do przestrzeni ok. 20 usług i zostaje tam po odmontowaniu | zaszyfrowany kontener otwarty po „udanej” instalacji (wyszło na live ISO Fedory) | `test_disk`, `instalacja.sh calosc` z Fedory | prawdopodobnie, na live ISO z systemd |
| `tar` z poprawką CVE-2025-45582 nie pisze przez dowiązanie z `..`, a takie jest `/var/log/setup`; `installpkg` ukrywa błąd | z live ISO Fedory 45 cicho giną cztery pliki, w tym skrypt certyfikatów: HTTPS nie działa. Teraz każdy zgubiony plik trafia do podsumowania | `test_pkg` | nie dotyczy (`xbps`) |
| Przy wymianie na dysku Plasma proponuje „Zahibernuj”, a jądro nie wie, skąd wstać | komputer zapisuje pamięć, wyłącza się i startuje od zera: niezapisana praca przepada. Wyłączone, kreator przestał ją obiecywać | `test_desktop`, `pulpit.sh hibernacja` | niesprawdzone |
| Router z WPA2 i WPA3 naraz, a profil ma tylko wyliczony klucz | Wi-Fi się nie łączy (zgłoszone z prawdziwego T490s) | `test_wifi`, `wifi.sh … mieszana` | już poprawione |
| xfs po `sync` trzyma nowy katalog tylko w dzienniku, do pół minuty, a `--resume` szuka instalacji bez odtwarzania dziennika | instalacja na xfs przerwana zaraz po partycjonowaniu jest niewidoczna; skutek uboczny `mount_untouched`, znaleziony przy przenoszeniu go do `void` | `test_checkpoint`, `fazy.sh` na xfs | poprawione razem z podglądem |
| Skrypty pakietów robią `chown` po nazwie, a działają na live ISO | z Voida `/var/log/wtmp` należy do grupy 14, czyli `uucp` (znalezione przez `multiboot`) | `test_pkg`, porównanie właścicieli w `fazy.sh` | nie dotyczy |
| dracut wpisuje do initrd opcje montowania z live ISO, a pod SELinuksem jest wśród nich `seclabel` | z live ISO Fedory system na ext4 nie wstaje (znalezione przez `multiboot`) | `test_configure`, instalacja ext4 z Fedory | prawdopodobnie, na live ISO z SELinuksem |
| Firmware nie przyjmuje wpisu EFI | instalacja staje przed skopiowaniem GRUB-a do `EFI/BOOT`, skąd ruszyłby sam | `test_snapshots`, `test_bootloader` | nie dotyczy |
| Hasła kont wpisywane na klawiaturze live ISO, a czytane na wybranej | przy innym układzie nie da się zalogować; kreator teraz o tym mówi | brak, to tekst | tak |
| Esc przy migawkach i w pytaniu zapasowym znaczy „nie”, a ext4 po drodze zmienia odpowiedź domyślną | system bez migawek albo bez szyfrowania, choć nikt tego nie wybrał | `test_preset_wizard`, `test_gum` | częściowo |
| `whiptail` wyłącza Ctrl+C w odliczaniu i ucina długie okna | nie działa ostatnie wyjście przed skasowaniem dysku | `test_gum` | tak |
| Sieć Wi-Fi wpisana ręcznie nie jest oznaczana jako ukryta | nie łączy się ani live ISO, ani zainstalowany system | `test_wifi` | tak |
| „Start fresh” zostawia wartości z wczytanego presetu | na przykład krótka lista pakietów, której żaden ekran nie pokazuje | `test_preset_wizard` | tak |
| initrd budowany przez pakiet jądra w połowie aktualizacji | mieszanka starych programów i nowych bibliotek; teraz na końcu powstaje jeszcze raz | `test_snapshots` | nie dotyczy |
| Własny wpis w menu albo drugi zaszyfrowany dysk przed systemowym | fałszywe „THE SYSTEM MAY NOT START” po dobrej aktualizacji | `test_snapshots` | nie dotyczy |
| Partycja zamontowana przez `/dev/disk/by-*` i wymiana pod nazwą `dm-N` nierozpoznane przy zwalnianiu dysku (#11) | tablica partycji zapisana na zajętym dysku | `test_disk` | tak |
| Nieudany odczyt subwolumenów brany za ich brak (#11) | instalacja idzie dalej w innym miejscu niż istniejące `@` | `test_disk` | tak |

| `mount -o ro` nie wystarcza do podglądu: ext4 zapisuje licznik błędów w superbloku także wtedy | na cudzym dysku zostaje ślad; partycja jest teraz zablokowana do zapisu aż do odmontowania | `test_hardware`, `dwa-dyski.sh` | poprawione razem z podglądem |
| `fsfreeze` bierze dowolny katalog, a przy próbie na sucho cel nie jest zamontowany | zamrożony zostałby system plików, na którym stoi live ISO (znalezione w przeglądzie, nie zdarzyło się) | `test_checkpoint` | poprawione |
| Katalog domowy po przerwanym `useradd` dostawał prawa, zanim znany był właściciel | użytkownik bez dostępu do własnego katalogu | `test_system` | poprawione |
| Nazwa z polską literą przechodziła przy angielskim języku live ISO | konto albo host z nazwą, której reszta systemu nie przyjmie | `test_validate` | poprawione |
| Pytanie o Wi-Fi przy wznowieniu, choć brakowało tylko serwera nazw; bez karty Wi-Fi okno za oknem | wznowienie po kablu zatrzymane na zbędnym pytaniu | `test_install` | poprawione |
| `useradd` i `chpasswd` piszą `/etc/shadow` obok, jako `shadow.cioXXXXXX`, i zmieniają nazwę; prąd odcięty pomiędzy | w gotowym systemie zostaje na zawsze kopia z hashami haseł (czyta ją root i grupa `shadow`); wyszło w ostatnim łańcuchu `fazy.sh` | `test_system`, `fazy.sh` | tak samo zbudowane, niesprawdzone |
| `--resume` pomijał po cichu partycję, której nie dało się zamontować do podglądu | „nic nie znaleziono” i kreator od nowa, choć przerwana instalacja jest na dysku; teraz staje i podaje nazwę | `test_resume`, `test_install` | niesprawdzone |
| Lista zgubionych plików szła przez `<(…)`, a uwagi z faz przed chrootem leżały tylko w `/tmp` live ISO | błąd listowania wyglądał jak „nic nie zginęło”, a po odciętym prądzie nikt się o brakach nie dowiadywał | `test_pkg`, `test_checkpoint` | uwagi: prawdopodobnie |
| Nieudana przebudowa initrd po aktualizacji zostawiała stary plik, a kontrola go przyjmowała; po aktualizacji na dwa razy nie budował się wcale | system startuje z mieszanki starych programów i nowych bibliotek, a polecenie melduje sukces | `test_snapshots` | nie dotyczy |
| Firmware bez trwałych wpisów startuje z `EFI/BOOT`, a wymiana GRUB-a tej kopii nie ruszała | komputer na zawsze zostaje na GRUB-ie z dnia instalacji, także po poprawkach bezpieczeństwa | `test_snapshots`, `aktualizacja.sh bez_wpisu` | nie dotyczy |
| Kontrola menu po aktualizacji patrzyła tylko na ostatni plik z linii `initrd` | brakujący mikrokod zatrzymuje GRUB-a, a kontrola mówi „w porządku” | `test_snapshots` | nie dotyczy |
| `blockdev` i `fsfreeze` nie były wśród wymaganych narzędzi live ISO | bez nich `--resume` niczego nie widzi, a xfs po odciętym prądzie ginie z oczu | `test_livetools` | niesprawdzone |

### Znalezione przy hibernacji (#13)

| Usterka | Skutek | Test | W void |
|---|---|---|---|
| Start z `noresume` (każda migawka z menu) nie patrzy na zapisany obraz, a znak obrazu zdejmuje dopiero `swapon` pod koniec `rc.S` | prąd odcięty pomiędzy: następny zwykły start wstaje ze starej pamięci: na btrfs znika wszystko, co zapisano pomiędzy, na ext4 system plików jest uszkodzony | `test_hibernation`, `hibernacja.sh obcy` i `bez_haka` | niesprawdzone |
| Hak tylko w initrd systemów z hibernacją, a migawka startuje ze swoim, starszym | migawka sprzed włączenia hibernacji zostawia stary obraz (znalezione w przeglądzie) | `test_hibernation` | nie dotyczy |
| Odmowa w fazie wymiany kończyła się przed założeniem blokady | hibernacja wybrana, nieustawiona i mimo to proponowana przez Plasmę (znalezione w przeglądzie) | `test_hibernation` | nie dotyczy |
| Po `slackpkg-snapshot rollback`, a przed restartem menu jest już z migawki, a Plasma dalej proponuje hibernację | komputer zapisuje pamięć i startuje od zera (znalezione w przeglądzie) | `test_snapshots`, `hibernacja.sh cofniecie` | nie dotyczy |
| Po aktualizacji jądra, a przed restartem następny start odrzuca zapisaną pamięć | niezapisana praca przepada, a Plasma może zahibernować sama (zmierzone; pytanie postawił przegląd) | `test_hibernation`, `hibernacja.sh jadro` i `zmiany` | niesprawdzone |
| Własny moduł dracuta leżałby w katalogu, który Slackware przeniósł między dracutem 112 a 113 | initrd po zwykłej aktualizacji bez naszego haka | `test_hibernation`, `hibernacja.sh jadro` | nie dotyczy |
| Narzędzie uruchomione po instalacji przyjmowało jawną partycję wymiany obok zaszyfrowanego systemu | pamięć razem z kluczem do dysku zapisana jawnie | `test_hibernation` | nie dotyczy |

### Zasady na przyszłość z tej samej listy

- Weryfikacja podpisu nigdy nie idzie przez `try` z opcją „pomiń” (gentoo#9).
- Odmontowanie i ponowne rozpakowanie musi odtworzyć WSZYSTKIE subwolumeny (gentoo#12).
- Funkcja nie kończy się samym testem `[[ … ]] && …` (void, `CLAUDE.md`).

## Maszyna testowa na `nuc`

- **Bez systemd (druga maszyna, Void):** ta sama maszyna w kontenerze Dockera, obraz `vm-slackware` z `tests/e2e/Containerfile` (`vm.sh obraz`), te same limity i porty.
- `tests/e2e/vm.sh`, opis w nagłówku. QEMU z pakietu (na AlmaLinux 10 `/usr/libexec/qemu-kvm`) jako jednostka `systemd --user` o nazwie `vm-slackware`, z twardym limitem 4 rdzeni i 6 GB (gość ma 5 GB). Jedna maszyna naraz, przedtem `tailnet-wolne.sh`.
- Własne: katalog `~/vm/slackware`, SSH na 127.0.0.1:2231, VNC na 127.0.0.1:5903. Nietykalne: `~/vm/omarchy-port`, `~/vm/instalatory`, kontenery `vm-void-omarchy*` i `vm-instalatory`, porty 2229, 2230, 2239, 5901, 5902.
- Live ISO: `void-live-x86_64-20250202-base` z sumą SHA-256. Skrypt loguje się na konsoli szeregowej i wpuszcza klucz SSH.
- `gosc.sh` kasuje dysk, ale tylko ten z numerem seryjnym nadanym przez `vm.sh`.
- Dysk maszyny udaje SSD na SATA (`/dev/sda`): nieobrotowy, z TRIM, sektor fizyczny 4 KB. Dysk virtio przedstawiał się jako obrotowy i kreator nie pytał o TRIM.
- GRUB i firmware piszą też na konsolę szeregową, więc skrypt widzi pytanie o hasło w `serial.log`. QEMU kolejkuje klawisze: po dłuższym tekście trzeba odczekać.
- **Etapy pulpitu (4-6) w kontenerze** z obrazu `localhost/qemu-virgl`, który już jest na `nuc` (zgoda Macieja 28.12.2026: własna nazwa, bez roota, porty tylko na 127.0.0.1). QEMU z AlmaLinux nie ma `virtio-vga-gl`, a mango i niri potrzebują akceleracji 3D. Informacja od sesji koordynatora i z komentarza w `vm.sh`; sam tego jeszcze nie sprawdziłem.
- Pakiety z zamrożonej kopii drzewa (obraz DVD `-current` 5,5 GB z [slackware.nl](https://slackware.nl/slackware/slackware64-current-iso/), `vm.sh drzewo`), żeby dwa przebiegi dawały ten sam wynik. Podaje je `serwer.py` w tej samej jednostce co QEMU; maszyna widzi go jako `https://10.0.2.2:8443`. Obraz nie ma katalogów `extra`, `pasture` i `testing`, więc `slackpkg update` wypisuje dla nich 404. Osobny przebieg z prawdziwego serwera przed końcem etapu 1 i 7.

## Etapy

Każdy etap to osobny PR. Zielony znaczy: test po **zimnym starcie zainstalowanego systemu**, nie kod wyjścia instalatora.

### Etap 0: szkielet i maszyna testowa (zrobiony 28.12.2026)

- Kopia z `void`, zmiana nazw, usunięcie modułów spoza zakresu, poprawki z listy usterek, `CLAUDE.md`, `README.md`, maszyna testowa.
- Od nowa: `lib/resume.sh`, odczyt konfiguracji bez wykonywania, `bootloader.sh` z własnym plikiem w `/etc/default/grub.d/`, zram według `/etc/default/zram`.
- Bramka: dopóki brakuje funkcji z `PLANNED_FUNCTIONS`, instalator odmawia startu, także z `--force`.
- **Wynik:** testy jednostkowe i `shellcheck` zielone na gospodarzu i w maszynie (tam bez `shellcheck`). Na `nuc` live ISO wstaje, skrypt wchodzi przez SSH, `gosc.sh` przechodzi 49 z 49 na prawdziwym dysku maszyny (btrfs, ext4, LUKS1, wznowienie, ponowna próba po nieudanej), a kreator przechodzi na konsoli od początku do końca na sucho.

### Etap 1: system konsolowy (zrobiony 28.12.2026)

- `lib/pkg.sh`, `lib/livetools.sh`, `lib/initrd.sh`, `lib/services.sh`, konfiguracja systemu w `lib/system.sh`. btrfs z subwolumenami, bez szyfrowania, krótka lista 115 pakietów (`data/packages-minimal.txt`).
- **Decyzja Macieja (ankieta 28.12.2026):** brakujące `curl`, `xz` i `gpg` instalator doinstalowuje sam po jednym pytaniu. Sprawdzone na Voidzie; nazwy pakietów dla Debiana, Fedory, Archa, openSUSE i Alpine sprawdzone w ich spisach, ale nie uruchomione (etap 7).
- **Decyzja Macieja (ankieta 28.12.2026):** `sshd` jest wyłączony, wbrew domyślnemu ustawieniu dystrybucji. Próba pokazała, że root nie loguje się hasłem, ale użytkownik z `sudo` tak. `instalacja.sh zimny` włącza go tylko na potrzeby testu.
- **Test (zimny start):** system wstaje do logowania, root i użytkownik logują się na konsoli, sieć i DNS działają, `findmnt` pokazuje `@`, `@home`, `@var-log` i `@snapshots`, `slackpkg update` przechodzi. Całość robi `instalacja.sh calosc`.
- **Awaria:** zasilanie odcięte po ok. 60 pakietach, potem nowe live ISO i `--resume`. System plików ten sam (UUID), instalacja się kończy, system wstaje. Dziennik po odcięciu miał 40 pozycji, więc 20 pakietów poszło drugi raz. To samo po odcięciu przy 9 pakietach, zanim dziennik powstał.
- **Zepsuty most:** podmieniona lista sum zatrzymuje instalację przed ruszeniem dysku, podmieniony pakiet przed zainstalowaniem czegokolwiek. Pominąć się nie da.
- **Przebieg z prawdziwego serwera** (`mirrors.slackware.com`, uruchomiony ręcznie na konsoli): pytanie o narzędzia, okna postępu, instalacja, zimny start i `slackpkg update` przechodzą. Instalator wybrał serwer `ftp.slackware.pl` i trzymał się go do końca.
- Czas w maszynie (4 rdzenie, pakiety z lokalnego serwera): ok. 4 minuty, z czego ok. 2 minuty `installpkg`. Pełny zestaw zmierzymy w etapie 4.

### Etap 2: szyfrowanie (zrobiony 28.12.2026)

- LUKS, `crypttab`, plik klucza, `geninitrd` z dracutem, TRIM jako świadomy wybór, `--resume` dla zamkniętego kontenera, `--passphrase-stdin` do instalacji bez obsługi. **Pomiary i fakty: [`luks.md`](luks.md).**
- **Wynik:** wszystkie trzy warianty startują po zimnym uruchomieniu z jednym pytaniem o hasło. Domyślny jest pierwszy, LUKS2 z Argon2id.
- **Bramka:** dracut daje pewny start, więc `mkinitrd` nie był potrzebny i decyzja z projektu zostaje.
- **Awaria:** zasilanie odcięte przy 61 pakietach, potem nowe live ISO. `--resume` ze złym hasłem zatrzymuje się z nazwą zamkniętej partycji i niczego nie zmienia, z dobrym kończy instalację na tym samym systemie plików (UUID bez zmian), a system wstaje z kompletem kontroli. To samo z klawiatury i z oknami, po odcięciu przy 28 pakietach: jedna pomyłka w haśle, potem dobre, instalacja do końca, zimny start.
- **Zepsuty most:** złe hasło w GRUB-ie (pyta ponownie), przejście z live ISO na PBKDF2 (startuje), `geninitrd` w gotowym systemie (klucz i prawa 600 zostają).

- **Wiadomo z etapu 1 (z prawdziwych startów):**
  - `initrd_build` ustawia `GENERATOR=dracut` w `/etc/default/geninitrd` i ogląda wynik przez `lsinitrd`. Zmienna `INSIDE_INSTALLER` musi być wtedy nieustawiona, bo `setup.01.mkinitrd` wraca z nią do `mkinitrd`.
  - `btrfs`, `dm-crypt`, `virtio`, NVMe, AHCI, `vfat` i `efivarfs` są w jądrze 7.3.11 na stałe. initrd `--hostonly` ma ok. 17 MB z `zstd` (21 MB z `gzip`) i powstaje w chroocie na jądrze live ISO (Void 6.x), nie na jądrze Slackware.
  - `dracut` wybiera `zstd`, a gdy go nie ma, `gzip -9` (ok. 40 s). Program `strings` z `binutils` jest potrzebny `geninitrd` do odczytu wersji jądra.
  - `hostonly_cmdline=yes` (ustawienie Slackware) zapisuje w initrd `root=UUID=…` i `rootflags=…,subvolid=256,subvol=/@`. Przy LUKS trzeba sprawdzić, co trafi tam obok `rd.luks.*` z GRUB-a, a **etap 3** ma sprawdzić, czy przy starcie z migawki te wartości nie wygrają z `rootflags` z menu (niesprawdzone).
  - Klawiatura w initrd: `dracut` sam bierze mapę z `/etc/rc.d/rc.keymap` (`etc/vconsole.conf` w initrd ma `KEYMAP="pl"`), więc hasło do LUKS w initrd powinno iść na wybranym układzie. Układ przy pytaniu GRUB-a jest niesprawdzony (zwykle US), a hasło ustawia się na układzie live ISO.
  - `geninitrd` kasuje osierocone initrd oraz moduły, a na końcu sam woła `update-grub`. Od #14 to jest wyłączone i menu pisze nasz hak ([`aktualizacja.md`](aktualizacja.md)).
  - GRUB czyta jądro z btrfs ze skompresowanego `@` (`/@/boot/…`) i sam dodaje `rootflags=subvol=@`. W menu są dwa wpisy tego samego jądra: dowiązanie `vmlinuz-generic` i plik z wersją.
  - Po `grub-install` sprawdzaj wpis EFI po identyfikatorze partycji, nie po nazwie (lista usterek wyżej).
  - Bramka przepuści LUKS, gdy powstanie `resume_open_luks` (część `luks` w `PLANNED_FUNCTIONS`), czyli `--resume` dla zamkniętego kontenera.
  - `instalacja.sh zimny` i `wznow` montują `/dev/vda2` wprost. Dla LUKS muszą najpierw otworzyć kontener, a hasło przy starcie wpisać przez `vm.sh qmp type`.

- **Wiadomo z etapu 0:**
  - `/etc/default/geninitrd` ma domyślnie `GENERATOR=mkinitrd`, a dla dracuta `--hostonly` i `KERNEL=/boot/vmlinuz-generic`. Wynik to `/boot/initrd-<wersja>.img`.
  - `--resume` nie szuka instalacji w zamkniętym kontenerze LUKS: widzi tylko ext4, xfs i btrfs. Trzeba dodać pytanie o hasło dla partycji `crypto_LUKS`.
  - Plik klucza powstaje w `/tmp` live ISO. Po restarcie i `--resume` już go nie ma, więc gotowy system pyta o hasło dwa razy, a w kontenerze zostaje nieużywany slot. Do rozwiązania razem z `--resume` dla LUKS.

### Etap 3: aktualizacja i cofanie (zrobiony 29.12.2026)

- Na systemie: `slackpkg-snapshot`, migawki w menu GRUB-a, wymiana GRUB-a z kopią zapasową, pilnowanie dwóch ustawień, czarna lista dla znacznika `_sinst`. Budowa i uzasadnienia: [`aktualizacja.md`](aktualizacja.md).
- **Starsze drzewo:** podpisany stan `-current` z 19.10.2026 z lustra, które się zatrzymało (`vm.sh starsze`). Jądro 7.2.11, GRUB 2.16-4, dracut 112, starsze `pkgtools` i `slackpkg`. Gdy to lustro zniknie, trzeba znaleźć inne: `slackware.uk/cumulative` ma stare pakiety, ale nie stare podpisane listy.
- **Test na LUKS z plikiem wymiany (`calosc`):** aktualizacja 7.2.11 -> 7.3.11, zimny start, start z migawki z menu, trwałe cofnięcie, zimny start. Suma każdego z ok. 51 tysięcy plików jak przed aktualizacją, baza pakietów zgodna z dyskiem. Potem aktualizacja jeszcze raz. To samo krótko bez szyfrowania.
- **Awaria:** zasilanie odcięte, gdy stare jądro już znikło; Ctrl+C w połowie; zerwane SSH (aktualizacja dobiega końca).
- **Zepsuty most:** uszkodzony initrd (panika jądra), ratunek z menu i cofnięcie; uszkodzony program GRUB-a razem z brakiem jego modułów, startuje kopia z `EFI/BOOT`.
- **Plik wymiany:** btrfs odmawia migawki subwolumenu z aktywnym plikiem (potwierdzone), więc leży na `@swap`. Zakaz łączenia go z migawkami zniknął z kreatora.
- **Rozstrzygnięte pytanie z etapu 1:** `rootflags` z menu wygrywa z zapisanym w initrd, bo dracut bierze ostatnią wartość, a wiersz jądra czyta po plikach z initrd.

### Etap 4: pełny zestaw i Plasma (zrobiony 29.12.2026)

- `lib/desktop.sh`: poziom uruchomienia 4, Plasma na Waylandzie jako pierwsza sesja, klawiatura z kreatora na ekranie logowania i w Plasmie, kolor `#4682B4` (#9), hasło użytkownika w oknach administratora. Resztę daje dystrybucja. Podział i uzasadnienia: [`pulpit.md`](pulpit.md).
- **Test po zimnym starcie na LUKS (`pulpit.sh calosc`):** logowanie przez SDDM klawiszami, sesja `wayland` w elogind, PipeWire z prawdziwym wyjściem, rozłączenie i połączenie sieci z apletu, okno polkit, blokada ze złym i dobrym hasłem, wyłączenie z menu. Kolor sprawdzany co do piksela.
- **Nieznana karta (void#38):** trzy próby na kartach, których instalator nie rozpoznaje. virtio z 3D: Plasma na karcie. Zwykły VGA bez 3D: Plasma na Waylandzie rysowana przez procesor (`llvmpipe`). Karta bez sterownika w jądrze (zablokowany moduł, nie ma `/dev/dri`): SDDM czeka, a na monitorze jest zwykłe logowanie tekstowe.
- **Bluetooth:** w maszynie nie ma kontrolera. Z wirtualnym (`hci_vhci`) `rc.bluetooth` uruchamia `bluetoothd`, a ten odpowiada na magistrali. Parowanie niesprawdzone.
- **Migawki na pełnym zestawie:** ze stanu z 19.10.2026 do 28.12.2026 (1009 pakietów, jądro 7.2.11 -> 7.3.11, 32 minuty) przy zalogowanej, bezczynnej Plasmie, potem start z migawki i cofnięcie, po którym suma każdego pliku jest jak przed aktualizacją. Osobno 13 pakietów z prawdziwego serwera (`ftp.slackware.pl`) i cofnięcie. Po każdym zimnym starcie logowanie do Plasmy. Gdy maszyna zgasła w połowie wymiany, system nie miał pulpitu, a migawka z menu wstała z działającą Plasmą.
- **Kreator** przechodzi cały na konsoli maszyny, z zrzutem każdego ekranu.

### Etapy 5 i 6: mango i niri (zamknięte jedną próbą 29.12.2026)

- **Decyzja Macieja (ankieta 29.12.2026):** instalator nie buduje mango ani niri. Robi to po instalacji wizard z prywatnych dotfiles, który ma już przypięte wersje, sumy i przebudowę. Dawny plan (własny katalog `slackbuilds/`) jest nieaktualny. Uzasadnienie i to, co zostaje osobom bez tego wizarda: [`pulpit.md`](pulpit.md), „mango i niri”.
- Z instalatora zniknęły: ekran sesji, `ENABLE_MANGO`, `ENABLE_NIRI`, faza `desktop_build` i znacznik `_sinst`. Bramka niedokończonych faz zostaje na przyszłość.
- **`slackpkg-snapshot`** wypisuje pakiety spoza dystrybucji, którym zabrakło biblioteki, a osobno te, które Slackware usunął ([`aktualizacja.md`](aktualizacja.md)). Niczego nie przebudowuje (ankieta 29.12.2026).
- **Próba na LUKS, każdy wynik po zimnym starcie:** system z tego instalatora ze stanu z 19.10.2026, wizard (40 programów, 40 min, kod 0), logowanie hasłem przez SDDM do mango i niri: terminal i menu ze skrótów, program X11, dźwięk, w katalogu domowym nic nie należy do roota. W mango udostępnianie ekranu tą drogą co przeglądarka: portal, zgoda myszą, klatka z PipeWire. niri ekranu nie udostępnia, bo Slackware nie ma portalu GNOME.
- **Aktualizacja do 28.12.2026** przez „Aktualizuj WSZYSTKO” wizarda, przy zalogowanej sesji niri: migawka, jądro 7.2.11 -> 7.3.11, lista (`hyprgraphics` i Hyprland bez `libjxl.so.0.12`), przebudowa, 57 minut razem na mocno obciążonym gospodarzu. Potem mango, niri i Plasma działają, a Plasma ma wszystkie ustawienia z etapu 4.
- **Wyszło w próbie:** wizard zatrzymywał się bez końca w sieci, która nie przepuszcza `ping` (`slackpkg update gpg` pyta wtedy mimo `-batch`), i omijał `slackpkg-snapshot`. Oba poprawione w dotfiles.

### Etap 7: całość przed sprzętem

- Pełny przebieg z presetu i z kreatora, `--resume` w każdej fazie, drugi live ISO z innej rodziny niż Void (sprawdza też politykę podpisów), przebieg z prawdziwego serwera.
- **Wi-Fi na tym drugim live ISO:** `_wifi_stop_supplicants` zatrzymuje usługę tylko pod runit. Pod systemd i OpenRC bez NetworkManagera zabity `wpa_supplicant` mógłby wrócić (niesprawdzone).
- **Próba GRUB-a na docelowym komputerze przed skasowaniem dysku:** pendrive z GRUB-em i małym kontenerem o parametrach instalatora. Maszyna wirtualna nie powie, czy firmware laptopa da GRUB-owi 256 MB na Argon2id ([`luks.md`](luks.md)).
- **Bramka:** dopiero po zielonym wyniku wybór komputera; wtedy osobny projekt dla Wi-Fi, baterii, usypiania, dual-bootu i modułów danego modelu.

Po wydaniu Slackware 16.0: osobne zadanie na przejście z `-current` i test instalacji z drzewa stabilnego.

## Decyzje z nocy

Podjęte 28 i 29.12.2026 bez pytania, każdą cofa jeden commit. Do potwierdzenia przez Macieja.

| Decyzja | Dlaczego | Jak cofnąć |
|---|---|---|
| Stałe parametry Argon2id: 256 MB, 4 iteracje, 4 wątki | każda instalacja ma to, co zmierzone; mniejsze ryzyko, że firmware nie da GRUB-owi pamięci; otwieranie trwa ok. 3 s zamiast 11 s | `git revert` commita „stałe parametry Argon2id” przywraca dobór automatyczny |
| Zostaje 5 migawek sprzed aktualizacji (`KEEP`), usuwa je `slackpkg-snapshot` po udanej aktualizacji; zrobionych ręcznie i zastąpionych przy cofnięciu nie rusza | plan tego nie rozstrzygał; migawka po aktualizacji pełnego zestawu to kilka GB | zmiana `KEEP=5` w `lib/snapshots.sh` |
| Migawki do zapisu, nie tylko do odczytu | `rc.S` potrzebuje roota do zapisu; wariant z nakładką w pamięci to dodatkowy kod w initrd | osobna zmiana w initrd |
| Plik wymiany na `@swap`, dozwolony razem z migawkami | zmierzone, że tylko wtedy się nie kłócą | `git revert` zmian w `lib/swap.sh` i przywrócenie zakazu w `validate_config` |
| Moduły menu wbudowane w program GRUB-a i jego kopia w `EFI/BOOT` | brak prądu przy wymianie GRUB-a nie może zostawić komputera bez menu | `data/system/grub-install-slackware.sh`: usunąć `--modules` i `copy_to_spare` |
| Przerwanej aktualizacji nie da się wznowić, tylko cofnąć | `slackpkg` proponuje wtedy usunięcie obu wersji pakietu | warunek na początku `upgrade` w `slackpkg-snapshot` |
| Kolor `#4682B4` także na ekranie logowania i blokadzie (#9 zostawiało SDDM do decyzji) | jeden wygląd od włączenia do pulpitu, bez obrazu Breeze w środku | `lib/desktop.sh`, `_desktop_color`: usunąć wiersze `theme.conf.user` i `kscreenlockerrc` |
| Okna administratora przyjmują hasło użytkownika z `wheel` | `sudo` już mu to daje; dwa hasła do tego samego mylą | usunąć `_desktop_admin` z `desktop_install` |
| Pierwsza sesja to Plasma na Waylandzie | tak mówi plan, a SDDM sam wybiera X11 | usunąć zapis `state.conf` w `_desktop_login` |
| Instalator ustawia tylko wartości systemowe, a rice i kompozytory z konfiguracją zostają wizardowi z dotfiles | nic nie powstaje dwa razy; podział w [`pulpit.md`](pulpit.md) | zmiana zakresu, nie kodu |
| Avahi i KDE Connect zostają włączone, jak w dystrybucji | bez nich nie działa wykrywanie drukarek i telefonu; opisane, jak wyłączyć | `SERVICES_OFF` w `lib/services.sh` |
| Klawiatura w GRUB-ie zostaje US. Kreator ostrzega przy haśle i przyjmuje tylko ASCII | układ `pl` daje te same znaki co `us`, więc własny układ w GRUB-ie nic by nie zmienił dla polskiego użytkownika | osobna zmiana: `grub-mklayout` i moduł `keylayouts` |

## Handoff

- **Zrobione:** projekt i plan, etapy 0 (#1), 1 (#2) i 2 (#3) 28.12.2026, etap 3 (#4) i etap 4 (#5) 29.12.2026, etapy 5 i 6 (#6, #7) tego samego dnia jedną próbą, bez budowania w instalatorze. Etap 7 (#8) 29-30.12.2026: wszystkie próby i czego nie obejmują w [`przed-sprzetem.md`](przed-sprzetem.md).
- **Repo:** kod na [GitHubie](https://github.com/szoniu/slackware), zadania w [Forgejo](https://git.szoniu.pl/szoniu/slackware/issues).
- **Wi-Fi:** hasło i zajęta karta na live ISO Voida poprawione w PR 9; prawdziwe połączenie WPA2 i WPA2+WPA3 sprawdzone w etapie 7 na live ISO Fedory z wirtualnym nadajnikiem (`wifi.sh`). Z live ISO bez NetworkManagera i z prawdziwą kartą dalej nie.
- **Bramka przed sprzętem:** zielona, decyzja Macieja z 30.12.2026 (#8), z przyjętymi lukami: pełny zestaw na xfs, live ISO inne niż Void i Fedora, złe hasło przy `--resume` i dwa rzadsze warianty LUKS. PR 13 zmienił potem kolejność faz w każdej instalacji; co po nim powtórzono, a czego nie, jest w [`przed-sprzetem.md`](przed-sprzetem.md) od sekcji „Runda po zmianie kolejności faz” w dół.
- **Następna sesja zaczyna od:** wyboru komputera (decyzja Macieja), zebrania z niego danych z live ISO (lista w [`przed-sprzetem.md`](przed-sprzetem.md)) i próby GRUB-a z pendrive'a, wszystko bez zapisu na jego dysk. Pendrive buduje `tests/e2e/pendrive.sh` ([`luks.md`](luks.md), „Próba na prawdziwym komputerze”). Sama instalacja to osobna decyzja: dysk jest kasowany w całości.
- **Zadania poza etapami:** #11 (montowania przez `/dev/disk/by-*`) zrobione w etapie 7, #12 (zegar) w PR 10, #13 (hibernacja) w PR 13: do wyboru w kreatorze, domyślnie „nie”, projekt i próby w [`hibernacja.md`](hibernacja.md). #9 (kolor tła) dotyczy już tylko Plasmy i jest zrobione: w mango i niri tapetę daje wizard.
- **Drzewa pakietów:** pełna kopia `-current` z 28.12.2026 (5,4 GB) w `~/vm/slackware/drzewo` na obu maszynach testowych. Na drugiej (Void) także pełny stan z 19.10.2026 w `starsze-pelne` i krótkie listy obu stanów.
- **Zmiany w częściach wspólnych** (dla sesji super instalatora i `void`):
  - Z #13: hak, który porzuca obraz pamięci, gdy start go nie wznowił, dotyczy każdego systemu z hibernacją i dracutem. Wymiana przed initrd i GRUB-em: tylko tam, gdzie initrd potrzebuje jej położenia.
  - Z etapu 7 (lista dla `void`: void#56; `multiboot` część już ma): `mount_untouched` i podgląd cudzych dysków bez zapisu, `_keep_mounts_here`, `_real_devices` (#11), wznowienie z siecią Wi-Fi z dysku (`WIFI_ON_TARGET`, `offer_network`), `pmf=1` i sieć ukryta, `release_other_target` przed partycjonowaniem, `_assert_root_is_mounted`, brak wpisu EFI jako uwaga, `stay_awake`, zapasowe pytania bez `gum`. Tylko Slackware: konta i opcje `tar` przy `installpkg`, `_pkg_lost_files`, `zz-cmdline.conf`.
  - Próby z etapu 7 (`fazy.sh`, `dwa-dyski.sh`, `klopoty.sh`, `czlowiek.sh`, `wifi.sh`, `VM_LIVE=fedora`) zależą od instalatora tylko przez jego haki, nazwy faz i okien.
  - Z PR 9: `tui/wifi_config.sh`, `_wifi_psk`, `_wifi_passphrase_ok` i `_wifi_stop_supplicants`, do przeniesienia do każdego instalatora z tym ekranem.
  - Z etapu 5: nic w `lib/` poza usunięciem mango i niri. `slackpkg-snapshot` jest osobnym plikiem (`data/system/`); lista programów bez bibliotek to `foreign_packages`, `missing_libraries`, `dropped_names` i `report_broken`, zależą tylko od bazy `pkgtools` i list `slackpkg`. `tests/e2e/kompozytory.sh` i `udostepnianie.py` (udostępnianie ekranu przez portal) nadają się do każdego systemu z SDDM.
  - `install.sh`: `umask 022` na początku; kreator bez terminala staje z komunikatem, zamiast kręcić się w kółko. Oba dotyczą każdego instalatora rodziny.
  - `lib/system.sh`, `system_finalize`: linia `initrd` w GRUB-ie może mieć kilka plików (mikrokod).
  - `lib/utils.sh`, `is_secure_boot`, i jego sprawdzenie na ekranie powitalnym oraz w `preflight`: dotyczy każdego instalatora bez podpisanego GRUB-a.
  - `lib/config.sh`: miejsce na root liczone bez wymiany i osobno dla btrfs.
  - `lib/desktop.sh`: `_xkb_for_keymap` (mapa konsoli na układ XKB z wariantem) i `_desktop_admin` (polkit pyta o hasło kogoś z `wheel`) nie zależą od Slackware.
  - `tests/e2e/`: `VM_GPU=3d`, zrzuty i kolor piksela przez VNC (`ekran.py`), próby pulpitu klawiszami i myszą (`pulpit.sh`).
  - Z etapu 3: `zz-luks.conf` dla dracuta, plik wymiany na `@swap`, odrzucanie układu btrfs z dwukropkiem na końcu, `grub-install` przez skrypt w systemie, `install_system_file`.
- **Niesprawdzone:** start na prawdziwym sprzęcie; hibernacja na prawdziwym laptopie (klapa, bateria, karta graficzna po wznowieniu); Wi-Fi, parowanie Bluetooth, bateria i usypianie (nie ma ich w maszynie); dwa monitory od pierwszego logowania; xfs z pełnym zestawem (z krótką listą tak); live ISO inne niż Void i Fedora; `--resume` ze złym hasłem i dwa rzadsze warianty LUKS na obecnym kodzie (dowód z etapu 2).
- **Znane ograniczenia:**
  - Monitor podłączony po pierwszym logowaniu dostaje obraz Breeze, nie kolor ([`pulpit.md`](pulpit.md)).
  - Gdy przerwane instalacje są na dwóch dyskach, `--resume` bierze pierwszą z `lsblk`, a jawną przed zaszyfrowaną. Przed startem pokazuje dysk, nazwę hosta i użytkownika, ale nie daje wyboru.
  - Po rozpoczęciu instalacji pakietów lista jest zamrożona. Gdy pobrany plik się uszkodzi, a serwer ma już nowszą wersję, zostaje instalacja od nowa.
  - Kontrola po aktualizacji sprawdza, czy pliki nowych pakietów są, a nie ich treść. Uszkodzony, ale niepusty plik zostanie niezauważony.
