# Instalator Slackware: kontekst dla Claude Code

Interaktywny instalator Slackware64 `-current` w terminalu (Bash). Klon repo na dowolnym live ISO, `./install.sh`, kreator, a na końcu zaszyfrowany system z migawkami i pulpitem. Instaluje pełny zestaw z Plasmą (i krótką listę do testów, `PACKAGE_SET=minimal`). mango, niri i innych programów spoza dystrybucji **nie buduje**: robi to po instalacji osobny wizard (`docs/pulpit.md`). Sprawdzony tylko w maszynie wirtualnej.

- Decyzje, fakty ze źródłami, ryzyka: `docs/projekt.md`.
- Szyfrowanie: co zmierzono, GRUB, klawiatura, klucz, ratunek: `docs/luks.md`.
- Aktualizacja i cofanie na zainstalowanym systemie: `docs/aktualizacja.md`.
- Hibernacja: skąd jądro bierze obraz pamięci, kolejność w initrd, próby: `docs/hibernacja.md`.
- Pulpit, logowanie, podział pracy z wizardem z dotfiles: `docs/pulpit.md`.
- Etapy, lista usterek z testami, maszyna testowa, handoff: `docs/plan.md`. **Zacznij od sekcji „Handoff”.**
- Zadania: [Forgejo](https://git.szoniu.pl/szoniu/slackware/issues), kod na GitHubie.

## Skąd jest kod

Kopia `void` z commita **b56e23d** (`main`, 28.12.2026). Pierwszy commit w historii to dosłowna kopia zachowanych plików, więc `git diff 9af053b -- <plik>` pokazuje, co zmieniło się względem void. Wspólną poprawkę z void przenosisz ręcznie: `git -C ../void log f84156b..origin/main`, potem ocena, czy dotyczy. Zmiany do **f84156b** (PR #19 void) są już ocenione: wymiana i `mesa` są tu od początku, reszta dotyczyła dual-bootu. Numery `void#N` i `gentoo#N` w komentarzach to zgłoszenia w tamtych repo.

## Budowa

1. **Proces zewnętrzny** (live ISO): `preflight`, `disks`, `pkg_index`, `pkg_download`, `pkg_verify`, `pkg_install`, `chroot`.
2. **Proces wewnętrzny** (`install.sh __chroot_phase`): fazy z `_do_chroot_phases`. Instalator kopiuje się do systemu docelowego i uruchamia tam siebie, z czystym środowiskiem (`env -i`).

| Plik | Co robi |
|---|---|
| `install.sh` | argumenty, tryby, bramka niedokończonych faz, kolejność faz |
| `lib/constants.sh` | ścieżki, `CONFIG_VARS`, `CHECKPOINTS`, `PLANNED_FUNCTIONS` |
| `lib/config.sh` | zapis, odczyt bez wykonywania, walidacja |
| `lib/utils.sh` | `try`, punkty kontrolne, sprawdzanie live ISO |
| `lib/livetools.sh` | brakujące narzędzia live ISO przez jego menedżer pakietów |
| `lib/pkg.sh` | podpisana lista, pobieranie, weryfikacja, `installpkg`, dziennik postępu |
| `lib/initrd.sh`, `services.sh` | `geninitrd` z dracutem i kontrola wyniku; usługi w `/etc/rc.d` |
| `lib/clock.sh` | zegar sprzętowy w UTC, gdy czas zgadza się z serwerem pakietów; `ntpd` pełnego zestawu |
| `lib/resume.sh` | szukanie przerwanej instalacji, odczyt ustawień z dysku |
| `lib/disk.sh` | plan i wykonanie partycjonowania, LUKS, montowanie |
| `lib/system.sh`, `swap.sh`, `luks.sh`, `bootloader.sh` | nazwa, język, konta, fstab, wymiana, crypttab, GRUB i wpis EFI |
| `lib/desktop.sh` | poziom 4, SDDM, klawiatura graficzna, kolor, polkit; pakiety daje dystrybucja |
| `lib/snapshots.sh`, `data/system/` | to, co zostaje w systemie: `slackpkg-snapshot`, migawki w menu, wymiana GRUB-a, pilnowanie ustawień |
| `lib/hibernation.sh` | rozmiar wymiany według pamięci, wywołanie `data/system/hibernation-setup` (miejsce obrazu, kontrola gotowego systemu, blokada) |
| `lib/dialog.sh`, `tui/` | okna (`gum` z repo, zapasowo `dialog` i `whiptail`), ekrany kreatora |
| `tests/` | testy jednostkowe; `tests/e2e/` maszyna wirtualna |

Kroki należące do wybieralnej części systemu są w `PLANNED_FUNCTIONS` jako `funkcja:etap:część`. Niewybraną część `run_step` pomija, a wybraną bez kodu zatrzymuje bramka, zanim ruszy dysk. Dopisanie funkcji w `lib/` samo ją odblokowuje.

## Zasady, których pilnują testy

- **Dysk z rozpoczętą instalacją nigdy nie jest partycjonowany.** Wznowienie tylko montuje, a gdy się nie da, przerywa. Partycjonowanie następuje wyłącznie po kreatorze (ERASE i YES) albo przy `--install` z pliku.
- Tylko cały dysk. Inna wartość `PARTITION_SCHEME` jest odrzucana, nigdy ignorowana.
- Wartości z konfiguracji i z dysku (`crypttab`, `fstab`) to dane: bez `source` i `eval`, do `bash -c` tylko jako argumenty.
- Hasło i hash nigdy w argumentach polecenia ani w logu, bo `try` zapisuje całe polecenie. Idą przez środowisko albo stdin.
- Klucz LUKS powstaje tylko na zamontowanym, zaszyfrowanym dysku (`luks_ensure_keyfile`), nigdy w `/tmp`. Najpierw plik, potem slot. Do initrd trafia tylko, gdy `/boot` leży w naszym kontenerze, a initrd czyta tylko root.
- Hasło otwarte przy wznowieniu nie jest hasłem nowego kontenera: przed nową instalacją `luks_forget_passphrase`. Nowe przechodzi `luks_passphrase_problem`, bo GRUB zna tylko ASCII i układ US.
- Przed `checkpoint_clear` i nowym partycjonowaniem `release_other_target`: pod celem może wisieć przerwana instalacja z innego dysku.
- `grub-install` czyta tylko `/etc/default/grub`, `grub.d` jest dla `grub-mkconfig`.
- GRUB przy braku pamięci na Argon2id mówi `Invalid passphrase`, jak przy złym haśle (zmierzone, `pendrive.sh proba`).
- Weryfikacja podpisu pakietów nie idzie przez `try`, bo jego menu ma „pomiń ten krok”: zła kończy się `die`. Krok niezbędny, który może paść niewinnie (sieć), idzie przez `try_must`.
- Weryfikacja liczy to, co sprawdzone, a nie to, co padło. Pusty wynik nigdy nie znaczy „gotowe”.
- Postęp instalacji pakietów mówi dziennik `packages/installed`, nie baza `pkgtools`: `installpkg` wpisuje pakiet przed rozpakowaniem i ukrywa błędy `tar`.
- Od startu `pkg_install` (plik `packages/started`) lista jest zamrożona, a wznowienie nie pyta serwera. Wszystkie pliki idą z jednego serwera, bo `mirrors.slackware.com` część żądań przekierowuje.
- Kod wyjścia `geninitrd` i `grub-install` niczego nie dowodzi. Sprawdzasz plik initrd i to, czy wpis EFI wskazuje **naszą** partycję ESP. Gdy kontrola końcowa pada, cofa punkty faz, które ma powtórzyć `--resume`.
- Skrypty z `data/system` działają po instalacji, bez instalatora: nie wczytują `lib/`. Pakiety są ruszane dopiero, gdy migawka jest w `grub.cfg`. Menu powstaje obok i wchodzi przez `mv`, także po każdym `geninitrd` (`15-grub-menu.sh`), bo `update-grub` pisze je w miejscu i prąd w złej chwili zostawia komputer bez menu i migawek (zmierzone, #14), a cofnięcie to jedno `mv --exchange`.
- `slackpkg` kończy się z 0 także przy braku serwera, złym podpisie, cudzej blokadzie i po Ctrl+C; 20 to „nic do zrobienia”, 50 „wymieniłem sam siebie”. Sukces poznajesz po zdaniu, które wypisuje, nigdy po braku błędu. Po przerwanym `upgradepkg` proponuje usunąć obie wersje pakietu, więc droga jest jedna: `rollback`.
- Usługi uruchamiane przez skrypty pakietów dziedziczą deskryptory: blokada nie może iść do `slackpkg` (`9>&-`).
- Programy spoza Slackware (nazwa pakietu nie figuruje w `pkglist`) `slackpkg-snapshot` tylko sprawdza i wypisuje, gdy brak im biblioteki. Niczego nie przebudowuje, a kod wyjścia zostaje 0: system jest cały. `upgrade-all` zostawia też pakiety usunięte z dystrybucji (`Removed.` w ChangeLogu): te mają osobną radę.
- `ldd` o brakującym pliku mówi na stdout, a o bibliotece bez potrzebnej wersji na stderr, w obu przypadkach z kodem 0. Zmiany Qt pod Quickshellem nie widzi wcale.
- Pliki w `/etc/dracut.conf.d` pakietów potrafią przypisać `install_items=`. Nasz ma nazwę `zz-…`, żeby był ostatni.
- Plik wymiany na btrfs leży na `@swap`: przy aktywnym w `@` migawki się nie da zrobić.
- Ekran kreatora pokazuje wartość już ustawioną: samo Enter niczego nie zmienia.
- Kroki faz wołasz przez `run_step`, wtedy próba na sucho ich nie wykona. Piszą po `/etc` maszyny, na której działają. Próba na sucho ma własny katalog na punkty kontrolne, konfigurację i `MOUNTPOINT`.
- Przed zapisem tablicy partycji nic nie może trzymać dysku, a po nim jądro musi znać nowe granice. Sama nazwa `/dev/sda2` niczego nie dowodzi.
- Pułapka wyjścia sprząta tylko to, co zamontował ten proces.
- **Obcego systemu plików nie zmienia nawet podgląd.** `mount -o ro` odtwarza dziennik, czyli zapisuje. Podgląd idzie przez `mount_untouched`, z blokadą zapisu na urządzeniu.
- Pod systemd usługi live ISO dostają kopię każdego montowania i trzymają dysk. Cel jest prywatny (`_keep_mounts_here`), zanim cokolwiek pod nim stanie.
- Skrypty pakietów działają na live ISO: `installpkg` idzie w `unshare -m` z kontami Slackware w `/etc/passwd` i `/etc/group`, a `tar` z `--numeric-owner --absolute-names`. Bez tego pliki dostają cudze grupy albo giną po cichu. Na końcu `_pkg_lost_files` porównuje bazę z dyskiem.
- initrd nie dostaje opcji montowania z live ISO (`zz-cmdline.conf`): podaje je tylko GRUB.
- Hibernację pulpit proponuje tylko, gdy `hibernation-setup check` widzi komplet w gotowym `grub.cfg` i initrd. Inaczej zostaje blokada w `sleep.conf.d`, bo bez `resume=` niezapisana praca przepada (zmierzone, #13). Kreator domyślnie proponuje „nie”.
- **Nic nie może zamontować dysku przed próbą wznowienia, a start, który nie wznowił, porzuca obraz, zanim zamontuje dysk** (`drop-image.sh`, hak `pre-mount` 11). Wpisy migawek mają `noresume`. Inne jądro odrzuca zapisaną pamięć i sesja przepada (zmierzone), więc po jego wymianie i po `rollback` hibernacji nie ma do restartu (zakaz w `/run`). Bez tego następny start wstaje ze starej pamięci: na btrfs po cichu znika wszystko, co zapisano pomiędzy, a ext4 jest uszkodzony (zmierzone, `hibernacja.sh bez_haka`).
- Moduł `resume` dracuta jest w initrd tylko razem z `resume=` w menu. Bez `resume=` wznawia z każdej partycji z zapisaną sesją, także cudzej, i ją kasuje (zmierzone, `hibernacja.sh cudza_sesja`).
- Własne haki initrd leżą w `/etc/dracut/hooks`, nie w module: katalog modułów przeniósł się między dracutem 112 a 113. Faza `swap` jest przed `initrd` i `bootloader`, bo oba muszą znać miejsce wymiany.
- `gum` z pytaniem uruchamia tylko `_gum_ask`: na ten czas wyłącza zamianę Entera na nową linię (`icrnl`), bo wczesny Enter byłby „w dół”, i zawsze ją przywraca, bo `read` w drogach zapasowych by się nie skończył. Terminal sprząta tylko proces, który go zmienił.
- Okno, które niczego nie rozstrzyga, idzie przez `notify`: Esc nie przerywa, a tryb bez obsługi nie czeka.
- Ustawienia pulpitu są domyślne dla systemu (`/etc/xdg`, skrypt `updates` Plasmy), nigdy w katalogu domowym ani w plikach pakietów. Brak czegoś, na czym rysuje się logowanie, zostawia poziom 3, nie czarny ekran.
- Linia `initrd` w GRUB-ie ma na pełnym zestawie trzy pliki: mikrokod jest przed initrd.
- `ntpd` bez zegara lokalnego (`127.127.1.0`) na liście źródeł: po pięciu minutach bez sieci zużywa na niego jedyną dużą poprawkę, a potem kończy pracę na godzinie różnicy.
- Slackware ma konto root z pustym hasłem (`root::` w pakiecie `etc`).
- Teksty na konsolę w ASCII. Font konsoli nie ma pauzy, strzałek ani zaokrąglonych ramek.

## Pułapki Basha

- Funkcja nie kończy się samym `[[ … ]] && …`: pod `set -e` fałsz przerywa instalator.
- Zaślepka w teście widzi zmienne lokalne funkcji, która ją woła (`answer`, `IFS`). Nazywaj zmienne zaślepek inaczej.
- Bez `grep -q` w potoku: kończy po pierwszym trafieniu, a `pipefail` robi z „jest” „nie ma”. Pisz `grep … >/dev/null`.
- `$(dialog_yesno …)` łapie też samo okno; odpowiedzią jest kod wyjścia. Esc to 128 albo 255, nie „nie”.
- `HOSTNAME` ustawia sam bash; `constants.sh` ją kasuje.
- Test ze ścieżką `${S}/boot` zaczyna zaślepki od `: "${S:?}"`: pusta zmienna to prawdziwe `/boot`.

## Testy

```bash
tests/run.sh                 # wszystko równolegle, razem z shellcheck
tests/run.sh disk resume     # wybrane pliki
```

Zmiana usuwająca usterkę dostaje test, który czerwienieje po jej przywróceniu; sprawdź to mutacją na kopii repo. Zaślepiaj polecenia systemu, nie funkcje instalatora.

**Partycjonowanie tylko w maszynie wirtualnej.** `tests/e2e/vm.sh` (opis w nagłówku) stawia ją z limitem 4 rdzeni i 6 GB:

```bash
vm.sh setup && vm.sh live proba && vm.sh wpusc && vm.sh wgraj
vm.sh ssh bash /root/slackware/tests/e2e/gosc.sh    # prawdziwy dysk, LUKS, wznowienie
kreator.sh ~/zrzuty                                 # cały kreator ze zrzutami ekranu
vm.sh stop
```

Prawdziwa instalacja z zimnym startem, z kopii drzewa podawanej przez `serwer.py`:

```bash
vm.sh drzewo                                        # raz: obraz DVD, 5,5 GB
instalacja.sh calosc proba                          # instalacja, start z dysku, kontrola, logowanie
instalacja.sh awaria proba && instalacja.sh wznow proba && instalacja.sh czekaj
instalacja.sh most proba                            # podmieniony pakiet i lista sum
instalacja.sh calosc proba LUKS_ENABLED=yes         # to samo na zaszyfrowanym dysku
instalacja.sh pomylka proba                         # złe hasło w GRUB-ie, potem dobre
```

Aktualizacja i cofanie, ze starszego podpisanego drzewa do nowszego:

```bash
vm.sh starsze                                       # raz: pakiety krótkiej listy, 250 MB; "starsze pelne" to 4 GB
aktualizacja.sh stary proba LUKS_ENABLED=yes        # instalacja i wzorcowa kopia dysku
aktualizacja.sh calosc proba                        # w przód, start z migawki, cofnięcie, w przód
aktualizacja.sh awaria proba && aktualizacja.sh initrd proba && aktualizacja.sh zapas proba
przerwana.sh calosc proba                           # prąd odcięty w dziesięciu chwilach, hibernacja i cofnięcie po każdej
```

Gospodarz bez systemd (Void): raz `vm.sh obraz`, dalej tak samo, w kontenerze Dockera z tym samym limitem.

Pełny zestaw i pulpit (raz `vm.sh obraz`, potrzebne `/dev/dri/renderD128`; instalacja ok. 13 minut):

```bash
export VM_GPU=3d
instalacja.sh calosc pelny PACKAGE_SET=full LUKS_ENABLED=yes ENABLE_SNAPSHOTS=yes
pulpit.sh calosc pelny ~/zrzuty                     # logowanie, dźwięk, sieć, polkit, blokada, wyłączenie
```

Awarie i inne warunki (opis w nagłówku każdego skryptu):

```bash
fazy.sh wzorzec w LUKS_ENABLED=yes                  # instalacja bez awarii, wzorzec plików i właścicieli
WZORZEC=w fazy.sh lancuch proba po LUKS_ENABLED=yes # prąd odcięty w każdej fazie; także "przed" i "w"
dwa-dyski.sh proba                                  # obcy dysk bez zmian, nazwy zamienione w trakcie
klopoty.sh siec proba                               # także mrugniecie, pelny_dysk, pamiec, stara_lista, secureboot
czlowiek.sh kreator ~/zrzuty                        # prawdziwa instalacja klawiszami, z rozmyślaniem się
VM_LIVE=fedora instalacja.sh calosc proba           # live ISO z systemd, dnf i SELinuksem; także wifi.sh
```

`dwa-dyski.sh` i `fazy.sh` nie ufają bazie pakietów: liczą sumę dysku i każdego pliku. Zrzuty obejrzyj: to, że SDDM wybiera X11 zamiast Waylanda, było widać tylko na nich.

Pendrive do próby GRUB-a na prawdziwym komputerze (obraz w pliku, bez roota; instrukcja w `docs/luks.md`):

```bash
pendrive.sh obraz pendrive.img && pendrive.sh proba pendrive.img
```

Hibernacja, zwykły VGA (z kartą 3D jądro odmawia), dysk z `SWAP_TYPE=file SWAP_SIZE_MIB=5120 HIBERNATION=yes`:

```bash
pulpit.sh hibernacja hib                            # zapis, zimny start, sesja wraca
VM_GPU=fhd pulpit.sh praca pelny ~/zrzuty           # pełny zestaw: edytor z niezapisanym tekstem, Plasma
hibernacja.sh wzor hib && hibernacja.sh migawka hib # także kolejnosc, obcy, bez_haka, prad, mala, zle_miejsce, jadro
```

mango i niri z zewnętrznego wizarda, na systemie z tego instalatora (katalog z wizardem podajesz sam):

```bash
kompozytory.sh wgraj <katalog> && kompozytory.sh buduj
kompozytory.sh sesja pelny mango ~/mango.png        # zimny start, logowanie, terminal, menu, X11
kompozytory.sh aktualizuj                           # po niej lista programów bez bibliotek i przebudowa
```

Między przebiegami na tym samym dysku `instalacja.sh czysc`, nigdy samo `wipefs`: zamontowany cel instalator bierze za przerwaną instalację.

## Jak dodać

- **Zmienną:** `CONFIG_VARS` w `lib/constants.sh`, ekran, walidacja w `validate_config`, a przy danych tej maszyny także `PRESET_HW_VARS`.
- **Ekran, który sam się pomija:** patrzy na `_WIZARD_DIRECTION`, inaczej Wstecz się od niego odbije.
- **Ekran:** `tui/<nazwa>.sh` z `screen_<nazwa>` (zwraca `TUI_NEXT`, `TUI_BACK`, `TUI_ABORT`), `source` i `register_wizard_screens` w `install.sh`, wpis w teście „samo Enter”.
- **Pakiet do krótkiej listy:** `data/packages-minimal.txt` razem z bibliotekami; po instalacji `po-starcie.sh` wypisuje programy bez bibliotek.
- **Fazę:** `CHECKPOINTS`, `run_inner_phase` albo `INSTALL_PHASES`, a gdy faza zostawia plik, warunek w `checkpoint_validate`.

Repo jest publiczne: bez danych firmowych, adresów sieci domowej i haseł.
