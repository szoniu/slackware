#!/usr/bin/env bash
# tests/e2e/klopoty.sh — instalacja, której coś przeszkadza; po usunięciu przeszkody --resume
#
#   klopoty.sh siec <dysk> [ZMIENNA=w...]    sieć znika w połowie pobierania i nie wraca, potem jest
#   klopoty.sh mrugniecie <dysk> [...]       sieć znika na 15 s: instalacja idzie dalej sama
#   klopoty.sh pelny_dysk <dysk> [...]       w trakcie instalowania kończy się miejsce, potem jest
#   klopoty.sh pamiec <dysk> <np. 1536M> [...]   cała instalacja i start przy małej pamięci
#   klopoty.sh stara_lista <dysk>            lista pakietów starsza niż 30 dni bez zgody: odmowa, dysk nietknięty
#   klopoty.sh secureboot <dysk>             włączony Secure Boot: odmowa, dysk nietknięty
# Z WZORZEC=<dysk> (fazy.sh wzorzec) porównuje na końcu pliki z instalacją bez przeszkód.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
vm()   { bash "${HERE}/vm.sh" "$@"; }
inst() { bash "${HERE}/instalacja.sh" "$@"; }
die()  { echo "klopoty.sh: $*" >&2; exit 1; }
kabel() { vm qmp cmd "{\"execute\":\"set_link\",\"arguments\":{\"name\":\"n0\",\"up\":$1}}" >/dev/null; }
mkdir -p "${VM_DIR}/log"; trap 'rm -f "${VM_DIR}/wolno"' EXIT

swiezy() {
    local dysk="$1"; shift
    vm stop >/dev/null; rm -f "${VM_DIR}/${dysk}".{qcow2,vars.fd}
    inst live "${dysk}" >/dev/null; inst konf "$@"
}
# w_trakcie <wzorzec w logu> — czekaj, aż instalator tam dojdzie
w_trakcie() {
    local i
    for i in $(seq 1 600); do
        if vm ssh "grep -E '$1' /tmp/slackware-installer.log >/dev/null" 2>/dev/null; then return 0; fi
        sleep 0.5
    done
    die "instalator nie doszedł do: $1"
}
powod() { vm ssh 'grep -E "^\[(ERR|FATAL)" /root/wynik.log | tail -4' | cut -c1-220 | sed 's/^/      /'; }
do_konca() {
    local dysk="$1"
    inst zimny "${dysk}" | tail -1; inst sprawdz | tail -1
    bash "${HERE}/fazy.sh" zgodnosc "${VM_DIR}/log/${dysk}.txt"
    [[ -z "${WZORZEC:-}" ]] || { diff "${VM_DIR}/log/${WZORZEC}-wzorzec.txt" "${VM_DIR}/log/${dysk}.txt" || die "pliki inne niż po instalacji bez przeszkód"; echo "  te same pliki co we wzorcu"; }
}

siec() {
    local dysk="$1"; shift
    touch "${VM_DIR}/wolno"; swiezy "${dysk}" "$@"; inst start
    w_trakcie 'Downloading packages: [1-9]'; sleep 5; kabel false; echo "== Sieć zniknęła w trakcie pobierania"
    # SSH idzie tą samą drogą, więc o końcu dowiadujemy się po podłączeniu
    sleep "${BEZ_SIECI:-150}"; kabel true; sleep 5
    if inst czekaj 400; then echo "  instalator doczekał powrotu sieci"; else
        powod; rm -f "${VM_DIR}/wolno"; echo "== Sieć jest, --resume"; inst start --resume; inst czekaj
    fi
    do_konca "${dysk}"; echo "SIEĆ OK"
}
mrugniecie() {
    local dysk="$1"; shift
    touch "${VM_DIR}/wolno"; swiezy "${dysk}" "$@"; inst start
    w_trakcie 'Downloading packages: [1-9]'; sleep 5; kabel false; sleep 15; kabel true
    inst czekaj || { powod; die "15 s bez sieci zatrzymało instalację"; }
    do_konca "${dysk}"; echo "MRUGNIĘCIE OK"
}
pelny_dysk() {
    local dysk="$1"; shift
    swiezy "${dysk}" "$@"; inst start
    w_trakcie 'Installing packages: [2-9][0-9]'
    vm ssh 'cd /mnt/slackware && w=$(df -Pk . | awk "NR==2{print \$4}") && fallocate -l $(( w - 60000 ))K zapychacz; df -h . | tail -1'
    if inst czekaj 300; then die "instalacja przeszła na pełnym dysku"; fi
    powod; vm ssh 'rm -f /mnt/slackware/zapychacz; sync -f /mnt/slackware; df -h /mnt/slackware | tail -1'
    echo "== Miejsce jest, --resume"; inst start --resume; inst czekaj
    do_konca "${dysk}"; echo "PEŁNY DYSK OK"
}
pamiec() {
    local dysk="$1"; export GUEST_MEM="$2"; shift 2
    swiezy "${dysk}" "$@"; vm ssh 'free -m | sed -n 2p'; inst start; inst czekaj || { powod; die "instalacja przy ${GUEST_MEM}"; }
    do_konca "${dysk}"; vm ssh 'free -m | sed -n 2p'; echo "PAMIĘĆ ${GUEST_MEM} OK"
}

stara_lista() {
    swiezy "$1" MIRROR_URL=https://10.0.2.2:8443/starsze
    local przed; przed=$(vm ssh 'head -c 64M /dev/sda | sha256sum')
    if vm ssh 'cd /root/slackware && CURL_CA_BUNDLE=/root/serwer.crt ./install.sh --install --config /root/k.conf --non-interactive > /root/wynik.log 2>&1 < /dev/null'; then die "stara lista przeszła bez zgody"; fi
    vm ssh 'grep -iE "days old" /root/wynik.log | tail -2' | cut -c1-200
    vm ssh 'grep -qiE "days old" /root/wynik.log' || { powod; die "stanął z innego powodu"; }
    [[ "${przed}" == "$(vm ssh 'head -c 64M /dev/sda | sha256sum')" ]] || die "dysk został ruszony"
    echo "STARA LISTA OK"
}
secureboot() {
    export VM_LIVE=fedora VM_SECBOOT=1
    local i klucz="${VM_DIR}/nakladki/klucz"
    mkdir -p "${klucz}"; cp "${VM_DIR}/id_vm.pub" "${klucz}/id_vm.pub"
    vm stop >/dev/null; rm -f "${VM_DIR}/$1".{qcow2,vars.fd}; vm live "$1" >/dev/null
    # Menu live ISO wybiera domyślnie sprawdzanie nośnika; pierwszy wpis startuje od razu
    sleep 12; vm qmp key up; sleep 0.5; vm qmp key ret
    for i in $(seq 1 12); do
        sleep 10; vm qmp key ctrl-alt-f3; sleep 2; vm qmp type 'root\n'; sleep 3
        vm qmp type 'mkdir -p .ssh; curl -ks https://10.0.2.2:8443/klucz/slackware64-current/id_vm.pub > .ssh/authorized_keys; chmod -R go= .ssh; restorecon -R .ssh; systemctl start sshd\n'; sleep 3
        if vm ssh true 2>/dev/null; then break; fi
        [[ ${i} -lt 12 ]] || { vm shot "${VM_DIR}/secureboot.png"; die "nie ma SSH (zrzut: secureboot.png)"; }
    done
    vm ssh 'mokutil --sb-state 2>/dev/null; od -An -tu1 -j4 -N1 /sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c'
    vm wgraj >/dev/null; inst konf
    local przed po; przed=$(vm ssh 'head -c 64M /dev/sda | sha256sum')
    if vm ssh 'cd /root/slackware && CURL_CA_BUNDLE=/root/serwer.crt PKG_MAX_AGE_DAYS=3650 ./install.sh --install --config /root/k.conf --non-interactive > /root/wynik.log 2>&1 < /dev/null'; then die "instalator ruszył przy włączonym Secure Boocie"; fi
    vm ssh 'grep -F "Secure Boot is on" /root/wynik.log' || { powod; die "stanął z innego powodu"; }
    po=$(vm ssh 'head -c 64M /dev/sda | sha256sum'); [[ "${przed}" == "${po}" ]] || die "dysk został ruszony"
    vm stop >/dev/null; echo "SECURE BOOT OK: odmowa, dysk nietknięty"
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    siec|mrugniecie|pelny_dysk|pamiec|stara_lista|secureboot) "${cmd}" "$@" ;;
    *) sed -n '2,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
