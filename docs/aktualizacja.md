# Aktualizacja i cofanie

Polecenie `slackpkg-snapshot` na zainstalowanym systemie. Próby z 29.12.2026 w maszynie wirtualnej, na dysku zaszyfrowanym (LUKS2 z Argon2id): instalacja ze stanu `-current` z 19.10.2026, aktualizacja do stanu z 28.12.2026. Zmieniły się między innymi jądro 7.2.11 → 7.3.11, GRUB 2.16-4 → 2.16-5, dracut 112 → 113, `pkgtools` i sam `slackpkg`. Każdy wynik pochodzi z zimnego startu.

## Polecenia

| Polecenie | Co robi |
|---|---|
| `slackpkg-snapshot` | listy, migawka, wpis w menu, `install-new` i `upgrade-all`, kontrola, czy system wstanie, lista programów spoza dystrybucji, którym brakuje bibliotek |
| `slackpkg-snapshot list` | migawki, od najstarszej |
| `slackpkg-snapshot rollback [NAZWA]` | system z migawki zajmuje miejsce obecnego, a obecny zostaje jako migawka |
| `slackpkg-snapshot create` | migawka zrobiona ręcznie; sama nie znika |
| `slackpkg-snapshot delete NAZWA...` | usuwa migawki, najpierw z menu |

`--yes` odpowiada za właściciela, także na pytania `slackpkg`. Dziennik: `/var/log/slackpkg-snapshot.log`. Ustawienia: `/etc/default/slackpkg-snapshot` (`KEEP`, `INSTALL_NEW`).

Migawka obejmuje subwolumen `@`: programy, `/etc`, `/root`, `/boot` z jądrem i initrd oraz bazę pakietów `/var/lib/pkgtools`. `/home` i `/var/log` zostają bez zmian. Subwolumeny utworzone przez właściciela wewnątrz `@` do migawki nie wchodzą, tak działa btrfs. Przy cofnięciu zostają w zastąpionym systemie, a polecenie wypisuje ich nazwy i takiej migawki samo nie usunie.

Do `/.snapshots` ma dostęp tylko root: stare migawki zawierają stare programy suid, także te ze znanymi już lukami.

**Ile migawek zostaje:** pięć ostatnich sprzed aktualizacji (`KEEP`), resztę usuwa `slackpkg-snapshot` po udanej aktualizacji. Zrobione ręcznie i systemy zastąpione przy cofnięciu zostają do usunięcia przez właściciela, bo tylko tam są ich ostatnie zmiany. Po kilku aktualizacjach bez restartu zostaje też migawka z jądrem, które właśnie działa.

## Gdy system nie wstaje

1. W GRUB-ie wybrać „Snapshots of the system” i migawkę. Startuje jej jądro z jej initrd, więc uszkodzone jądro systemu nie przeszkadza.
2. Po zalogowaniu `slackpkg-snapshot rollback`. Bez nazwy bierze migawkę, z której system działa.
3. Restart.

Migawka jest zwykłym systemem do zapisu. Zmiany zrobione po starcie z niej zostają w niej i przechodzą dalej przy cofnięciu. Nowych migawek i aktualizacji polecenie w niej odmawia, bo GRUB czyta menu z `@`; nie zainstaluje też z niej GRUB-a. Kasować inne migawki można.

**Pełny dysk:** cofnięcie musi zapisać nowe menu, więc potrzebuje miejsca. `slackpkg-snapshot list`, potem `slackpkg-snapshot delete NAZWA`, także z uruchomionej migawki.

Po cofnięciu, a przed restartem, drugie `rollback` bez nazwy odmawia: odwróciłoby pierwsze.

## Prąd odcięty w trakcie aktualizacji

Zmierzone 31.12.2026 na fc764e7 (`tests/e2e/przerwana.sh`), krótka lista pakietów, LUKS, btrfs i hibernacja: jedna aktualizacja 7.2.11 → 7.3.11, w dziesięciu chwilach kopia dysku i start z niej. `slackpkg` wymienia jądro na końcu, a `upgradepkg` kasuje stare, zanim skrypt nowego zmieni dowiązania i zbuduje initrd.

| Chwila | Co jest na dysku | Co wstaje |
|---|---|---|
| Pierwsze pakiety; program GRUB-a zapisany od nowa; 40 pakietów | stare jądro z initrd | zwykły wpis, 7.2.11 |
| Starego jądra już nie ma, dowiązania jeszcze na nie wskazują | nowe jądro, stary initrd | **tylko migawka**, 7.2.11: zwykły wpis nie ma czego wczytać i wraca do menu |
| Dowiązania zmienione; dracut w trakcie | nowe jądro, stary initrd | zwykły wpis, 7.3.11 |
| Nowy initrd; budowany drugi raz; nowe menu | nowe jądro z initrd | zwykły wpis, 7.3.11 |
| Koniec, bez restartu | wszystko nowe | zwykły wpis, 7.3.11 |

Po każdej chwili poza ostatnią system jest mieszanką dwóch stanów, także gdy wstał sam. Ponowna aktualizacja odmawia i odsyła do `rollback`, a po cofnięciu każdy plik jest jak przed aktualizacją. Po ostatniej aktualizacja jest po prostu skończona.

**Hibernacja po takim starcie:** gdy elogind ją proponuje, sesja wraca, bo zapisuje ją i wczytuje to samo jądro. System z migawki jej nie proponuje. Wymuszona wprost w jądrze skończyła się tam startem od zera, z całym dyskiem. Po cofnięciu działa jak przedtem.

**Co widać bez wymuszonego zapisu:** btrfs zapisuje partiami, do 30 s. Ta sama próba bez `sync` tuż przed kopią cofnęła się w pięciu chwilach od skasowania starego jądra do drugiego initrd o całą partię i wstała na starym jądrze, jakby jądra nikt nie ruszał. Tabela pokazuje więc gorszy przypadek: prąd gaśnie zaraz po zapisie.

**Czego ta próba nie pokazuje:** wymiany na inną wersję GRUB-a, bo oba pakiety (2.16-4 i 2.16-5) mają te same moduły. Uszkodzony program GRUB-a i brak modułów sprawdza `aktualizacja.sh zapas`. Nie odcina też prądu w trakcie `rollback` ani nie udaje dysku, który gubi własną pamięć podręczną.

## Dlaczego tak

- **Migawka do zapisu, nie tylko do odczytu.** `rc.S` musi przemontować root do zapisu, inaczej zatrzymuje start.
- **Wpis w menu przed ruszeniem pakietów.** Gdy migawka nie trafi do `grub.cfg`, aktualizacja się nie zaczyna.
- **Menu po każdym nowym initrd pisze nasz hak**, `/etc/geninitrd.d/post-install/15-grub-menu.sh`, a nie `update-grub`. Ten opróżnia `grub.cfg` i dopiero pisze go od nowa, a w tym samym pliku są migawki, więc prąd odcięty pomiędzy zostawiłby komputer bez żadnego wpisu. Zmierzone 31.12.2026 na btrfs, przy zapisie w kółko: w miejscu 378 z 708 zatwierdzonych stanów dysku bez pełnego menu, obok i przez `mv` 0 z 606. Hak pisze menu obok, zapisuje na dysk i podmienia jednym krokiem, a gdy się nie uda, zostaje stare. `AUTO_UPDATE_GRUB=false` w `/etc/default/geninitrd` pilnuje `10-slackware-installer.sh`. Kto woli `update-grub`, usuwa hak i ustawia `true`. Uruchomione ręcznie `update-grub` dalej pisze w miejscu.
- **`rootflags` na końcu wiersza jądra.** Initrd ma w sobie `subvol=/@`, ale dracut bierze ostatnią wartość, a ta z menu jest po niej. Sprawdzone startem.
- **Cofnięcie jednym krokiem.** `mv --exchange` zamienia miejscami `@` i przygotowaną kopię migawki, więc w żadnej chwili nie ma dysku bez `@`. Menu i moduły GRUB-a są w kopii gotowe wcześniej.
- **Program GRUB-a na partycji EFI zostaje przy cofnięciu.** Jego moduły przechodzą do cofniętego systemu, bo tamten może mieć starsze.
- **Przerwana aktualizacja nie jest ponawiana**, tylko cofana. `upgradepkg` zostawia czasem dwa wpisy jednego pakietu, a `slackpkg` proponuje wtedy usunąć oba; przerwa między pakietami nie zostawia w bazie śladu wcale. Dlatego przed pierwszym pakietem powstaje `/var/lib/slackpkg-snapshot/unfinished` ze stanem `running` i znika dopiero na końcu.
- **Ponowienie po błędzie pobierania nie robi drugiej migawki**, żeby stan na wpół zaktualizowany nie wypchnął ostatniego dobrego.
- **Pytania zadaje samo polecenie, przed migawką.** `slackpkg` bierze brak odpowiedzi za zgodę, więc zerwane połączenie przy jego pytaniu ruszyłoby aktualizację. Tu brak odpowiedzi znaczy „nie”. O nowe pakiety pyta osobno, a odmowa nie jest błędem.
- **Usypianie jest wstrzymane.** Plasma usypia bezczynny komputer po 15 minutach, a wymiana tysiąca pakietów trwa około pół godziny. Na czas wymiany polecenie prosi elogind o blokadę usypiania, zamykania z pulpitu i reakcji na klapę. Prośba znika razem z poleceniem, jakkolwiek się skończy. Zwykłe `slackpkg upgrade-all` tego nie robi.
- **Zerwane połączenie SSH nie przerywa aktualizacji, która już ruszyła:** dobiega końca bez terminala. Ctrl+C przerywa.
- **Sukces musi być wykazany.** `slackpkg` kończy się z 0 także wtedy, gdy serwer milczy, podpis listy jest zły, działa drugi `slackpkg` albo wciśnięto Ctrl+C, a `installpkg` ukrywa błędy `tar` przy pełnym dysku. Polecenie szuka więc zdania, które `slackpkg` wypisuje po udanym kroku, po aktualizacji pyta jeszcze raz, czy coś zostało, i sprawdza, czy pliki nowych pakietów są na dysku, a programy i biblioteki nie są puste.
- **Miejsce na dysku** sprawdza przed migawką: trzy razy tyle, ile zajmują pobierane pakiety, plus 1 GiB (szacunek własny). Migawka trzyma stare pliki, więc aktualizacja niczego nie zwalnia.

- **Po aktualizacji jądra i po cofnięciu nie ma hibernacji do restartu.** Nowe jądro odrzuca pamięć zapisaną przez stare i sesja przepada ([`hibernacja.md`](hibernacja.md)). Uśpienie działa.

## Wymiana GRUB-a

`UPGRADE.TXT` każe po zmianie wersji GRUB-a uruchomić `grub-install`. Robi to `/boot/grub/grub-install-slackware.sh`: uruchamia go sam pakiet `grub` (`GRUB_INSTALL_SCRIPT`), a `slackpkg-snapshot` porównuje potem moduły i w razie różnicy uruchamia go jeszcze raz.

Zapis programu na partycji EFI i modułów w `/boot/grub` to dwa różne systemy plików, więc brak prądu między nimi mógłby zostawić komputer bez menu. Dlatego:

- w `EFI/BOOT/BOOTX64.EFI` leży kopia ostatniego programu, z którego ta maszyna naprawdę wstała. Firmware uruchamia ją sam, gdy zwykłego nie da się wczytać. Gdy nowy GRUB rusza, ale nie otwiera dysku, kopię wybiera się w menu firmware'u: dysk zamiast „Slackware”;
- gdy firmware nie przyjmuje wpisów startowych albo je gubi, komputer zawsze startuje z tej kopii. Wtedy nowy program trafia także tam, a poprzedni zostaje obok jako `BOOTX64.EFI.old`;
- wszystko, czego potrzebuje menu, jest wbudowane w program, więc startuje on także bez modułów w `/boot/grub`.

## Pliki `.new`

`slackpkg` nie zadaje pytań o nowe wersje plików konfiguracyjnych; polecenie wypisuje je na końcu. Dwa z nich zawierają ustawienie, bez którego system przestaje działać jak trzeba (`GENERATOR=dracut`, `GRUB_ENABLE_CRYPTODISK=y`, [`luks.md`](luks.md)). Pilnuje ich `/etc/geninitrd.d/pre-install/10-slackware-installer.sh`: `geninitrd` woła go przed każdym initrd, także przy zwykłym `slackpkg upgrade-all`. Kto woli inny generator initrd, usuwa ten plik; polecenie to przyjmuje i zawartości cudzego initrd nie ocenia.

Pełny zestaw ma jeszcze zmieniony `/etc/ntp.conf`. Po przyjęciu jego wersji `.new` system działa, ale zegar przestaje brać czas z sieci, bez żadnego komunikatu. Zostaw swój plik albo odkomentuj w nowym cztery linie `server N.pool.ntp.org` i zakomentuj obie linie z `127.127.1.0`.

## System zainstalowany wcześniej

Hak menu dodaje się z katalogu repo, jako root:

```bash
install -m 755 data/system/keep-settings.sh /etc/geninitrd.d/pre-install/10-slackware-installer.sh
mkdir -p /etc/geninitrd.d/post-install
install -m 755 data/system/grub-menu.sh /etc/geninitrd.d/post-install/15-grub-menu.sh
geninitrd
```

## Plik wymiany

Zmierzone: przy aktywnym pliku wymiany w `@` btrfs odmawia migawki (`Text file busy`), a z plikiem na osobnym subwolumenie ją robi. Plik wymiany leży więc na `@swap`, zamontowanym w `/swap`, i kreator oferuje go także razem z migawkami.

## Programy spoza dystrybucji

Slackware nie zna zależności, więc wymiana biblioteki po cichu psuje programy zbudowane poza dystrybucją. Na końcu aktualizacji, także nieudanej w części, i gdy nie ma czego aktualizować, polecenie wypisuje pakiety, których programy się nie uruchomią, i czego im brakuje:

```
These packages are not from Slackware, and libraries they need are gone:
  dotf-hyprgraphics-0.8.0-x86_64-1dotf: libjxl.so.0.12 libjxl_cms.so.0.12 libjxl_threads.so.0.12
Build them again, the way they were built before. Until then they do not start.
```

To prawdziwy wynik z 29.12.2026: 40 programów zbudowanych na stanie z 19.10.2026, aktualizacja do 28.12.2026.

- **Co jest „spoza dystrybucji”:** pakiet, którego pełnej nazwy nie ma w listach `slackpkg`. Znacznik w nazwie nie ma znaczenia, więc działa to dla SlackBuildów i własnych pakietów.
- **Co jest sprawdzane:** programy leżące wprost w `bin`, `sbin`, `games` i `libexec` oraz biblioteki wprost w `lib` i `lib64`, także pod `/usr` i `/usr/local`, przez `ldd`. Wykrywa brak pliku i brak wersji, z którą program powstał.
- **Czego nie wykryje:** programów zainstalowanych bez pakietu, w `/opt` i w prywatnych katalogach (te często same wskazują swoje biblioteki, więc `ldd` dawałby fałszywy alarm) oraz zmian, po których nazwy bibliotek zostają te same. **Quickshell trzeba przebudować po każdym nowym Qt, a na tej liście go nie będzie**; wizard pilnuje tego sam.
- **Osobno wymienia pakiety, które Slackware usunął** (`Removed.` w ChangeLogu). `upgrade-all` zostawia je w systemie, więc z czasem też tracą biblioteki. Przebudowywać ich nie ma po co, wystarczy `removepkg`.
- **Niczego nie przebudowuje** i nie zmienia kodu wyjścia: system jest cały, a droga powrotu działa jak zwykle. Migawka cofa też pakiety spoza dystrybucji.
- `slackpkg clean-system` usuwa wszystko, czego nie ma w dystrybucji. Kto z niego korzysta, dopisuje znacznik swoich pakietów do `/etc/slackpkg/blacklist`; wizard robi to sam.
