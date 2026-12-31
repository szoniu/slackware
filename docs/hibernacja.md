# Hibernacja

Komputer zapisuje pamięć w wymianie na dysku i wyłącza się całkiem. Następny start odtwarza sesję: otwarte programy, niezapisany tekst, wszystko. Zadanie #13.

**Domyślnie wyłączona.** Kreator pyta o nią przy pliku albo partycji wymiany, a pierwsza odpowiedź to „nie”. Uśpienie do pamięci działa niezależnie od tego wyboru.

## Dla użytkownika

**Przy instalacji:** na ekranie wymiany wybierz plik (`file`), a przy pytaniu o hibernację „Yes”. Kreator zaproponuje rozmiar równy pamięci komputera i mniejszego nie przyjmie. Tyle miejsca na dysku zajmuje sam plik, także gdy nic w nim nie ma.

**Na co dzień:** „Zahibernuj” w menu Plasmy albo `loginctl hibernate`. Po włączeniu komputera GRUB pyta o hasło do dysku jak zawsze, a potem wraca sesja.

**Czego nie robić z zahibernowanym komputerem:** nie montuj jego dysku z innego systemu ani z live ISO. Zapisana pamięć wie, jak dysk wyglądał w chwili hibernacji, i po wznowieniu zapisałaby na nim stary stan. Dotyczy to także montowania „tylko do odczytu”, bo btrfs i ext4 odtwarzają przy nim dziennik, czyli zapisują. Najpierw włącz komputer zwyczajnie i wyłącz go.

**Inny system na tym samym komputerze**, na drugim dysku albo partycji: przed uruchomieniem live ISO wyłącz go zwyczajnie, nie przez hibernację. Live ISO zbudowane dracutem (Void 02.2025, sprawdzone) samo sięga po każdą zapisaną sesję w jawnej wymianie i ją kasuje, jeszcze zanim ruszy instalator. Zainstalowane Slackware cudzych sesji nie rusza.

**Start z migawki** (GRUB, „Snapshots of the system”) porzuca zapisaną sesję: niezapisana praca z niej przepada, dysk zostaje cały.

**Nieudane wznowienie** kończy się zwykłym startem. Zapisana sesja przepada, bo jądro kasuje jej znak, zanim zacznie ją wczytywać. Drugiej próby z tego samego obrazu nie ma i być nie może.

**Włączenie później**, na działającym systemie z btrfs. Rozmiar to pamięć komputera zaokrąglona w górę do pełnego GiB, tutaj 16:

```bash
swapoff -a; rm -f /swap/swapfile
btrfs filesystem mkswapfile --size 16g /swap/swapfile
swapon /swap/swapfile
hibernation-setup on
```

W `/etc/fstab` musi być linia `/swap/swapfile none swap sw 0 0`. Subwolumen `@swap` zamontowany w `/swap` powstaje przy instalacji z plikiem wymiany; w układzie bez niego trzeba go najpierw utworzyć, bo plik wymiany w `@` blokuje migawki ([`aktualizacja.md`](aktualizacja.md)). Po zrobieniu pliku od nowa zawsze jeszcze raz `hibernation-setup on`: nowy plik leży w innym miejscu dysku.

System zainstalowany przed dodaniem hibernacji nie ma tego polecenia. Z katalogu repo, jako root:

```bash
install -m 755 data/system/hibernation-setup /usr/local/sbin/
mkdir -p /etc/dracut/hooks/pre-mount
install -m 755 data/system/drop-image.sh /etc/dracut/hooks/pre-mount/11-drop-image.sh
install -m 755 data/system/43_slackpkg-snapshot /etc/grub.d/
```

W takim systemie migawki sprzed tej chwili startują z initrd, który nie umie porzucić zapisanej sesji. Po hibernacji nie uruchamiaj ich, a najlepiej je usuń (`slackpkg-snapshot delete`). Nowe instalacje mają ten hak od pierwszego dnia, także bez hibernacji.

| Polecenie | Co robi |
|---|---|
| `hibernation-setup on` | zapisuje miejsce wymiany w parametrach jądra, buduje initrd i menu GRUB-a, sprawdza wynik |
| `hibernation-setup check` | czy komputer by się obudził; gdy nie, pulpit przestaje proponować hibernację, a powód jest w komunikacie |
| `hibernation-setup off` | wycofuje wszystko |

## Skąd wznowienie bierze obraz pamięci

Jądro zapisuje pamięć w obszarze wymiany i zostawia na jego pierwszej stronie znak `S1SUSPEND`. Przy następnym starcie trzeba mu powiedzieć, gdzie ta strona jest.

| Układ | Parametry jądra |
|---|---|
| Plik wymiany na btrfs (`@swap`), z LUKS albo bez | `resume=UUID=<system plików>` i `resume_offset=<numer strony>` z `btrfs inspect-internal map-swapfile -r` |
| Plik wymiany na ext4 albo xfs, z LUKS albo bez | tak samo, numer z `filefrag -b4096 -v` |
| Partycja wymiany, tylko bez LUKS | `resume=UUID=<partycja wymiany>` |

Plik nie ma nazwy, dopóki dysk nie jest zamontowany, a zamontować go wolno dopiero po wznowieniu. Stąd urządzenie i numer strony zamiast ścieżki.

Partycji wymiany obok zaszyfrowanego systemu kreator nie oferuje, a `hibernation-setup` jej odmawia: w zapisanej pamięci jest klucz do dysku. Zahibernowany komputer z LUKS jest tak samo zamknięty jak wyłączony. Uśpiony nie: klucz jest wtedy w pamięci.

## Kolejność w initrd

To najgroźniejsze miejsce. Dysk zamontowany przed wznowieniem zmienia się, a obudzony system dalej pisze według swojej starej wiedzy. Zmierzone (`bez_haka`): stara sesja wstaje bez żadnego komunikatu. Na ext4 system plików jest potem uszkodzony. Na btrfs znika wszystko, co zapisano pomiędzy, a `btrfs check` nic nie zgłasza; na prawie pustym dysku mógł po prostu jeszcze nie użyć starych bloków.

1. dracut otwiera kontener LUKS kluczem z initrd (`initqueue`).
2. `10-resume.sh` z modułu `resume` dracuta (hak `pre-mount`) podaje jądru urządzenie. Jeśli jest obraz, jądro **najpierw zdejmuje z niego znak**, a dopiero potem go wczytuje. Udane wznowienie nie wraca do initrd.
3. `11-drop-image.sh` (nasz, też `pre-mount`) sprawdza, czy znak nadal jest, i jeśli tak, zdejmuje go. Kto doszedł do tego miejsca, startuje od zera.
4. Dopiero teraz hak `mount` montuje system.

Punkt 3 jest po to, żeby obraz nie przeżył startu, który go nie wznowił. Tak jest przy `noresume`, czyli przy każdym starcie z migawki: jądro wtedy na obraz nie patrzy. Znak zdejmuje też `swapon`, ale po zamontowaniu dysków, a przy pliku wymiany dopiero pod koniec `rc.S`. Prąd odcięty pomiędzy zostawiłby stary obraz obok zmienionego dysku.

`hibernation-setup check` czyta tę kolejność z gotowego initrd, nie z założeń: `parse-resume.sh` ma przenosić wznowienie do `pre-mount` przed nasz hak, biblioteka dracuta ma czytać nasz katalog po swoim, `init` ma wykonać `pre-mount` przed `mount`, a `dd`, którym hak pisze, ma być w środku. Uruchamia się po każdym `geninitrd` (`/etc/geninitrd.d/post-install/20-hibernation.sh`), więc także po aktualizacji jądra i dracuta.

Nasz hak leży w `/etc/dracut/hooks`, miejscu przewidzianym na lokalne zmiany (`dracut.modules(7)`), a nie we własnym module dracuta: katalog modułów Slackware przeniósł między dracutem 112 a 113 z `/usr/lib64` do `/usr/lib`, więc moduł znikłby przy zwykłej aktualizacji. Hak jest w initrd każdego systemu, także bez hibernacji (`/etc/dracut.conf.d/zz-drop-image.conf`): migawka startuje ze swoim initrd, więc zrobiona przed włączeniem hibernacji też musi umieć porzucić obraz.

## Cudza zapisana sesja

Moduł `resume` dracuta (112 i 113) dostaje się do każdego initrd, gdy tylko jądro umie hibernować. Z `resume=` patrzy na jedno wskazane miejsce. **Bez `resume=` zakłada regułę udev, która wznawia z każdej partycji ze znakiem `S1SUSPEND`**, także na innym dysku. Należy ona wtedy do innego systemu. Jądro zdejmuje znak, zanim sprawdzi, czy obraz jest jego, więc niezapisana praca w tamtym systemie przepada (zmierzone 31.12.2026, `hibernacja.sh cudza_sesja`).

Dlatego system bez hibernacji ma w `/etc/dracut.conf.d/zz-hibernation.conf` linię `omit_dracutmodules+=" resume "`, a z hibernacją `add_dracutmodules+=" resume "`. Plik jest zawsze, pisze go `hibernation-setup`. Kolejność też ma znaczenie: `on` zapisuje menu z `resume=` przed budową initrd, a `off` kasuje `resume=` dopiero, gdy zobaczy initrd bez modułu. W systemie zainstalowanym wcześniej wystarczy wgrać nowe polecenie i uruchomić `hibernation-setup off`; z włączoną hibernacją nie trzeba nic.

## Kiedy zostaje wyłączona

Bez `resume=` komputer zapisuje pamięć, wyłącza się i startuje od zera, a niezapisana praca przepada (zmierzone 29.12.2026). Plasma pokazuje „Zahibernuj” przy każdej wymianie na dysku i potrafi wybrać ją sama przy pustej baterii. Dlatego dopóki kontrola nie potwierdzi całości, elogind ma zakaz: `/etc/elogind/sleep.conf.d/10-no-hibernation.conf`, z powodem w komentarzu.

| Sytuacja | Co się dzieje |
|---|---|
| Kreator: zram albo bez wymiany | hibernacja „nie”, blokada w systemie |
| Wymiana mniejsza od pamięci | kreator i `validate_config` odmawiają, `hibernation-setup` też (próg własny) |
| Jawna partycja wymiany obok LUKS, wymiana w osobnym kontenerze, plik na innym dysku | `hibernation-setup` odmawia |
| initrd bez modułu `resume`, bez naszego haka albo ze złą kolejnością | blokada wraca, powód w komunikacie i w podsumowaniu instalacji |
| Menu GRUB-a wskazuje inne miejsce niż plik wymiany | tak samo |
| System uruchomiony z migawki | `noresume` w parametrach, elogind odmawia |
| Aktualizacja wymieniła jądro, a komputer nie był restartowany | zakaz w `/run`, znika przy restarcie; zakłada go kontrola po zbudowaniu initrd, także przy zwykłym `slackpkg` |
| Cofnięcie do migawki, a komputer nie był restartowany | tak samo, zakaz zakłada `slackpkg-snapshot rollback` |

**Dlaczego nowe jądro przeszkadza.** Zmierzone na 7.2.11 i 7.3.11: następny start wczytuje obraz, zgłasza `Image mismatch: architecture specific data` i startuje od zera. Dysk jest cały, ale sesja przepada. Każda zmiana sprawdzona osobno (`hibernacja.sh zmiany`): nowy initrd i nowy GRUB nie szkodzą, szkodzi samo jądro. Jądra przebudowanego pod tym samym numerem nie mierzyłem; zakaz obejmuje je na wszelki wypadek.

**Dlaczego wymiana nie mniejsza od pamięci.** Jądro przed zapisem zwalnia, co może, i pakuje resztę, więc zwykle wystarcza znacznie mniej. Ile dokładnie, wychodzi dopiero przy pełnej pamięci, czyli wtedy, gdy jest najwięcej do stracenia. Wymiana jak pamięć mieści obraz zawsze, chyba że sama jest już w dużej części zajęta; wtedy odmawia elogind i system działa dalej.

## Próby

W maszynie wirtualnej, zwykły VGA, 5 GB pamięci, zimny start po każdym kroku. Skrypty: `tests/e2e/hibernacja.sh` i `tests/e2e/pulpit.sh`. Po każdej próbie złej system plików sprawdzany z live ISO, bez montowania (`btrfs check` i `scrub`, `e2fsck` albo `xfs_repair -n`).

Commit przy każdej próbie jest tym, na którym szła. Tabela podaje ostatni przebieg.

| Układ | Zapis, zimny start, sesja wraca | Commit |
|---|---|---|
| LUKS, btrfs, plik na `@swap` | tak, także po aktualizacji jądra i restarcie (3e60945) | fb1ceab |
| bez LUKS, btrfs, plik na `@swap` | tak | fb1ceab |
| LUKS, ext4, plik w `/var` | tak | fb1ceab |
| bez LUKS, xfs, plik w `/var` | tak | fb1ceab |
| bez LUKS, ext4, partycja wymiany | tak | fb1ceab |
| pełny zestaw z kreatora, Plasma, LUKS, btrfs: edytor z niezapisanym tekstem, hibernacja przez Plasmę | tak: ten sam proces i okno, tekst zapisany do pliku dopiero po wznowieniu; ekran po starcie jest zablokowany | 3e60945 |

| Próba zła | Wynik | Commit |
|---|---|---|
| Kolejność w prawdziwym initrd (`rd.debug`) | kontener, wznowienie, porzucenie obrazu, montowanie | 9eb1529 |
| Start z migawki po hibernacji, zapis na dysku, zwykły start | sesja porzucona, zmiany są, dysk cały | 9eb1529 |
| Start, który pisze na dysku i gaśnie przed włączeniem wymiany | zwykły start od zera, zmiany są, dysk cały | 9eb1529 (LUKS, btrfs), fb1ceab (partycja, ext4) |
| To samo z initrd bez naszego haka, btrfs | **stara sesja wstaje, zmiany znikają bez komunikatu**, `btrfs check` nic nie zgłasza | 24a38fa |
| To samo z initrd bez naszego haka, ext4 | **stara sesja wstaje, system plików uszkodzony** (`e2fsck` 4) | 24a38fa |
| Zły `resume_offset` w menu | elogind i jądro odmawiają, praca zostaje | fb1ceab |
| Menu bez `resume=`, blokada zdjęta ręcznie | start od zera, dysk cały; po przywróceniu `resume=` stary obraz nie wraca | fb1ceab |
| Wymiana 1500 MiB przy 5 GB pamięci | narzędzie i elogind odmawiają | 4352694 |
| Ta sama wymiana, samo jądro z pominięciem blokady | przy pustej pamięci zapisuje. Przy 3000 MiB danych nie ma gdzie zacząć, przy 1800 MiB przerywa na 60% zapisu z braku miejsca (`-28`); w obu razach system działa dalej z pracą, dysk cały | 4352694 |
| Prąd odcięty w trakcie zapisu pamięci: przy 47% i 76% obrazu (LUKS, btrfs), 35% i 80% (partycja, ext4) | start od zera, dysk cały, wymiana działa. Po zapisaniu całości sesja wraca mimo odcięcia | 98cf658 |
| Nowe jądro bez restartu, hibernacja, start | przed poprawką **sesja przepadała**, dysk cały; teraz elogind odmawia do restartu, a potem działa | da7299d, 3e60945 |
| Zmiana bez restartu, każda osobno | nowy initrd i nowy GRUB: sesja wraca; nowe jądro: przepada | 113be5e |
| Zapisana sesja innego systemu na drugim dysku, start Slackware | bez poprawki, hibernacja wyłączona: **znak skasowany, tamta sesja przepada**. Z poprawką partycja co do bajtu bez zmian, z hibernacją włączoną i wyłączoną | 610c1ba |
| Cofnięcie do migawki, przed restartem i po nim | do restartu elogind odmawia, potem hibernacja działa | 9eb1529 |

**Próba kontrolna.** Po samym odcięciu prądu, bez hibernacji, `btrfs check` zgłasza `csum missing in log`. To niedokończony dziennik, a nie uszkodzenie: znika po zwykłym starcie. Dlatego dysk jest sprawdzany po zwykłym wyłączeniu. Na ext4 `e2fsck` nie zgłasza po samym odcięciu nic, więc uszkodzenie bez haka pochodzi ze starej sesji.

**Czego maszyna nie sprawdzi:** uśpienia i hibernacji na prawdziwym laptopie, zamknięcia klapy, pustej baterii, prawdziwej karty graficznej po wznowieniu. Z wirtualną kartą 3D jądro odmawia hibernacji od razu, więc próby idą na zwykłym VGA.
