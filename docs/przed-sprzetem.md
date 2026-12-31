# Całość przed sprzętem: co sprawdzone i czym

Etap 7 (#8). Sprawdzenie całego instalatora w maszynie wirtualnej, zanim ruszy na prawdziwy komputer. Zasada: „sprawdzone” znaczy zimny start zainstalowanego systemu albo prawdziwy przebieg w maszynie. Wynik z testu jednostkowego na zaślepkach jest osobno oznaczony, bo dowodzi tylko logiki.

## Tabela dowodów

Dowód z etapów 0-6 to przebieg z 28-29.12.2026 na live ISO Voida (`void-live-x86_64-20250202-base`) i `-current` z 28.12.2026, chyba że napisano inaczej.

| Obietnica | Dowód sprzed etapu 7 | Etap 7 |
|---|---|---|
| **Start** | | |
| Dowolny live ISO z siecią | tylko Void; nazwy pakietów innych dystrybucji ze spisów, nieuruchomione | **tak** dla dwóch rodzin: Void i Fedora 45 (systemd, dnf, SELinux). Fedora pokazała trzy usterki, których Void nie widzi. Debian, Arch, openSUSE, Alpine dalej nieuruchomione |
| Brakujące narzędzia instalator doinstaluje | Void (`curl`, `xz`, `gpg`, `cryptsetup`) | **tak**, także na Fedorze przez `dnf`; pytanie w kreatorze klawiszami |
| Podpisy sprawdzają się na każdym live ISO | Void (GnuPG 2.5.24); ryzyko z Fedorą tylko opisane | GnuPG 2.4.9 z domyślną polityką Fedory 45 przyjmuje podpis Slackware (kontener) |
| Odmowa przy 32-bitowym UEFI | test na zaślepkach | testy na zaślepkach, z mutacją; firmware 32-bitowego nie ma w maszynie |
| Odmowa przy włączonym Secure Boocie | test na zaślepkach | **tak**, live ISO Fedory przez podpisany shim, dysk nietknięty (`klopoty.sh secureboot`) |
| Wi-Fi w kreatorze | test na zaślepkach i wektor klucza z normy; prawdziwe połączenie nie | **tak**, prawdziwe WPA2, DHCP i serwer pakietów przez wirtualną kartę, złe hasło, sieć z polską literą, router WPA2+WPA3 (`wifi.sh`). Bez NetworkManagera na live ISO i sieć ukryta: tylko testy |
| **Kreator** | | |
| Kreator i instalacja jednym ciągiem | tylko krótka lista (etap 1); od etapu 2 kreator tylko na sucho | **tak**, pełny zestaw, wszystko klawiszami (`czlowiek.sh`) |
| Wstecz i zmiana wyborów | test na zaślepkach | **tak**: odmowa na dysku, ext4 i partycja wymiany, powrót o dwa ekrany, btrfs z LUKS, pomyłka w haśle; podsumowanie zgodne z ostatnimi wyborami |
| `--dry-run` nie zmienia dysku | maszyna, każdy etap | **tak**, obejrzane też przez krytyka: każde polecenie zapisujące jest za warunkiem |
| `--configure` zapisuje plik, a `--install` go bierze | test na zaślepkach | **tak**, dwa osobne uruchomienia, pełny zestaw; po zimnym starcie te same pliki co po kreatorze jednym ciągiem |
| Preset zapisany na jednej maszynie działa na drugiej | test na zaślepkach | **tak**, preset z kreatora na czystej maszynie; haseł ani dysku w nim nie ma |
| **Dysk** | | |
| Nietknięte inne dyski | logika wyboru dysku; maszyna z jednym dyskiem | **tak**, suma całego obcego dysku z trzema brudnymi systemami bez zmian (`dwa-dyski.sh`) |
| Kolejność dysków inna po restarcie | odtworzone na kodzie i pętlach, nie na dwóch dyskach maszyny | **tak**, przerwana na `/dev/sda`, dokończona na `/dev/sdb` |
| ext4 i xfs z pełnym zestawem | nie; ext4 tylko partycjonowanie i montowanie | **ext4 tak**, pełny zestaw i zimny start. **xfs tylko z krótką listą** (instalacja, zimny start, prąd odcięty w trzech fazach); pełnego zestawu na xfs nie było |
| Próg 40 GB i zapas na pakiety | policzone z pomiaru, dysk maszyny ma 45 GB | **tak** od dołu: pełny zestaw mieści się na ext4 na dysku 38 GB, czyli poniżej progu. Na btrfs dysk miał 45 GB |
| **Pakiety** | | |
| Zły podpis albo suma zatrzymuje instalację | maszyna (`instalacja.sh most`), krótka lista | **tak**, powtórzone: podmieniona lista sum odpada na podpisie, podmieniony pakiet na sumie, w obu razach nic nie zostało zainstalowane |
| Prawdziwy serwer pakietów | krótka lista (etap 1); pełny zestaw tylko z kopii | **tak**, pełny zestaw z `mirrors.slackware.com` (jeden przebieg) |
| Lista starsza niż 30 dni wymaga zgody | test na zaślepkach | **tak**, serwer z listą sprzed 70 dni: odmowa i wskazówka, dysk nietknięty (`klopoty.sh stara_lista`) |
| Brak sieci w trakcie pobierania | test na zaślepkach | **tak**: 15 s przerwy przechodzi samo; bez powrotu sieci koniec po 3 min z nazwą kroku, potem `--resume` i te same pliki |
| Pełny dysk w trakcie | test na zaślepkach | **tak**, staje z nazwą pakietu; po zwolnieniu miejsca `--resume` i te same pliki |
| **Wznowienie** | | |
| `--resume` w każdej fazie | odcięcie tylko w `pkg_install` (krótka lista) | **tak**, trzy łańcuchy (`fazy.sh`): 16 odcięć po fazie, 16 zaraz po zapisaniu punktu, 14 w środku fazy (bez `services` i `desktop`, za krótkie) |
| Po wznowieniu żaden plik nie jest pusty ani stary | baza pakietów i `po-starcie.sh`; treści plików nikt nie porównał z pakietami | **tak**, suma każdego pliku z zawartością pakietów (`pakiety.py`), różnice jak po instalacji bez awarii |
| `--resume` z zamkniętego kontenera, także po złym haśle | maszyna, etap 2 | z dobrym hasłem **tak**, w każdej fazie. Złe hasło przy `--resume` **niepowtórzone**: dowód z etapu 2 i testy |
| **System** | | |
| LUKS2 z Argon2id, jedno hasło, trzy warianty | maszyna, zimny start, etap 2 | wariant domyślny (jedno hasło w GRUB-ie) **tak**, w każdym przebiegu z LUKS. Dwa pozostałe **niepowtórzone**: dowód z etapu 2 |
| Plasma, SDDM, dźwięk, sieć, polkit, blokada, wyłączenie | maszyna, etap 4 | **tak**, razem z wyłączeniem z menu, także na końcowym kodzie |
| mango i niri po wizardzie z dotfiles | maszyna, system ze stanu z 19.10.2026, etap 5 | **tak**, zimny start, logowanie w SDDM, pasek, terminal ze skrótu, menu, program X11 (`komplet.sh`, zrzuty obejrzane); wizard zbudował wszystko w 37 minut |
| Aktualizacja, start z migawki, cofnięcie | maszyna, pełny zestaw z Plasmą, etap 4 | **tak**, jądro 7.2.11 -> 7.3.11 i z powrotem, pełny zestaw z trzema sesjami, każdy plik jak przed aktualizacją |
| Aktualizacja i cofnięcie, gdy są też mango i niri | aktualizacja tak (etap 5), cofnięcie nie | **tak**, logowanie do wszystkich trzech sesji przed aktualizacją, po niej (z przebudową hyprgraphics i quickshella) i po cofnięciu |
| Zegar sprzętowy i `ntpd` (#12) | nie było | **tak**, zimny start z zegarem o godzinę do przodu, poprawiony po ok. 14 s |
| Komputer nie gubi pracy przez hibernację | nie było | bez blokady **gubi**: zapisuje pamięć, wyłącza się i wstaje od zera. Po blokadzie system odpowiada, że hibernować nie umie, a Plasma tego nie proponuje. Od #13 hibernację można wybrać: [`hibernacja.md`](hibernacja.md) |
| Drukowanie i SSH włączane tak, jak mówi README | SSH w każdej próbie; CUPS nie | **tak** (`obietnice.sh`) |
| Aktualizacja bez migawek, zwykłym `slackpkg` | `slackpkg update` tak, `upgrade-all` nie | **tak**, na ext4, jądro 7.2.11 -> 7.3.11, zimny start. `upgrade-all` trzeba uruchomić dwa razy (za pierwszym `slackpkg` wymienia sam siebie), a po aktualizacji zostają 32 pliki `.new` do przejrzenia; README mówi o obu |

## Przebiegi

Wszystkie 29.12.2026 (ostatni po północy) na `void-oneau`, w kontenerze Dockera: 4 rdzenie, 5 GB pamięci (chyba że napisano inaczej), dysk 45 GB w pliku, SATA. Drzewo: kopia `-current` z 28.12.2026, live ISO Void 02.2025, LUKS2 z Argon2id i migawki, chyba że napisano inaczej. Kolejne commity różnią się poprawkami znalezionymi po drodze.

| Przebieg | Commit | Wynik |
|---|---|---|
| Pełny zestaw, zegar maszyny o godzinę do przodu, wzorzec do porównań | 6261428 | zielony; 685 390 plików zgodnych z pakietami, 0 pustych |
| Krótka lista, wzorzec do porównań | f368ddf | zielony |
| Prąd odcięty po każdej z 16 faz | f368ddf | **usterka:** konto bez katalogu domowego |
| To samo po poprawce | f33be97 | zielony, pliki jak we wzorcu |
| Prąd odcięty zaraz po zapisaniu każdego punktu | f368ddf | zielony, pliki jak we wzorcu |
| Secure Boot, live ISO Fedory | f33be97 | odmowa, dysk nietknięty |
| Sieć znika na 15 s; znika na dobre; pełny dysk; 1,5 GB pamięci | f33be97 | zielone, pliki jak we wzorcu |
| Live ISO Fedory 45, krótka lista | 1d6a06b, 179e444 | **usterki:** otwarty kontener, cicho zgubione cztery pliki |
| To samo po poprawkach | d0acb61 | zielony |
| Dwa dyski, obcy z trzema nagle wyłączonymi systemami | c6ab5cc | zielony; obie próby kontrolne zmieniają obcy dysk, instalator nie |
| Wi-Fi, WPA2 | d0acb61 | zielony |
| Wi-Fi, WPA2 i WPA3 naraz | 14704af, ad0a3a1 | stary profil się nie łączy, poprawiony tak |
| Prąd odcięty w środku faz | b6974b7 | 12 odcięć i wznowień dobrych, łańcuch przerwany przez próbę: `snapshots` trwa krócej niż ustawiony czas odcięcia |
| To samo, krótsze czasy, porównani też właściciele plików | c520a2d | zielony, 14 odcięć, pliki i właściciele jak we wzorcu. `services` i `desktop` trwają ułamek sekundy i w środku nie dały się trafić |
| mango, niri i Plasma z wizardem z dotfiles 7f5365cd, na systemie z presetu | b6974b7 | zielony |
| Aktualizacja tego systemu do `-current` z 28.12.2026, przebudowa, trzy sesje | b6974b7 | zielony |
| Start z migawki, cofnięcie, trzy sesje | b6974b7 | zielony; jedyny inny plik założyła sama próba (`sudoers.d/99-proba`), kontrola bazy pakietów powtarzana |
| Hibernacja na systemie bez blokady, zwykły VGA | c520a2d | **usterka potwierdzona:** po włączeniu system od zera, niezapisana praca przepada |
| Kreator klawiszami, pełny zestaw z prawdziwego serwera | c6ab5cc | zielony |
| Pulpit na tej instalacji | c6ab5cc | zielony poza wyłączeniem z menu |
| Preset na czystej maszynie, stan `-current` z 19.10.2026 | c6ab5cc | zielony |
| `--configure`, potem osobno `--install`, pełny zestaw | c520a2d | zielony, 685 390 plików jak we wzorcu |
| Pulpit na tej instalacji, z wyłączeniem z menu | c520a2d | zielony |
| Hibernacja po blokadzie | c520a2d | niedostępna, tak jak ma być |
| Podmieniony pakiet i podmieniona lista; lista sprzed 70 dni | c520a2d | trzy odmowy, nic nie zainstalowane |
| xfs, krótka lista | c520a2d | zielony |
| ext4 z LUKS z live ISO Fedory 45 | 119a4de | zielony |
| ext4, pełny zestaw, dysk 38 GB | 893fc2d | zielony |
| Aktualizacja z migawką, przerwana, z uszkodzonym initrd, z uszkodzonym GRUB-em | 119a4de | cztery próby zielone; ze stanu 19.10.2026 zainstalowanego z 893fc2d |
| Zwykły `slackpkg` na ext4 | 119a4de | aktualizacja i zimny start na nowym jądrze dobre. Kontrola po starcie zgłasza tylko 32 pliki `.new`, które `slackpkg` zostawia do przejrzenia (README). Pierwsza kontrola szukała też subwolumenów btrfs, bo próba źle podała system plików |
| Dwa dyski, po zmianie podglądu | 4dab9ec | zielony, obcy dysk bez zmian |
| xfs, prąd odcięty w trzech fazach zaraz po punkcie | b7ecc2a | zielony; dwie wcześniejsze próby (119a4de, 4dab9ec) zatrzymały się na błędach samej próby, nie instalatora |
| **Końcowa runda:** pełny zestaw, LUKS, migawki, zimny start | fbb2bd6 | zielony |
| …pliki względem wzorca z 6261428 | fbb2bd6 | te same; jedyna różnica to `etc/default/zram`, bo wzorzec miał wymianę w pliku |
| …pulpit | fbb2bd6 | zielony |
| …krótka lista z live ISO Fedory 45 | fbb2bd6 | zielony, te same pliki i właściciele co z Voida |
| …prąd odcięty po każdej fazie | fbb2bd6 | **usterka:** w gotowym systemie została kopia `/etc/shadow` z hashami (`shadow.cioXXXXXX`), poza tym zgodny |
| To samo po poprawce (30.12.2026) | dd7e85c | zielony, 16 odcięć, pliki i właściciele jak we wzorcu |

### Runda po przeglądach całej zmiany

Przegląd całej różnicy i drugie spojrzenie znalazły jeszcze kilka usterek (na końcu tabeli „Znalezione w etapie 7” w [`plan.md`](plan.md)), więc próby poszły od nowa. **Wszystkie 30.12.2026 na jednym commicie, 6cf0453**; później zmieniła się tylko dokumentacja.

| Próba | Wynik |
|---|---|
| Pełny zestaw, LUKS, migawki, zimny start | zielony |
| Każdy plik względem wzorca z 6261428 | te same poza `etc/default/zram` (wzorzec miał wymianę w pliku); identyczne z przebiegiem fbb2bd6 |
| Pulpit: logowanie, dźwięk, sieć, polkit, blokada, wyłączenie z menu | zielony |
| Prąd odcięty po każdej z 16 faz | zielony, pliki i właściciele jak we wzorcu |
| Prąd odcięty zaraz po zapisaniu każdego z 16 punktów | zielony, tak samo |
| Aktualizacja 7.2.11 -> 7.3.11, start z migawki, cofnięcie, ponowna aktualizacja | zielony |
| Prąd odcięty w trakcie aktualizacji; uszkodzony initrd; uszkodzony GRUB | zielone, trzy próby |
| Firmware bez wpisów startowych i takie, które je gubi | zielony: nowy GRUB trafia do `EFI/BOOT`, maszyna z niego wstaje |
| xfs, krótka lista | zielony |
| Dwa dyski, odcięty prąd, zamienione nazwy | zielony, obcy dysk bez zmian |
| Live ISO Fedory 45, krótka lista | zielony, te same pliki i właściciele co z Voida |
| `--resume` na pustym dysku, live ISO Voida i Fedory | bez fałszywego „nie dało się obejrzeć” (Void na f07cbea) |

Z wcześniejszych commitów, nie powtórzone na 6cf0453: odcięcia w środku faz (c520a2d), kreator klawiszami z prawdziwego serwera (c6ab5cc), mango i niri z aktualizacją i cofnięciem (b6974b7), ext4 z pełnym zestawem (893fc2d), Wi-Fi (d0acb61, ad0a3a1), brak sieci, pełny dysk, mało pamięci i Secure Boot (f33be97), podmienione pakiety i stara lista (c520a2d).

### Runda po zmianie kolejności faz (#13)

Hibernacja przesunęła fazę wymiany przed initrd i GRUB-a, a każdy system, także bez hibernacji, dostał hak w initrd, polecenie i zakaz w elogind. Przebiegi z 6cf0453 nie są więc dowodem dla tego kodu i najważniejsze poszły od nowa 30.12.2026. Po 9c711aa zmieniały się tylko próby i dokumentacja.

| Próba | Commit | Wynik |
|---|---|---|
| Krótka lista bez hibernacji, LUKS i migawki, wzorzec do porównań | 9c711aa | zielony |
| Prąd odcięty zaraz po zapisaniu każdego z 16 punktów, bez hibernacji | 9c711aa | zielony, pliki i właściciele jak we wzorcu |
| Prąd odcięty po każdej z 16 faz, bez hibernacji | 9c711aa | zielony, tak samo |
| Prąd odcięty w trakcie 16 faz, bez hibernacji | 9c711aa | zielony, tak samo. `services` i `desktop` trwają ułamek sekundy: nie wiadomo, czy cięcie trafiło w środek, czy tuż za |
| Prąd odcięty po fazie i w trakcie, z hibernacją | 9c711aa | oba zielone, pliki i właściciele jak we wzorcu z hibernacją |
| Pełny zestaw bez hibernacji, LUKS i migawki, zimny start | 98cf658 | zielony; 685 391 plików zgodnych z pakietami, 0 pustych |
| Pulpit na tej instalacji, z wyłączeniem z menu | 98cf658 | zielony; ekran logowania ma „Hibernację” wyszarzoną, menu Plasmy jej nie pokazuje |
| Krótka lista w innych układach: LUKS z samym zram (d3f0b1d), ext4 z partycją wymiany (d3f0b1d), btrfs bez LUKS i ext4 z LUKS (da7299d), xfs (d3f0b1d) | w nawiasach | zielone; na xfs dwa błędy zgłosiła sama próba, bo szukała pliku wymiany w miejscu z btrfs. Poprawiona, na xfs nie powtórzona |

### Dwa dyski po #13 (31.12.2026)

Próba `dwa-dyski.sh` na nowej kolejności faz pokazała usterkę, której wcześniej nikt nie szukał: bez hibernacji initrd wznawiał z każdej partycji z zapisaną sesją, więc start Slackware kasował sesję zahibernowanego systemu z drugiego dysku ([`hibernacja.md`](hibernacja.md), „Cudza zapisana sesja”). Poprawka zmienia initrd każdego systemu bez hibernacji.

| Próba | Commit | Wynik |
|---|---|---|
| Dwa dyski z hibernacją, przed poprawką: instalacja przerwana, zamienione nazwy, hibernacja w obu kolejnościach | e0e1da9 | zielony. /, partycja EFI, wymiana i miejsce wznowienia na naszym dysku, start naszym wpisem, obcy dysk co do bajtu bez zmian |
| Start obok zahibernowanego systemu na drugim dysku, hibernacja wyłączona | e0e1da9 | **usterka:** znak zapisanej sesji skasowany |
| Dwa dyski bez hibernacji, na końcu start obok zahibernowanego systemu | 610c1ba | zielony |
| Dwa dyski z hibernacją, potem `hibernation-setup on` i `off` w działającym systemie | 610c1ba | zielony: sesja wraca w obu kolejnościach i po ponownym `on`, po `off` initrd nie szuka sesji, a cudza zostaje |
| Krótka lista bez hibernacji, prąd odcięty zaraz po punkcie każdej z 16 faz i po każdej fazie | 610c1ba | dwa łańcuchy zielone, pliki i właściciele jak we wzorcu |
| Pełny zestaw bez hibernacji, LUKS i migawki, zimny start, pulpit z wyłączeniem z menu | 610c1ba | zielony; 685 391 plików zgodnych z pakietami, 0 pustych; w initrd nie ma modułu `resume`, a hibernacja jest wyszarzona przy logowaniu i nie ma jej w menu Plasmy |

### Przerwana aktualizacja po #13 (31.12.2026)

| Próba | Commit | Wynik |
|---|---|---|
| Aktualizacja 7.2.11 -> 7.3.11 z hibernacją, prąd odcięty w dziesięciu chwilach, zaraz po zapisie na dysk | fc764e7 | zielony. W dziewięciu system wstaje sam, w jednej z migawki; sesja z hibernacji wraca zawsze, gdy elogind ją proponuje; po cofnięciu każdy plik jak przed aktualizacją ([`aktualizacja.md`](aktualizacja.md), „Prąd odcięty w trakcie aktualizacji”) |
| Aktualizacja bez hibernacji, start z migawki, cofnięcie, ponowna aktualizacja | fc764e7 | zielony; w nowym initrd nie ma modułu `resume` |

Czego na tej kolejności faz wtedy nie powtórzono (live ISO Fedory, prawdziwy serwer pakietów, uszkodzony GRUB, brak sieci, pełny dysk, mango i niri), jest niżej w „Powtórka na końcowym kodzie”.

W chwili odcięcia prądu log prób miewa linię `stack smashing detected`, tak samo przed tą zmianą. Nie ustaliłem, który program ją wypisuje; pliki po każdym łańcuchu są takie jak po instalacji bez awarii. Nie jest to `ssh` gospodarza: 31.12.2026 linia padła przy 2 z 21 odcięć, a nakładka zapisująca jego sygnały nie zapisała żadnego.

### Menu GRUB-a po nowym initrd (#14, 31.12.2026)

`geninitrd` pisał menu przez `update-grub`, czyli w miejscu. Teraz pisze je nasz hak, obok i jednym krokiem ([`aktualizacja.md`](aktualizacja.md), „Dlaczego tak”). Hak wgrywa faza `initrd`, więc zmiana dotyczy każdej instalacji.

| Próba | Commit | Wynik |
|---|---|---|
| Wymiana samego jądra przez `upgradepkg`, LUKS, btrfs, hibernacja (`aktualizacja.sh menu`) | bd77671 | zielony: w menu nowe jądro i migawka ze starym, plik podmieniony, nie przepisany. Bez haka ta sama próba widzi zapis w miejscu |
| Zapis menu się nie udaje | bd77671 | zielony: stare menu co do bajtu, `geninitrd` o tym mówi, komputer wstaje na nowym jądrze |
| Aktualizacja z hibernacją, start z migawki, cofnięcie, ponowna aktualizacja, hibernacja po wymianie jądra | bd77671 | zielony, po cofnięciu żaden plik się nie różni |
| Zwykły `slackpkg upgrade-all`, pełny zestaw, ext4 bez LUKS i migawek | bd77671 | zielony: 7.2.11 -> 7.3.11, plik menu podmieniony, w menu tylko nowe jądro, komputer z niego wstał |
| Prąd odcięty w fazach od `swap` do `finalize`: przed, po i w trakcie (21 odcięć) | bd77671 | trzy łańcuchy zielone, pliki i właściciele jak we wzorcu |

Nie sprawdzone: odcięcie prądu dokładnie wtedy, gdy hak pisze menu w trakcie aktualizacji. Za tym stoi pomiar samego zapisu na btrfs, a na ext4 nie był powtórzony. Próba pulpitu (`pulpit.sh`) szła dopiero w powtórce niżej.

### Powtórka na końcowym kodzie (31.12.2026)

Próby, których nikt nie powtórzył po zmianie kolejności faz (#13) i menu GRUB-a (#14). Wszystkie na b15db9f, bez zmian w instalatorze. LUKS2 z Argon2id i migawki w każdej próbie, która dochodzi do instalacji, poza trzema odmowami przy złej liście i złym pakiecie. Próby aktualizacji zaczynają od stanu `-current` z 19.10.2026.

| Próba | Wynik |
|---|---|
| Krótka lista bez przeszkód, wzorzec do porównań | zielony, lista różnic względem pakietów co do wiersza jak na 9c711aa |
| Sieć znika w połowie pobierania i nie wraca | zielony: koniec po 3 min 18 s z nazwą kroku, `--resume` po powrocie sieci, pliki i właściciele jak we wzorcu |
| Sieć znika na 15 s | zielony: instalacja idzie dalej sama, pliki jak we wzorcu |
| Pełny dysk w trakcie instalowania pakietów | zielony: staje z nazwą pakietu, `--resume` po zwolnieniu miejsca, pliki jak we wzorcu |
| Live ISO Fedory 45, krótka lista | zielony, te same pliki i właściciele co z Voida |
| Uszkodzony program GRUB-a i brak jego modułów (`aktualizacja.sh zapas`) | zielony: startuje kopia z `EFI/BOOT`. Nowy krok próby: `geninitrd` pisze menu już po uszkodzeniu, plik jest podmieniony, a kopia startuje z tego menu |
| Kreator klawiszami i pełny zestaw z `mirrors.slackware.com` (przekierował na lustro w Polsce, lista z 30.12.2026), z hibernacją i plikiem wymiany | zielony: 1917 pakietów, instalacja ok. 17 min, zimny start i kontrola bez błędów. Jeden przebieg |
| Pulpit na tej instalacji | zielony: logowanie, dźwięk, sieć, polkit, blokada, wyłączenie z menu |
| Hibernacja z niezapisanym tekstem na tej instalacji (`pulpit.sh praca`) | zielony: ten sam proces edytora, tekst wraca i daje się zapisać |
| mango i niri na tej instalacji, wizard z dotfiles 915a6ccb | zielony: 41 pakietów w 39 min, zimny start, logowanie w SDDM do obu, pasek, terminal ze skrótu, menu, program X11, dźwięk; zrzuty obejrzane |
| Włączony Secure Boot, live ISO Fedory | zielony: odmowa, dysk nietknięty |
| Lista pakietów sprzed 72 dni bez zgody; podmieniona lista sum; podmieniony pakiet | zielone: trzy odmowy, nic nie zainstalowane, przy obu listach dysk nietknięty |
| 1,5 GB pamięci, instalacja i start | zielony, pliki jak we wzorcu |
| Wi-Fi w kreatorze: WPA2 oraz WPA2 i WPA3 naraz (live ISO Fedory, wirtualny nadajnik) | zielone: złe hasło odrzucone, dobre łączy, profil dla instalowanego systemu też |
| Aktualizacja: uszkodzony initrd nowego jądra, Ctrl+C w trakcie, zerwane SSH w trakcie | zielone, trzy próby: start z migawki i cofnięcie oddają te same pliki, a po zerwanym SSH aktualizacja dobiega końca sama |
| Firmware bez wpisów startowych i takie, które je gubi (`aktualizacja.sh bez_wpisu`) | zielony |
| Zegar maszyny o godzinę do przodu, zimny start pełnego zestawu | zielony: `ntpd` poprawił czas w niecałe dwie minuty |
| Drukowanie i zwykły `slackpkg` według README (`obietnice.sh`) | zielony |

Dwa błędy zgłosiły same próby, nie instalator. `czlowiek.sh koniec` kończył się na jednym chwilowym błędzie SSH; instalacja szła dalej i próba dołączyła do niej z powrotem. `pulpit.sh wylacz` nie trafiał w „Wyłącz”: gdy jest hibernacja, Plasma zwija przyciski menu pod „Posiedzenie”. Po poprawce wyłączenie powtórzone na tej samej sesji.

**Czy przed prawdziwym komputerem trzeba jeszcze coś sprawdzić w maszynie: w instalatorze nie.** Z prób sprzed #13 niepowtórzone zostały: aktualizacja i cofnięcie systemu z mango i niri (b6974b7) oraz preset i osobne `--configure` z `--install` (c6ab5cc, c520a2d). Żadna nie decyduje o tym, czy pierwsza instalacja się uda. Luki przyjęte 30.12.2026 są w [`plan.md`](plan.md), „Handoff”.

Brakuje natomiast pendrive'a do próby GRUB-a (niżej, punkt 5): w repo nie ma na niego skryptu ani przepisu. Można go zbudować i przećwiczyć w maszynie.

## Czego maszyna wirtualna nie sprawdzi

| Rzecz | Dlaczego nie tutaj | Co się stanie, gdy zawiedzie |
|---|---|---|
| Pamięć dla GRUB-a na Argon2id | firmware laptopa dzieli pamięć inaczej niż OVMF | GRUB nie otworzy dysku mimo dobrego hasła; ratunek bez reinstalacji: PBKDF2 z live ISO ([`luks.md`](luks.md)) |
| Karta Wi-Fi i jej firmware | w maszynie działa tylko wirtualny nadajnik | instalacja po kablu albo telefonie USB; system bez sieci do czasu dogrania firmware |
| Bateria, usypianie, wybudzanie, klapa | maszyna ich nie ma | praca do rozładowania, zawieszenie po wybudzeniu |
| Prawdziwa karta graficzna, jasność, dwa monitory | sprawdzone tylko virtio z 3D, zwykły VGA i brak sterownika | w najgorszym razie logowanie tekstowe zamiast czarnego ekranu |
| Wpis startowy w firmware | OVMF przyjmuje każdy; część laptopów gubi wpisy albo startuje tylko `EFI/BOOT` | kopia programu GRUB-a leży w `EFI/BOOT/BOOTX64.EFI` od instalacji, tam zagląda każdy firmware; gdy wpisu nie ma, wymiana GRUB-a odświeża także ją |
| Dysk, który przy braku prądu gubi własną pamięć podręczną | dysk maszyny zapisuje wszystko, co dostał | niepełne pliki mimo `sync`; wykryje je `fazy.sh zgodnosc`, nie baza pakietów |
| Bluetooth z prawdziwym urządzeniem, kamera, czytnik linii papilarnych | brak w maszynie | brak funkcji, system działa |
| Klawisze funkcyjne i mikrofon | brak w maszynie | jak wyżej |

## Co zebrać z wybranego komputera przed instalacją

Z live ISO na tym komputerze, bez zapisu na dysk:

1. **Model i firmware:** `dmidecode -t system -t bios -t baseboard`, tryb startu (`ls /sys/firmware/efi`, `cat /sys/firmware/efi/fw_platform_size`), stan Secure Bootu (`mokutil --sb-state`).
2. **Wpisy startowe:** `efibootmgr -v`, przed i po próbie dodania wpisu z pendrive'a.
3. **Dyski:** `lsblk -o NAME,SIZE,MODEL,SERIAL,TRAN,ROTA,DISC-GRAN,PHY-SEC,LOG-SEC,FSTYPE,LABEL`. Co na nich jest i czy jest kopia. Dysk jest kasowany w całości.
4. **Karty:** `lspci -nnk` i `lsusb`, osobno sieć, grafika, dźwięk. Do tego `dmesg | grep -iE 'firmware|error|failed'` z live ISO z nowym jądrem.
5. **Pamięć:** `free -h` (przy hibernacji plik albo partycja wymiany dostaje co najmniej tyle miejsca na dysku), a przy GRUB-ie próba z pendrive'a: mały kontener LUKS2 z Argon2id 256 MB, otwarcie z menu GRUB-a na tym firmware.
6. **Zasilanie:** `cat /sys/power/state /sys/power/mem_sleep`, `upower -d`, czy klapa i przycisk zgłaszają zdarzenia (`acpi_listen`).
7. **Zegar:** czy był tam Windows (`hwclock -r` a prawdziwa godzina).
8. **Wi-Fi:** czy karta widzi sieć domową, w tym 5 i 6 GHz, i czy sieć wymaga WPA3. Kreator zna WPA2 i sieci otwarte. Sieć WPA2 z obowiązkową ochroną ramek (PMF) też się nie połączy.
