#!/usr/bin/env bash
# tests/e2e/instalacja.sh — prawdziwa instalacja w maszynie i zimny start
#
# Przedtem: vm.sh setup && vm.sh drzewo. Kroki można puszczać osobno:
#   instalacja.sh live <dysk>          live ISO, klucz SSH, instalator w maszynie
#   instalacja.sh czysc                odmontuj cel i wymaż dysk maszyny
#   instalacja.sh konf [ZMIENNA=w...]  konfiguracja do /root/k.conf (konf.sh)
#   instalacja.sh start [argumenty]    install.sh w tle, domyślnie --install
#   instalacja.sh czekaj [sekundy]     do końca instalacji; kod 0 tylko przy "KOD 0"
#   instalacja.sh zimny <dysk>         klucz SSH do systemu, wyłączenie, start z dysku
#   instalacja.sh sprawdz              po-starcie.sh w zainstalowanym systemie
#   instalacja.sh logowanie            root i użytkownik na konsoli, klawiaturą
#   instalacja.sh calosc <dysk>        wszystko po kolei na czystym dysku
#   instalacja.sh awaria <dysk> [ile]  start instalacji i odcięcie zasilania po tylu pakietach
#   instalacja.sh wznow <dysk>         live ISO od nowa i --resume; dysk nie może być formatowany
#   instalacja.sh most <dysk>          podmieniony pakiet i lista: instalacja ma stanąć
#
# Instalator działa bez obsługi, więc każdy błąd kończy go zamiast pytać.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
vm() { bash "${HERE}/vm.sh" "$@"; }
die() { echo "instalacja.sh: $*" >&2; exit 1; }

czekaj_na_ssh() {
    local i
    for i in $(seq 1 "$1"); do
        if vm ssh true 2>/dev/null; then echo "SSH po ${i} próbach"; return 0; fi
        sleep 2
    done
    return 1
}

czysc() { vm ssh 'umount -R /mnt/slackware 2>/dev/null; for d in /dev/vda?* /dev/vda; do [ -b $d ] && wipefs -qa $d; done; rm -rf /tmp/slackware-installer* /root/wynik.log' 2>/dev/null; }

live()  { vm live "$1"; vm wpusc; vm wgraj; }
# shellcheck disable=SC2120  # argumenty podaje wołający z wiersza poleceń
konf()  { bash "${HERE}/konf.sh" "$@" | vm ssh 'umask 077; cat > /root/k.conf'; }

start() {
    [[ $# -gt 0 ]] || set -- --install --config /root/k.conf
    # Certyfikat serwera testowego przez zmienną curla; instalator o nim nie wie.
    # Drzewo jest zamrożone, stąd duży dopuszczalny wiek listy.
    vm ssh "rm -f /root/wynik.log; cd /root; CURL_CA_BUNDLE=/root/serwer.crt PKG_MAX_AGE_DAYS=3650 setsid bash -c 'bash slackware/install.sh $* --non-interactive > wynik.log 2>&1; echo KOD \$? >> wynik.log' > /dev/null 2>&1 < /dev/null &"
}

czekaj() {
    local i kod
    for i in $(seq 1 $(( ${1:-900} / 5 )) ); do
        kod=$(vm ssh "sed -n 's/^KOD //p' /root/wynik.log" 2>/dev/null) || kod=""
        if [[ -n "${kod}" ]]; then
            echo "instalator: kod ${kod}"
            [[ "${kod}" == "0" ]] || vm ssh 'grep -vE "^\[(INFO|LOG)\]" /root/wynik.log | tail -15'
            [[ "${kod}" == "0" ]]; return
        fi
        sleep 5
    done
    vm ssh 'tail -2 /tmp/slackware-installer.log' | cut -c1-150
    return 1
}

zimny() {
    vm ssh 'mount -o subvol=@,ro /dev/vda2 /mnt && test ! -x /mnt/etc/rc.d/rc.sshd; k=$?; umount /mnt; exit $k' || die "instalator zostawił włączone sshd"
    # Tylko dla testu: klucz i sshd w zainstalowanym systemie. Instalator już go odmontował.
    vm ssh 'mount -o subvol=@ /dev/vda2 /mnt && mkdir -p -m 700 /mnt/root/.ssh && cat /root/.ssh/authorized_keys > /mnt/root/.ssh/authorized_keys &&
            chmod 755 /mnt/etc/rc.d/rc.sshd &&
            mkdir -p /mnt/usr/local/share/ca-certificates && cp /root/serwer.crt /mnt/usr/local/share/ca-certificates/ && sync && umount /mnt'
    vm stop; vm disk "$1"
    czekaj_na_ssh 45 || { vm shot "${VM_DIR:-${HOME}/vm/slackware}/nie-wstal.png"; die "system nie wstał (zrzut: nie-wstal.png)"; }
}

sprawdz() { vm ssh 'bash -s' < "${HERE}/po-starcie.sh"; }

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
        jest=$(vm ssh "ls /mnt/slackware/var/lib/pkgtools/packages 2>/dev/null | wc -l")
        [[ "${jest}" -lt "${ile}" ]] || break
        ! vm ssh 'grep -q ^KOD /root/wynik.log' || die "instalacja skończyła się przed awarią"
    done
    vm ssh "${ZAPIS}" | paste -sd' ' | tee "${VM_DIR:-${HOME}/vm/slackware}/przed-awaria.txt"
    # SIGKILL dla QEMU: gość nie ma szansy niczego dopisać na dysk
    systemctl --user kill --signal=SIGKILL vm-slackware.service
    while vm stan >/dev/null; do sleep 1; done
    echo "zasilanie odcięte (UUID, wpisy w bazie, dziennik: wyżej)"
}

wznow() {
    local przed po
    live "$1"
    przed=$(cut -d' ' -f1 "${VM_DIR:-${HOME}/vm/slackware}/przed-awaria.txt")
    vm ssh 'mount -o ro,subvol=@ /dev/vda2 /mnt; cd /mnt/var/lib/slackware-installer/packages && ls -d started index files; cat installed 2>/dev/null | wc -l; cd /; umount /mnt'
    start --resume
    # Najpierw doinstalowuje narzędzia i szuka instalacji na dyskach
    for _ in $(seq 1 30); do ! vm ssh "test -s ${DANE}/packages/pending" || break; sleep 2; done
    vm ssh "${ZAPIS}" | paste -sd' '
    po=$(vm ssh 'blkid -s UUID -o value /dev/vda2')
    [[ "${przed}" == "${po}" ]] || die "dysk sformatowany: ${przed} -> ${po}"
    ! vm ssh "grep -E 'Create GPT|Format root|mkfs' /tmp/slackware-installer.log" || die "wznowienie partycjonuje dysk"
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
    local n="${VM_DIR:-${HOME}/vm/slackware}/nakladki" d="${VM_DIR:-${HOME}/vm/slackware}/drzewo" p
    p=$(cd "${d}" && command ls slackware64/a/sed-*.txz)
    mkdir -p "${n}/zly-pakiet/${p%/*}" "${n}/zla-lista"
    { cat "${d}/${p}"; echo podmiana; } > "${n}/zly-pakiet/${p}"
    # Lista z sumą podmienionego pakietu: sama suma by się zgadzała, podpis listy już nie
    sed "s|^[0-9a-f]*  \./${p}\$|$(md5sum < "${n}/zly-pakiet/${p}" | cut -d' ' -f1)  ./${p}|" "${d}/CHECKSUMS.md5" > "${n}/zla-lista/CHECKSUMS.md5"
    [[ $# -eq 0 ]] || live "$1"
    _most zla-lista "is NOT signed by the Slackware key"
    [[ "$(vm ssh 'lsblk -nro NAME /dev/vda | wc -l')" == 1 ]] || die "zla-lista: dysk został ruszony"
    echo "…a dysk nietknięty"
    _most zly-pakiet "Wrong checksum, not used: a/sed-"
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    live|czysc|konf|start|czekaj|zimny|sprawdz|logowanie|awaria|wznow|most) "${cmd}" "$@" ;;
    calosc) live "$1"; konf; start; czekaj; zimny "$1"; sprawdz; logowanie ;;
    *) sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
