#!/usr/bin/env bash
# tests/e2e/aktualizacja.sh — aktualizacja i cofanie na prawdziwym systemie, po zimnym starcie
#
# Przedtem: vm.sh setup, vm.sh starsze i nowsze drzewo (vm.sh drzewo).
#   aktualizacja.sh stary <dysk> [ZMIENNA=w...]   instalacja ze starszego drzewa, zimny start i kontrola
#   aktualizacja.sh calosc <dysk>     aktualizacja, zimny start, start z migawki, cofnięcie, zimny start, kontrola;
#                                     na pełnym zestawie (stary <dysk> PACKAGE_SET=full, VM_GPU=3d) także Plasma
#   aktualizacja.sh awaria <dysk>     odcięcie zasilania, gdy znikło stare jądro; start z migawki i cofnięcie
#   aktualizacja.sh przerwanie <dysk> Ctrl+C w trakcie: polecenie mówi, dokąd wrócić, i cofnięcie wraca
#   aktualizacja.sh rozlaczenie <dysk> zerwane SSH w trakcie: aktualizacja dobiega końca
#   aktualizacja.sh initrd <dysk>     zepsuty most: uszkodzony initrd nowego jądra, ratunek z menu
#   aktualizacja.sh zwykla <dysk>     bez migawek, trzema poleceniami slackpkg z README; dysk po "instalacja.sh calosc"
#                                     ze starszego drzewa (MIRROR_URL=https://10.0.2.2:8443/starsze-pelne)
#   aktualizacja.sh zapas <dysk>      zepsuty program GRUB-a i brak jego modułów: startuje kopia zapasowa,
#                                     z menu, które hak initrd zapisał już po uszkodzeniu
#   aktualizacja.sh menu <dysk>       nowe jądro zwykłym slackpkg: menu podmienione, a nie przepisane, z nowym jądrem
#                                     i migawkami; nieudany zapis zostawia stare i komputer z niego wstaje
#   aktualizacja.sh bez_wpisu <dysk>  firmware bez wpisów startowych i takie, które je gubi: nowy GRUB trafia
#                                     do EFI/BOOT, skąd ta maszyna naprawdę startuje
# oraz osobne kroki: przygotuj, aktualizuj, zimny, z_migawki, cofnij, kontrola (opis przy funkcjach)
#
# "stary" robi też kopię dysku (<dysk>-wzor.qcow2); pozostałe próby zaczynają od niej.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
vm()   { bash "${HERE}/vm.sh" "$@"; }
inst() { bash "${HERE}/instalacja.sh" "$@"; }
die()  { echo "aktualizacja.sh: $*" >&2; exit 1; }
ok()   { if [[ "$2" == "$3" ]]; then echo "  OK   $1: $3"; else echo "  ŹLE  $1: oczekiwano '$2', jest '$3'"; exit 1; fi; }
pelny()      { grep -q '^PACKAGE_SET=full' "${VM_DIR}/konf.txt" 2>/dev/null; }
# plasma — czy po tym starcie da się zalogować do pulpitu
plasma() {
    if ! pelny; then return 0; fi
    bash "${HERE}/pulpit.sh" sddm; bash "${HERE}/pulpit.sh" zaloguj "${VM_DIR}/plasma-$1.png"
    ok "Plasma: $1" "SESJA OK" "$(bash "${HERE}/pulpit.sh" sesja | tee "${VM_DIR}/plasma-$1.txt" | tail -1)"
}
szyfrowany() { grep -q '^LUKS_ENABLED=yes' "${VM_DIR}/konf.txt" 2>/dev/null; }

stary() {
    local dysk="$1"; shift
    inst live "${dysk}"; inst czysc || true
    local drzewo=starsze czas=900
    if [[ " $* " == *" PACKAGE_SET=full "* ]]; then drzewo=starsze-pelne; czas=3600; fi
    inst konf MIRROR_URL="https://10.0.2.2:8443/${drzewo}" ENABLE_SNAPSHOTS=yes "$@"
    inst start; inst czekaj "${czas}"
    inst zimny "${dysk}"; inst sprawdz || die "starszy system ma błędy"
    vm ssh sync; vm stop
    cp --reflink=auto "${VM_DIR}/${dysk}.qcow2" "${VM_DIR}/${dysk}-wzor.qcow2"
    cp "${VM_DIR}/${dysk}.vars.fd" "${VM_DIR}/${dysk}-wzor.vars.fd"; cp "${VM_DIR}/konf.txt" "${VM_DIR}/${dysk}-wzor.txt"
}

# od_nowa <dysk> — dysk ze wzoru, zimny start
od_nowa() {
    vm stop >/dev/null
    cp --reflink=auto "${VM_DIR}/$1-wzor.qcow2" "${VM_DIR}/$1.qcow2"
    cp "${VM_DIR}/$1-wzor.vars.fd" "${VM_DIR}/$1.vars.fd"; cp "${VM_DIR}/$1-wzor.txt" "${VM_DIR}/konf.txt"
    zimny "$1"
    # Skrypty z tego drzewa, nie z dnia, w którym powstał wzór
    tar -C "${HERE}/../../data/system" -cf - . | vm ssh 'd=$(mktemp -d) && tar -C "$d" -xf - &&
        install -m 755 "$d/slackpkg-snapshot" /usr/local/sbin/ && install -m 755 "$d/43_slackpkg-snapshot" /etc/grub.d/ &&
        install -m 755 "$d/grub-install-slackware.sh" /boot/grub/ && install -m 755 "$d/keep-settings.sh" /etc/geninitrd.d/pre-install/10-slackware-installer.sh &&
        mkdir -p /etc/geninitrd.d/post-install && install -m 755 "$d/grub-menu.sh" /etc/geninitrd.d/post-install/15-grub-menu.sh && rm -r "$d" && sync'
}

# zimny <dysk> — start domyślnego wpisu
zimny() { vm stop >/dev/null; vm disk "$1" >/dev/null; _haslo; _czekaj_ssh "zimny start"; }
_haslo() { if szyfrowany; then inst otworz; fi; }
_czekaj_ssh() {
    local i
    for i in $(seq 1 60); do if vm ssh true 2>/dev/null; then return 0; fi; sleep 1; done
    vm shot "${VM_DIR}/nie-wstal.png"; die "$1: system nie wstał (zrzut: nie-wstal.png)"
}

# z_migawki <dysk> [zrzut.png] — zimny start i klawiszami: ostatni wpis menu, pierwszy z podmenu
z_migawki() {
    vm stop >/dev/null; vm disk "$1" >/dev/null; _haslo
    local i
    for i in $(seq 1 100); do
        if grep -aF 'Snapshots of the system' "${VM_DIR}/serial.log" >/dev/null; then break; fi
        [[ ${i} -lt 100 ]] || { vm shot "${VM_DIR}/menu.png"; die "w menu nie ma migawek (zrzut: menu.png)"; }
        sleep 0.2
    done
    vm qmp key end; sleep 1
    if [[ -n "${2:-}" ]]; then vm shot "${2%.png}-1.png" >/dev/null; fi
    vm qmp key ret; sleep 1
    if [[ -n "${2:-}" ]]; then vm shot "${2%.png}-2.png" >/dev/null; fi
    vm qmp key ret
    _czekaj_ssh "start z migawki"
}

# Suma każdego pliku systemu: to, co ma wrócić po cofnięciu
SPIS='cd / && find bin boot etc lib lib64 opt root sbin srv usr var -xdev \( -type f -exec md5sum {} + -o -type l -printf "%l  %p\n" \) | sort -k2'
# Zmienia się samo przy każdym starcie albo ma się różnić: menu i moduły GRUB-a oraz
# listy slackpkg, bo te są pobierane przed migawką
# 99-proba: zgoda na sudo, którą kompozytory.sh zakłada na czas próby, więc jest w migawce
ZMIENNE='etc/sudoers\.d/99-proba|boot/grub/(grub\.cfg|x86_64-efi/)|etc/(mtab|adjtime|resolv\.conf|random-seed|ld\.so\.cache|NetworkManager/)|var/(lib/(NetworkManager|dhcpcd|seedrng|slackpkg|slackpkg-snapshot|logrotate|elogind|sddm)|cache|tmp|spool)/|root/(\.|akt\.log|w-sesji\.sh)'

# Pliki, które baza pakietów wymienia, a których nie ma na dysku
BRAKI='cd / && sed -s "1,/^FILE LIST:/d" var/lib/pkgtools/packages/* | grep -vE "^(\./|install/)|\.new$|/$" | LC_ALL=C sort -u | while IFS= read -r f; do [ -e "$f" ] || [ -L "$f" ] || echo "$f"; done'

# przygotuj — nowsze drzewo jako serwer slackpkg i spis plików
przygotuj() {
    vm ssh 'sed -i -E "s#/starsze(-pelne)?/#/dobre/#" /etc/slackpkg/mirrors; update-ca-certificates >/dev/null 2>&1; grep ^http /etc/slackpkg/mirrors; sync'
    vm ssh "${SPIS}" > "${VM_DIR}/spis-przed.txt"
    vm ssh "${BRAKI}" > "${VM_DIR}/braki-przed.txt"
    vm ssh 'uname -r' > "${VM_DIR}/jadro-przed.txt"
}
aktualizuj() { vm ssh 'slackpkg-snapshot --yes' | grep -vE '^(dracut|Skipping|[[:space:]]*$)' | tail -n "${1:-25}"; }

# cofnij — trwałe cofnięcie z tego, co działa; bez nazwy, więc polecenie samo wie dokąd
# shellcheck disable=SC2120,SC2119  # nazwę podaje się tylko ręcznie
cofnij() { vm ssh "slackpkg-snapshot --yes rollback $*" | tail -8; }

# kontrola — po cofnięciu i zimnym starcie: każdy plik jak przed aktualizacją, baza zgodna z dyskiem
kontrola() {
    ok "root na @" "/@" "$(vm ssh 'findmnt -nro FSROOT /')"
    ok "jądro sprzed aktualizacji" "$(cat "${VM_DIR}/jadro-przed.txt")" "$(vm ssh 'uname -r')"
    vm ssh "${SPIS}" > "${VM_DIR}/spis-po.txt"
    ok "pliki różne niż przed aktualizacją" "" "$(diff "${VM_DIR}/spis-przed.txt" "${VM_DIR}/spis-po.txt" | sed -n 's/^[<>] [^ ]*  //p' | sort -u | grep -vE "^(${ZMIENNE})" | paste -sd' ' -)"
    # Baza zgodna z dyskiem: brakuje tylko tego, czego brakowało przed aktualizacją (pliki,
    # które skrypty pakietów same przenoszą). /dev jest w pamięci: vcs8 zależy od użytych konsol
    vm ssh "${BRAKI}" > "${VM_DIR}/braki-po.txt"
    [[ -s "${VM_DIR}/braki-przed.txt" ]] || die "brak pomiaru sprzed aktualizacji"
    ok "pliki z bazy pakietów, których nie ma na dysku, a były" "" "$(LC_ALL=C comm -13 "${VM_DIR}/braki-przed.txt" "${VM_DIR}/braki-po.txt" | grep -v '^dev/' | head -5 | paste -sd' ' -)"
    ok "jądro w bazie" "kernel-generic-$(cat "${VM_DIR}/jadro-przed.txt")-x86_64-1" "$(vm ssh 'ls /var/lib/pkgtools/packages | grep ^kernel-generic')"
}

calosc() {
    local dysk="$1" zrzut="${2:-${VM_DIR}/menu}"
    od_nowa "${dysk}"; przygotuj
    # Zalogowana i bezczynna: Plasma usypia komputer po 15 minutach, a to trwa dłużej
    plasma przed-aktualizacja
    echo "== Aktualizacja ($(date +%T))"; aktualizuj
    echo "koniec: $(date +%T)"
    vm ssh 'ls /var/lib/pkgtools/packages | grep -cE "."; slackpkg-snapshot list'
    echo "== Zimny start po aktualizacji"; zimny "${dysk}"
    ok "nowe jądro działa i jest jedyne" "$(vm ssh 'cd /boot; ls vmlinuz-[0-9]* | sed s/vmlinuz-//')" "$(vm ssh 'uname -r')"
    [[ "$(vm ssh 'uname -r')" != "$(cat "${VM_DIR}/jadro-przed.txt")" ]] || die "jądro się nie zmieniło"
    inst sprawdz | grep -E 'ŹLE|WSZYSTKO|BŁĘDY'
    plasma po-aktualizacji
    echo "== Start z migawki"; z_migawki "${dysk}" "${zrzut}"
    ok "root to migawka" "/@snapshots" "$(vm ssh 'findmnt -nro FSROOT / | cut -d/ -f1-2')"
    ok "stare jądro" "$(cat "${VM_DIR}/jadro-przed.txt")" "$(vm ssh 'uname -r')"
    ok "root do zapisu, reszta zamontowana" "rw /home /var/log /.snapshots /boot/efi" "$(vm ssh 'findmnt -nro OPTIONS / | cut -d, -f1; for m in /home /var/log /.snapshots /boot/efi; do findmnt -nro TARGET $m; done' | paste -sd' ' -)"
    ok "jan nie zajrzy do migawek" "nie" "$(vm ssh 'su jan -c "ls /.snapshots" >/dev/null 2>&1 && echo tak || echo nie')"
    ok "aktualizacja z migawki: odmowa" "1" "$(vm ssh 'slackpkg-snapshot --yes >/dev/null 2>&1; echo $?')"
    plasma z-migawki
    echo "== Cofnięcie"; cofnij
    echo "== Zimny start po cofnięciu"; zimny "${dysk}"; kontrola
    plasma po-cofnieciu
    # Na pełnym zestawie to kolejne pół godziny, a sprawdza to samo
    if pelny; then return 0; fi
    echo "== I jeszcze raz do przodu"; aktualizuj 12; zimny "${dysk}"
    [[ "$(vm ssh 'uname -r')" != "$(cat "${VM_DIR}/jadro-przed.txt")" ]] || die "druga aktualizacja nie zmieniła jądra"
    vm ssh 'slackpkg-snapshot list'
}

awaria() {
    od_nowa "$1"; przygotuj
    vm ssh 'nohup sh -c "slackpkg-snapshot --yes; echo KOD" > /root/akt.log 2>&1 < /dev/null &'
    local stare; stare=$(cat "${VM_DIR}/jadro-przed.txt")
    # Liczy się odpowiedź, nie kod: aktualizacja openssh na chwilę zrywa połączenia
    local koniec=$(( SECONDS + 900 ))
    while [[ ${SECONDS} -lt ${koniec} ]]; do
        if [[ "$(vm ssh "[ -e /boot/vmlinuz-${stare} ] || echo znikło" 2>/dev/null)" == znikło ]]; then break; fi
        if [[ "$(vm ssh 'tail -1 /root/akt.log' 2>/dev/null)" == KOD ]]; then
            vm ssh 'tail -15 /root/akt.log'; die "aktualizacja skończyła się przed awarią (wyżej koniec dziennika)"
        fi
        sleep 0.2
    done
    [[ "$(vm ssh "[ -e /boot/vmlinuz-${stare} ] || echo znikło")" == znikło ]] || die "stare jądro nadal jest, próba niczego by nie dowiodła"
    vm ssh 'sync -f /; echo "w połowie: $(ls /var/lib/pkgtools/packages | grep upgraded | paste -sd" " -)"; ls /boot | paste -sd" " -'
    vm odetnij
    echo "== Start z migawki"; z_migawki "$1"
    ok "stare jądro" "${stare}" "$(vm ssh 'uname -r')"
    cofnij; zimny "$1"; kontrola
}

# _w_terminalu — aktualizacja na terminalu przez SSH; wraca, gdy wymieniła 10 pakietów
_w_terminalu() {
    od_nowa "$1"; przygotuj
    rm -f "${VM_DIR}/klawisze"; mkfifo "${VM_DIR}/klawisze"
    vm ssh -tt 'slackpkg-snapshot --yes; echo "KOD $?"' < "${VM_DIR}/klawisze" > "${VM_DIR}/terminal.log" 2>&1 &
    KLIENT=$!
    exec 7> "${VM_DIR}/klawisze"
    for _ in $(seq 1 600); do
        if [[ "$(grep -ac 'Upgrading ' "${VM_DIR}/terminal.log")" -ge 10 ]]; then return 0; fi
        sleep 0.3
    done
    die "nic się nie aktualizuje (terminal.log)"
}

przerwanie() {
    _w_terminalu "$1"
    printf '\003' >&7
    for _ in $(seq 1 60); do if grep -a '^KOD' "${VM_DIR}/terminal.log" >/dev/null; then break; fi; sleep 1; done
    exec 7>&-; wait "${KLIENT}" || true
    ok "Ctrl+C: kod" "KOD 1" "$(grep -a '^KOD' "${VM_DIR}/terminal.log" | tr -d '\r')"
    ok "…i droga powrotu" "THE UPGRADE WAS CUT OFF" "$(grep -aoE 'THE UPGRADE WAS CUT OFF' "${VM_DIR}/terminal.log" | head -1)"
    ok "ponowienie odmawia" "1" "$(vm ssh 'slackpkg-snapshot --yes >/dev/null 2>&1; echo $?')"
    cofnij; zimny "$1"; kontrola
}

rozlaczenie() {
    _w_terminalu "$1"
    # Klient ginie bez pożegnania; tamten koniec dostaje zamknięty terminal
    pkill -KILL -P "${KLIENT}" || true; kill -KILL "${KLIENT}" 2>/dev/null || true; exec 7>&-
    for _ in $(seq 1 300); do
        if vm ssh '[ ! -e /var/lib/slackpkg-snapshot/unfinished ] && ! pidof -x slackpkg-snapshot >/dev/null' 2>/dev/null; then break; fi
        sleep 2
    done
    ok "aktualizacja dobiegła końca bez terminala" "nie ma znacznika" "$(vm ssh 'test -e /var/lib/slackpkg-snapshot/unfinished || echo nie ma znacznika')"
    zimny "$1"
    [[ "$(vm ssh 'uname -r')" != "$(cat "${VM_DIR}/jadro-przed.txt")" ]] || die "jądro się nie zmieniło"
    ok "nic nie zostało do zrobienia" "There is nothing to upgrade." "$(vm ssh 'slackpkg-snapshot --yes' | tail -1)"
}

initrd() {
    od_nowa "$1"; przygotuj; aktualizuj 5
    vm ssh 'f=$(readlink -f /boot/initrd-generic.img); head -c 3000000 "$f" > /tmp/i && cat /tmp/i > "$f"; ls -l "$f"; sync'
    vm stop >/dev/null; vm disk "$1" >/dev/null; _haslo
    # Dłużej, niż wstaje zdrowy system na obciążonej maszynie (dotąd do 30 s)
    local koniec=$(( SECONDS + 75 ))
    while [[ ${SECONDS} -lt ${koniec} ]]; do
        if vm ssh true 2>/dev/null; then die "system wstał mimo uszkodzonego initrd"; fi
        sleep 1
    done
    vm shot "${VM_DIR}/zepsuty-initrd.png" >/dev/null; echo "  OK   z uszkodzonym initrd system nie wstaje (zepsuty-initrd.png)"
    z_migawki "$1"; ok "stare jądro" "$(cat "${VM_DIR}/jadro-przed.txt")" "$(vm ssh 'uname -r')"
    # Bez nazwy: polecenie bierze migawkę, z której działa system
    cofnij; zimny "$1"; kontrola
}

zwykla() {
    vm stan >/dev/null || zimny "$1"
    przygotuj
    local wy
    for co in update install-new upgrade-all "upgrade-all"; do
        echo "== slackpkg ${co} ($(date +%T))"
        wy=$(vm ssh "slackpkg -batch=on -default_answer=y ${co} > /root/slackpkg-${co}.log 2>&1 < /dev/null; echo kod \$?; tail -3 /root/slackpkg-${co}.log" | tail -4)
        echo "${wy}"
        # 50: wymienił sam siebie i prosi o powtórzenie, jak w README
        if [[ "${co}" == upgrade-all && "${wy}" != *"kod 50"* ]]; then break; fi
    done
    ok "nic nie zostało do zrobienia" "20" "$(vm ssh 'slackpkg -batch=on -default_answer=n upgrade-all > /dev/null 2>&1 < /dev/null; echo $?')"
    vm ssh sync; zimny "$1"
    [[ "$(vm ssh 'uname -r')" != "$(cat "${VM_DIR}/jadro-przed.txt")" ]] || die "jądro się nie zmieniło"
    echo "jądro: $(cat "${VM_DIR}/jadro-przed.txt") -> $(vm ssh 'uname -r')"
    inst sprawdz | grep -E 'ŹLE|WSZYSTKO|BŁĘDY'
    echo "ZWYKŁA AKTUALIZACJA OK"
}

zapas() {
    od_nowa "$1"
    vm ssh 'cd /boot/efi/EFI && cmp Slackware/grubx64.efi BOOT/BOOTX64.EFI && head -c 100000 BOOT/BOOTX64.EFI > Slackware/grubx64.efi && mv /boot/grub/x86_64-efi /boot/grub/schowane && sync'
    # Menu zapisane już przy uszkodzonym GRUB-ie, naszym hakiem; znacznik w wierszu jądra powie, z którego wstał
    vm ssh 'echo "GRUB_CMDLINE_LINUX_DEFAULT=\"\$GRUB_CMDLINE_LINUX_DEFAULT proba.zapas=1\"" >> /etc/default/grub'; _trzymaj
    vm ssh 'geninitrd > /root/geninitrd.log 2>&1; grep -E "WARNING|ERROR" /root/geninitrd.log; sync' || true
    ok "menu przy uszkodzonym GRUB-ie przepisane w miejscu" "nie, nowy plik" "$(_przepisane)"
    zimny "$1"
    ok "uszkodzony program GRUB-a, brak modułów: startuje kopia" "100000" "$(vm ssh 'stat -c %s /boot/efi/EFI/Slackware/grubx64.efi')"
    ok "…z menu zapisanego po uszkodzeniu" "proba.zapas=1" "$(vm ssh 'grep -o "proba.zapas=1" /proc/cmdline')"
    local kopia; kopia=$(vm ssh 'sha256sum < /boot/efi/EFI/BOOT/BOOTX64.EFI')
    vm ssh '/boot/grub/grub-install-slackware.sh >/dev/null 2>&1; echo "naprawa: kod $?"; sync'
    zimny "$1"
    ok "po naprawie startuje znowu zwykły program" "Slackware" "$(vm ssh 'efibootmgr | grep "^Boot$(efibootmgr | sed -n "s/^BootCurrent: //p")" | cut -f1 | sed "s/^[^ ]* //"')"
    ok "…a kopia się nie zmieniła" "${kopia}" "$(vm ssh 'sha256sum < /boot/efi/EFI/BOOT/BOOTX64.EFI')"
    ok "zapis o programie zgadza się z plikiem" "tak" "$(vm ssh '[ "$(cut -d" " -f1 /boot/grub/x86_64-efi/slackware-loader)" = "$(sha256sum < /boot/efi/EFI/Slackware/grubx64.efi | cut -d" " -f1)" ] && echo tak')"
}

# Drugie dowiązanie do pliku z menu: kto pisze w miejscu, zmienia także je. _trzymaj, potem _przepisane
_trzymaj() { vm ssh 'cd /boot/grub && ln -f grub.cfg trzymany && md5sum < trzymany > /run/suma && sync'; }
_przepisane() { vm ssh 'cd /boot/grub; if [ "$(md5sum < trzymany)" = "$(cat /run/suma)" ]; then echo -n nie; else echo -n tak; fi; [ grub.cfg -ef trzymany ] && echo ", ten sam plik" || echo ", nowy plik"'; }
menu() {
    od_nowa "$1"; przygotuj
    local stare nowe; stare=$(cat "${VM_DIR}/jadro-przed.txt")
    # Wpisy systemu i migawek: "etykieta jądro", jądro z nazwy pliku albo z dowiązania w tym samym katalogu
    local wpisy='awk "/^submenu .Snapshots/ { m = 1 } \$1 == \"linux\" { print (m ? \"migawka\" : \"system\"), \$2 }" /boot/grub/grub.cfg | sed "s#/@/boot/vmlinuz-generic#$(readlink /boot/vmlinuz-generic)#; s#/.*/##; s/vmlinuz-//" | sort -u | paste -sd" " -'
    vm ssh 'slackpkg-snapshot create | tail -1'
    ok "menu przed wymianą" "migawka ${stare} system ${stare}" "$(vm ssh "${wpisy}")"
    _trzymaj
    vm ssh 'slackpkg update > /dev/null 2>&1; slackpkg -batch=on -default_answer=y upgrade kernel-generic 2>&1 | grep -iE "upgraded|GRUB menu"'
    nowe=$(vm ssh 'readlink /boot/vmlinuz-generic | sed s/vmlinuz-//'); [[ "${nowe}" != "${stare}" ]] || die "jądro się nie zmieniło"
    ok "nowe jądro w systemie, stare w migawce" "migawka ${stare} system ${nowe}" "$(vm ssh "${wpisy}")"
    ok "menu przepisane w miejscu" "nie, nowy plik" "$(_przepisane)"
    ok "bez resztek, czyta tylko root" "600 root /boot/grub/grub.cfg" "$(vm ssh 'stat -c "%a %U %n" /boot/grub/grub.cfg* | paste -sd" " -')"
    ok "update-grub nie rusza samo" "false" "$(vm ssh 'sed -n s/^AUTO_UPDATE_GRUB=//p /etc/default/geninitrd')"
    vm ssh sync; zimny "$1"; ok "wstaje nowe jądro" "${nowe}" "$(vm ssh 'uname -r')"

    echo "== Zapis się nie udaje"
    vm ssh 'printf "#!/bin/sh\nexit 1\n" > /etc/grub.d/99_zepsuj; chmod 755 /etc/grub.d/99_zepsuj; md5sum < /boot/grub/grub.cfg > /run/menu'; _trzymaj
    ok "geninitrd o tym mówi" "the old one stays" "$(vm ssh 'geninitrd 2>&1' | grep -oE 'the old one stays')"
    ok "stare menu co do bajtu, bez resztek" "tak /boot/grub/grub.cfg" "$(vm ssh '[ "$(md5sum < /boot/grub/grub.cfg)" = "$(cat /run/menu)" ] && echo tak; ls /boot/grub/grub.cfg*' | paste -sd' ' -)"
    ok "a initrd jest nowy" "tak" "$(vm ssh '[ /boot/initrd-generic.img -nt /run/menu ] && echo tak')"
    vm ssh 'rm /etc/grub.d/99_zepsuj; sync'; zimny "$1"; ok "komputer z niego wstaje" "${nowe}" "$(vm ssh 'uname -r')"

    echo "== Próba kontrolna: bez haka, jak w samym Slackware"
    vm ssh 'chmod 644 /etc/geninitrd.d/post-install/15-grub-menu.sh; sed -i "s/^AUTO_UPDATE_GRUB=.*/AUTO_UPDATE_GRUB=true/" /etc/default/geninitrd; echo "# inne" >> /boot/grub/grub.cfg'; _trzymaj
    vm ssh 'geninitrd > /dev/null 2>&1' || true
    ok "update-grub przepisuje w miejscu, więc ta próba potrafi to wykryć" "tak, ten sam plik" "$(_przepisane)"
    echo "MENU OK"
}

bez_wpisu() {
    od_nowa "$1"
    local skad='efibootmgr -v | grep "^Boot$(efibootmgr | sed -n "s/^BootCurrent: //p")" | grep -ci "EFI.Slackware.grubx64"'
    # Zapas różni się od programu jednym bajtem na końcu, jak po wymianie pakietu
    local usun='for n in $(efibootmgr | sed -n "s/^Boot\([0-9A-F]*\)\* Slackware.*/\1/p"); do efibootmgr -q -b $n -B; done; printf x >> /boot/efi/EFI/BOOT/BOOTX64.EFI; sync'
    local stan='cd /boot/efi/EFI; cmp -s Slackware/grubx64.efi BOOT/BOOTX64.EFI && echo -n nowy; cmp -s BOOT/BOOTX64.EFI BOOT/BOOTX64.EFI.old || echo -n ", poprzedni obok"; [ -s BOOT/BOOTX64.EFI.old ] || echo -n " BRAK"'
    vm ssh "${usun}"; zimny "$1"
    ok "bez wpisu maszyna startuje z EFI/BOOT" "0" "$(vm ssh "${skad}" || true)"
    # Bez efivarfs: tak wygląda firmware, które nie przyjmuje zmian
    vm ssh 'umount /sys/firmware/efi/efivars; /boot/grub/grub-install-slackware.sh > /root/hak.log 2>&1; echo "wymiana bez dostępu do wpisów: kod $?"; tail -3 /root/hak.log; mount -t efivarfs efivarfs /sys/firmware/efi/efivars; sync'
    ok "firmware bez wpisów: nowy program jest tam, skąd startuje" "nowy, poprzedni obok" "$(vm ssh "${stan}")"
    zimny "$1"
    ok "…i maszyna z niego wstaje" "0" "$(vm ssh "${skad}" || true)"
    vm ssh 'rm /boot/efi/EFI/BOOT/BOOTX64.EFI.old; printf x >> /boot/efi/EFI/BOOT/BOOTX64.EFI; /boot/grub/grub-install-slackware.sh > /root/hak.log 2>&1; echo "wymiana, gdy wpis znikł: kod $?"; sync'
    ok "firmware, które wpis zgubiło: tak samo" "nowy, poprzedni obok" "$(vm ssh "${stan}")"
    zimny "$1"
    ok "…a wpis powstał na nowo i działa" "1" "$(vm ssh "${skad}")"
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    stary|od_nowa|zimny|z_migawki|przygotuj|aktualizuj|cofnij|kontrola|plasma|calosc|awaria|przerwanie|rozlaczenie|initrd|zwykla|zapas|menu|bez_wpisu) "${cmd}" "$@" ;;
    *) sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
