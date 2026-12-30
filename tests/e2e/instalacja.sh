#!/usr/bin/env bash
# tests/e2e/instalacja.sh — prawdziwa instalacja w maszynie i zimny start
#
# Przedtem: vm.sh setup && vm.sh drzewo. Kroki można puszczać osobno:
#   instalacja.sh live <dysk>          live ISO, klucz SSH, instalator w maszynie
#   instalacja.sh czysc                odmontuj cel i wymaż dysk maszyny
#   instalacja.sh konf [ZMIENNA=w...]  konfiguracja do /root/k.conf (konf.sh)
#   instalacja.sh start [argumenty]    install.sh w tle, domyślnie --install
#   instalacja.sh czekaj [sekundy]     do końca instalacji; kod 0 tylko przy "KOD 0"
#   instalacja.sh w_gosciu tajemnice   gdzie po instalacji zostało hasło i klucz LUKS
#   instalacja.sh zimny <dysk>         klucz SSH do systemu, wyłączenie, start z dysku
#   instalacja.sh sprawdz              po-starcie.sh w zainstalowanym systemie
#   instalacja.sh logowanie            root i użytkownik na konsoli, klawiaturą
#   instalacja.sh przebuduj <dysk>     geninitrd w gotowym systemie (jak po aktualizacji jądra) i zimny start
#   instalacja.sh kdf <dysk> <opcje cryptsetup luksConvertKey>   inne parametry hasła i zimny start
#   instalacja.sh pomylka <dysk>       złe hasło w GRUB-ie, potem dobre
#   instalacja.sh calosc <dysk> [ZMIENNA=w...]   wszystko po kolei na czystym dysku
#   instalacja.sh awaria <dysk> [ile]  start instalacji i odcięcie zasilania po tylu pakietach
#   instalacja.sh wznow <dysk>         live ISO od nowa i --resume; dysk nie może być formatowany
#   instalacja.sh most <dysk>          podmieniony pakiet i lista: instalacja ma stanąć
#
# Instalator działa bez obsługi, więc każdy błąd kończy go zamiast pytać.
# Pełny zestaw z Plasmą: PACKAGE_SET=full i w środowisku VM_GPU=3d, dalej pulpit.sh.
# Szyfrowanie: konf LUKS_ENABLED=yes LUKS_VARIANT=luks1 LUKS_ALLOW_DISCARDS=yes.
# Hasło w GRUB-ie wpisują klawisze maszyny, a moment pytania widać na konsoli
# szeregowej. Zawiera znaki, które na różnych układach leżą gdzie indziej.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
vm() { bash "${HERE}/vm.sh" "$@"; }
die() { echo "instalacja.sh: $*" >&2; exit 1; }
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
HASLO_LUKS="yZ1 @#[;'/~haslo"      # istnieje tylko w maszynie testowej

# w_gosciu <polecenie w-gosciu.sh> [argumenty bez spacji]
w_gosciu() { vm ssh "bash /root/slackware/tests/e2e/w-gosciu.sh $*"; }
szyfrowany() { grep -q '^LUKS_ENABLED=yes' "${VM_DIR}/konf.txt" 2>/dev/null; }
pelny()      { grep -q '^PACKAGE_SET=full' "${VM_DIR}/konf.txt" 2>/dev/null; }

czekaj_na_ssh() {
    local i
    for i in $(seq 1 "$1"); do
        if vm ssh true 2>/dev/null; then echo "SSH po ${i} próbach"; return 0; fi
        sleep 2
    done
    return 1
}

czysc() { vm ssh 'umount -R /mnt/slackware 2>/dev/null; if [ -b /dev/mapper/cryptroot ]; then cryptsetup close cryptroot; fi; for d in /dev/sda?* /dev/sda; do [ -b $d ] && wipefs -qa $d; done; rm -rf /tmp/slackware-installer* /root/wynik.log' 2>/dev/null; }

live()  { vm live "$1"; vm wpusc; vm wgraj; printf '%s' "${HASLO_LUKS}" | vm ssh 'umask 077; cat > /root/.haslo'; }
# shellcheck disable=SC2120  # argumenty podaje wołający z wiersza poleceń
konf()  {
    bash "${HERE}/konf.sh" "$@" | vm ssh 'umask 077; cat > /root/k.conf'
    # Czego oczekiwać po starcie; bez haseł i hashy
    printf '%s\n' "$@" | grep -E '^(LUKS_|SWAP_TYPE|HIBERNATION|PACKAGE_SET|FILESYSTEM)' > "${VM_DIR}/konf.txt" || true
}

start() {
    [[ $# -gt 0 ]] || set -- --install --config /root/k.conf
    w_gosciu "uruchom ${HASLO_PLIK:-/root/.haslo} $*" "> /dev/null 2>&1 < /dev/null &"
}

# otworz [hasło] — czekaj na pytanie GRUB-a i wpisz hasło klawiszami maszyny
otworz() {
    local log="${VM_DIR}/serial.log" i t0 t1 od wynik='Slot [^ ]* opened|Invalid passphrase|out of memory|error: [^\r]*'
    for i in $(seq 1 120); do
        if tail -c 300 "${log}" 2>/dev/null | grep -a 'Enter passphrase' >/dev/null; then break; fi
        [[ ${i} -lt 120 ]] || { vm shot "${VM_DIR}/grub.png"; die "GRUB nie zapytał o hasło (zrzut: grub.png)"; }
        sleep 0.5
    done
    # QEMU kolejkuje klawisze: przerwa, żeby zmierzyć otwieranie, a nie pisanie
    vm qmp type "${1:-${HASLO_LUKS}}"; sleep 3
    od=$(wc -c < "${log}"); t0=$(date +%s%N); vm qmp key ret
    for i in $(seq 1 600); do
        if tail -c "+${od}" "${log}" | grep -aE "${wynik}" >/dev/null; then break; fi
        sleep 0.1
    done
    t1=$(date +%s%N)
    ODPOWIEDZ=$(tail -c "+${od}" "${log}" | grep -aoE "${wynik}" | head -2 | tr -d '\r' | paste -sd'|' -)
    [[ -n "${ODPOWIEDZ}" ]] || { vm shot "${VM_DIR}/grub.png"; die "GRUB nie odpowiedział na hasło (zrzut: grub.png)"; }
    echo "GRUB: ${ODPOWIEDZ} - po $(( (t1 - t0) / 1000000 )) ms"
}

# kdf <dysk> <opcje luksConvertKey> — inne parametry hasła na gotowym systemie i zimny start
kdf() {
    local dysk="$1"; shift
    printf '%s' "${HASLO_LUKS}" | vm ssh "cryptsetup luksConvertKey --batch-mode --key-slot 0 --key-file - $* /dev/sda2 &&
        cryptsetup luksDump /dev/sda2 | sed -n '/^  0: luks2/,/^  1: /p' | grep -E 'PBKDF|Time|Memory|Threads|Iter' | tr -s ' \t' ' ' | paste -sd';' - && sync"
    vm stop; start_z_dysku "${dysk}"
}

# pomylka <dysk> — złe hasło w GRUB-ie, potem dobre
pomylka() {
    vm stop; vm disk "$1"
    otworz zle-haslo-1; [[ "${ODPOWIEDZ}" == *"Invalid passphrase"* ]] || die "GRUB nie odrzucił złego hasła"
    sleep 1
    otworz; [[ "${ODPOWIEDZ}" == *opened* ]] || die "GRUB nie przyjął dobrego hasła po pomyłce"
    czekaj_na_ssh 60 || die "po pomyłce system nie wstał"
}

# start_z_dysku <dysk> — zimny start; hasło tylko raz, w GRUB-ie
start_z_dysku() {
    vm disk "$1"
    if szyfrowany; then otworz; fi
    czekaj_na_ssh 60 || { vm shot "${VM_DIR}/nie-wstal.png"; die "system nie wstał (zrzut: nie-wstal.png)"; }
}

przebuduj() {
    vm ssh 'rm -f /boot/initrd-*.img && geninitrd > /tmp/geninitrd.log 2>&1; ls -l /boot/initrd-*.img && sync'
    vm stop; start_z_dysku "$1"
}

czekaj() {
    local i kod
    for i in $(seq 1 $(( ${1:-$(if pelny; then echo 3600; else echo 900; fi)} / 5 )) ); do
        kod=$(vm ssh "sed -n 's/^KOD //p' /root/wynik.log" 2>/dev/null) || kod=""
        if [[ -n "${kod}" ]]; then
            echo "instalator: kod ${kod}, $(vm ssh "sed -n 's/^CZAS //p' /root/wynik.log")"
            [[ "${kod}" == "0" ]] || vm ssh 'grep -vE "^\[(INFO|LOG)\]" /root/wynik.log | tail -15'
            [[ "${kod}" == "0" ]]; return
        fi
        sleep 5
    done
    vm ssh 'tail -2 /tmp/slackware-installer.log' | cut -c1-150
    return 1
}

zimny() {
    # Tylko dla testu: klucz i sshd w zainstalowanym systemie. Instalator już go odmontował.
    w_gosciu klucz_ssh
    vm stop; start_z_dysku "$1"
}

sprawdz() {
    # Wariant niepodany w konf to ten, który dostaje instalacja z kreatora
    local domyslny; domyslny=$(sed -n 's/^readonly LUKS_VARIANT_DEFAULT="\(.*\)"$/\1/p' "${HERE}/../../lib/constants.sh")
    vm ssh "LUKS_VARIANT=${domyslny} $(paste -sd' ' "${VM_DIR}/konf.txt" 2>/dev/null) bash -s" < "${HERE}/po-starcie.sh"
}

logowanie() {
    local kto haslo
    for kto in root jan; do
        haslo="${kto}-haslo-1"
        vm ssh "rm -f /tmp/zalogowany-${kto}"
        vm qmp type "${kto}\\n"; sleep 2; vm qmp type "${haslo}\\n"; sleep 3
        vm qmp type "id -un > /tmp/zalogowany-${kto}\\n"; sleep 2
        vm qmp type 'exit\n'; sleep 2
        [[ "$(vm ssh "cat /tmp/zalogowany-${kto}" 2>/dev/null)" == "${kto}" ]] || die "logowanie na konsoli: ${kto} NIE"
        echo "logowanie na konsoli: ${kto} tak"
    done
}

DANE=/mnt/slackware/var/lib/slackware-installer
ZAPIS='findmnt -no UUID /mnt/slackware; ls /mnt/slackware/var/lib/pkgtools/packages | wc -l; cat '"${DANE}"'/packages/installed 2>/dev/null | wc -l'

awaria() {
    local ile="${2:-50}" jest
    while sleep 2; do
        # Chwilowy błąd SSH nie może po cichu skończyć skryptu przed odcięciem zasilania
        jest=$(vm ssh "ls /mnt/slackware/var/lib/pkgtools/packages 2>/dev/null | wc -l") || continue
        [[ "${jest}" -lt "${ile}" ]] || break
        ! vm ssh 'grep -q ^KOD /root/wynik.log' || die "instalacja skończyła się przed awarią"
    done
    vm ssh "${ZAPIS}" | paste -sd' ' | tee "${VM_DIR}/przed-awaria.txt"
    vm odetnij
    echo "(UUID, wpisy w bazie, dziennik: wyżej)"
}

wznow() {
    local przed po
    live "$1"
    przed=$(cut -d' ' -f1 "${VM_DIR}/przed-awaria.txt")
    w_gosciu postep
    if szyfrowany; then
        # Zamknięty kontener i złe hasło: instalator ma stanąć, a nie zaproponować nową instalację
        vm ssh 'printf zle-haslo-1 > /root/.zle'
        HASLO_PLIK=/root/.zle start --resume
        if czekaj 120 >/dev/null; then die "--resume ze złym hasłem PRZESZŁO"; fi
        vm ssh "grep -F 'these encrypted ones were not unlocked: /dev/sda2' /root/wynik.log" || die "złe hasło: inny powód"
    fi
    start --resume
    # Najpierw doinstalowuje narzędzia i szuka instalacji na dyskach
    for _ in $(seq 1 30); do ! vm ssh "test -s ${DANE}/packages/pending" || break; sleep 2; done
    vm ssh "${ZAPIS}" | paste -sd' '
    po=$(vm ssh 'P=/dev/sda2; if [ -b /dev/mapper/cryptroot ]; then P=/dev/mapper/cryptroot; fi; blkid -s UUID -o value $P')
    [[ "${przed}" == "${po}" ]] || die "dysk sformatowany: ${przed} -> ${po}"
    ! vm ssh "grep -E 'Create GPT|Format root|mkfs|luksFormat' /tmp/slackware-installer.log" || die "wznowienie partycjonuje dysk"
    echo "ten sam system plików, bez formatowania"
}

# _most <nazwa nakładki> <oczekiwany powód> — instalacja z zepsutego serwera
_most() {
    czysc || true
    konf "MIRROR_URL=https://10.0.2.2:8443/$1"; start
    if czekaj 120 >/dev/null; then die "$1: instalacja PRZESZŁA"; fi
    vm ssh "grep -qF '$2' /tmp/slackware-installer.log" || { vm ssh 'tail -5 /tmp/slackware-installer.log'; die "$1: inny powód niż '$2'"; }
    [[ "$(vm ssh 'ls /mnt/slackware/var/lib/pkgtools/packages 2>/dev/null | wc -l')" == 0 ]] || die "$1: coś zostało zainstalowane"
    echo "zatrzymana, nic nie zainstalowane: $1 ($2)"
}

most() {
    local n="${VM_DIR}/nakladki" d="${VM_DIR}/drzewo" p
    p=$(cd "${d}" && command ls slackware64/a/sed-*.txz)
    mkdir -p "${n}/zly-pakiet/${p%/*}" "${n}/zla-lista"
    { cat "${d}/${p}"; echo podmiana; } > "${n}/zly-pakiet/${p}"
    # Lista z sumą podmienionego pakietu: sama suma by się zgadzała, podpis listy już nie
    sed "s|^[0-9a-f]*  \./${p}\$|$(md5sum < "${n}/zly-pakiet/${p}" | cut -d' ' -f1)  ./${p}|" "${d}/CHECKSUMS.md5" > "${n}/zla-lista/CHECKSUMS.md5"
    [[ $# -eq 0 ]] || live "$1"
    _most zla-lista "is NOT signed by the Slackware key"
    [[ "$(vm ssh 'lsblk -nro NAME /dev/sda | wc -l')" == 1 ]] || die "zla-lista: dysk został ruszony"
    echo "…a dysk nietknięty"
    _most zly-pakiet "Wrong checksum, not used: a/sed-"
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    live|czysc|konf|start|czekaj|w_gosciu|zimny|start_z_dysku|otworz|kdf|pomylka|przebuduj|sprawdz|logowanie|awaria|wznow|most) "${cmd}" "$@" ;;
    calosc) dysk="$1"; shift; live "${dysk}"; konf "$@"; start; czekaj
            if szyfrowany; then w_gosciu tajemnice; fi
            zimny "${dysk}"; sprawdz
            # Pełny zestaw nie ma konsoli na pierwszym ekranie: logowanie sprawdza pulpit.sh
            if ! pelny; then logowanie; fi ;;
    *) sed -n '2,29p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
