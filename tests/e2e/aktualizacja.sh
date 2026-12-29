#!/usr/bin/env bash
# tests/e2e/aktualizacja.sh — aktualizacja i cofanie na prawdziwym systemie, po zimnym starcie
#
# Przedtem: vm.sh setup, vm.sh starsze i nowsze drzewo (vm.sh drzewo).
#   aktualizacja.sh stary <dysk> [ZMIENNA=w...]   instalacja ze starszego drzewa, zimny start i kontrola
#   aktualizacja.sh calosc <dysk>     aktualizacja, zimny start, start z migawki, cofnięcie, zimny start, kontrola
#   aktualizacja.sh awaria <dysk>     odcięcie zasilania, gdy znikło stare jądro; start z migawki i cofnięcie
#   aktualizacja.sh initrd <dysk>     zepsuty most: uszkodzony initrd nowego jądra, ratunek z menu
#   aktualizacja.sh zapas <dysk>      zepsuty program GRUB-a i brak jego modułów: startuje kopia zapasowa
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
szyfrowany() { grep -q '^LUKS_ENABLED=yes' "${VM_DIR}/konf.txt" 2>/dev/null; }

stary() {
    local dysk="$1"; shift
    inst live "${dysk}"; inst czysc || true
    inst konf MIRROR_URL=https://10.0.2.2:8443/starsze ENABLE_SNAPSHOTS=yes "$@"
    inst start; inst czekaj 900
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
ZMIENNE='boot/grub/(grub\.cfg|x86_64-efi/)|etc/(mtab|adjtime|resolv\.conf|random-seed|ld\.so\.cache|NetworkManager/)|var/(lib/(NetworkManager|dhcpcd|seedrng|slackpkg|slackpkg-snapshot|logrotate|elogind)|cache|tmp|spool)/|root/(\.|akt\.log)'

# Pliki, które baza pakietów wymienia, a których nie ma na dysku
BRAKI='cd / && sed -s "1,/^FILE LIST:/d" var/lib/pkgtools/packages/* | grep -vE "^(\./|install/)|\.new$|/$" | LC_ALL=C sort -u | while IFS= read -r f; do [ -e "$f" ] || [ -L "$f" ] || echo "$f"; done'

# przygotuj — nowsze drzewo jako serwer slackpkg i spis plików
przygotuj() {
    vm ssh 'sed -i "s#/starsze/#/dobre/#" /etc/slackpkg/mirrors; update-ca-certificates >/dev/null 2>&1; grep ^http /etc/slackpkg/mirrors; sync'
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
    # które skrypty pakietów same przenoszą)
    vm ssh "${BRAKI}" > "${VM_DIR}/braki-po.txt"
    [[ -s "${VM_DIR}/braki-przed.txt" ]] || die "brak pomiaru sprzed aktualizacji"
    ok "pliki z bazy pakietów, których nie ma na dysku, a były" "" "$(comm -13 "${VM_DIR}/braki-przed.txt" "${VM_DIR}/braki-po.txt" | head -5 | paste -sd' ' -)"
    ok "jądro w bazie" "kernel-generic-$(cat "${VM_DIR}/jadro-przed.txt")-x86_64-1" "$(vm ssh 'ls /var/lib/pkgtools/packages | grep ^kernel-generic')"
}

calosc() {
    local dysk="$1" zrzut="${2:-${VM_DIR}/menu}"
    od_nowa "${dysk}"; przygotuj
    echo "== Aktualizacja"; aktualizuj
    vm ssh 'ls /var/lib/pkgtools/packages | grep -cE "."; slackpkg-snapshot list'
    echo "== Zimny start po aktualizacji"; zimny "${dysk}"
    ok "nowe jądro działa i jest jedyne" "$(vm ssh 'cd /boot; ls vmlinuz-[0-9]* | sed s/vmlinuz-//')" "$(vm ssh 'uname -r')"
    [[ "$(vm ssh 'uname -r')" != "$(cat "${VM_DIR}/jadro-przed.txt")" ]] || die "jądro się nie zmieniło"
    inst sprawdz | grep -E 'ŹLE|WSZYSTKO|BŁĘDY'
    echo "== Start z migawki"; z_migawki "${dysk}" "${zrzut}"
    ok "root to migawka" "/@snapshots" "$(vm ssh 'findmnt -nro FSROOT / | cut -d/ -f1-2')"
    ok "stare jądro" "$(cat "${VM_DIR}/jadro-przed.txt")" "$(vm ssh 'uname -r')"
    ok "root do zapisu, reszta zamontowana" "rw /home /var/log /.snapshots /boot/efi" "$(vm ssh 'findmnt -nro OPTIONS / | cut -d, -f1; for m in /home /var/log /.snapshots /boot/efi; do findmnt -nro TARGET $m; done' | paste -sd' ' -)"
    ok "jan nie zajrzy do migawek" "nie" "$(vm ssh 'su jan -c "ls /.snapshots" >/dev/null 2>&1 && echo tak || echo nie')"
    ok "aktualizacja z migawki: odmowa" "1" "$(vm ssh 'slackpkg-snapshot --yes >/dev/null 2>&1; echo $?')"
    echo "== Cofnięcie"; cofnij
    echo "== Zimny start po cofnięciu"; zimny "${dysk}"; kontrola
    echo "== I jeszcze raz do przodu"; aktualizuj 12; zimny "${dysk}"
    [[ "$(vm ssh 'uname -r')" != "$(cat "${VM_DIR}/jadro-przed.txt")" ]] || die "druga aktualizacja nie zmieniła jądra"
    vm ssh 'slackpkg-snapshot list'
}

awaria() {
    od_nowa "$1"; przygotuj
    vm ssh 'nohup slackpkg-snapshot --yes > /root/akt.log 2>&1 < /dev/null &'
    local stare; stare=$(cat "${VM_DIR}/jadro-przed.txt")
    # Liczy się odpowiedź, nie kod: aktualizacja openssh na chwilę zrywa połączenia
    for _ in $(seq 1 900); do
        if [[ "$(vm ssh "[ -e /boot/vmlinuz-${stare} ] || echo znikło" 2>/dev/null)" == znikło ]]; then break; fi
        ! vm ssh 'pgrep -f "[s]lackpkg-snapshot --yes" >/dev/null || echo koniec' 2>/dev/null | grep koniec >/dev/null || die "aktualizacja skończyła się przed awarią"
        sleep 0.2
    done
    vm ssh 'sync -f /; echo "w połowie: $(ls /var/lib/pkgtools/packages | grep upgraded | paste -sd" " -)"; ls /boot | paste -sd" " -'
    vm odetnij
    echo "== Start z migawki"; z_migawki "$1"
    ok "stare jądro" "${stare}" "$(vm ssh 'uname -r')"
    cofnij; zimny "$1"; kontrola
}

initrd() {
    od_nowa "$1"; przygotuj; aktualizuj 5
    vm ssh 'f=$(readlink -f /boot/initrd-generic.img); head -c 3000000 "$f" > /tmp/i && cat /tmp/i > "$f"; ls -l "$f"; sync'
    vm stop >/dev/null; vm disk "$1" >/dev/null; _haslo; sleep 20
    if vm ssh true 2>/dev/null; then die "system wstał mimo uszkodzonego initrd"; fi
    vm shot "${VM_DIR}/zepsuty-initrd.png" >/dev/null; echo "  OK   z uszkodzonym initrd system nie wstaje (zepsuty-initrd.png)"
    z_migawki "$1"; ok "stare jądro" "$(cat "${VM_DIR}/jadro-przed.txt")" "$(vm ssh 'uname -r')"
    # Bez nazwy: polecenie bierze migawkę, z której działa system
    cofnij; zimny "$1"; kontrola
}

zapas() {
    od_nowa "$1"
    vm ssh 'cd /boot/efi/EFI && cmp Slackware/grubx64.efi BOOT/BOOTX64.EFI && head -c 100000 BOOT/BOOTX64.EFI > Slackware/grubx64.efi && mv /boot/grub/x86_64-efi /boot/grub/schowane && sync'
    zimny "$1"
    ok "uszkodzony program GRUB-a, brak modułów: startuje kopia" "100000" "$(vm ssh 'stat -c %s /boot/efi/EFI/Slackware/grubx64.efi')"
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    stary|od_nowa|zimny|z_migawki|przygotuj|aktualizuj|cofnij|kontrola|calosc|awaria|initrd|zapas) "${cmd}" "$@" ;;
    *) sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
