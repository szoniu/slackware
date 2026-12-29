#!/usr/bin/env bash
# tests/e2e/pulpit.sh — Plasma na zainstalowanym systemie, po zimnym starcie
#
# Przedtem: VM_GPU=3d instalacja.sh calosc <dysk> PACKAGE_SET=full ...
# Wszystko idzie tak jak u człowieka: klawiszami i myszą maszyny. Wynik czyta SSH.
#   pulpit.sh sddm [zrzut.png]        ekran logowania: jest, ma kolor i polską klawiaturę
#   pulpit.sh zaloguj [zrzut.png]     jan przez SDDM do domyślnej sesji
#   pulpit.sh sesja                   Wayland, elogind, D-Bus, dźwięk, polkit, klawiatura, kolor (w-sesji.sh)
#   pulpit.sh siec [katalog]          rozłączenie i połączenie z apletu sieci
#   pulpit.sh blokada [zrzut.png]     blokada, złe hasło, dobre hasło
#   pulpit.sh wylacz                  wyłączenie z menu programów
#   pulpit.sh calosc <dysk> <katalog zrzutów>    zimny start i wszystko po kolei
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
vm()   { bash "${HERE}/vm.sh" "$@"; }
inst() { bash "${HERE}/instalacja.sh" "$@"; }
die()  { echo "pulpit.sh: $*" >&2; exit 1; }
ok()   { if [[ "$2" == "$3" ]]; then echo "  OK   $1: $3"; else echo "  ŹLE  $1: oczekiwano '$2', jest '$3'"; exit 1; fi; }
KOLOR="#4682B4"
HASLO="jan-haslo-1"      # z konf.sh, istnieje tylko w maszynie testowej

# w_sesji <polecenie> — jako jan, w środowisku jego sesji
w_sesji() { vm ssh "/root/w-sesji.sh $*"; }
# czekaj_az <sekundy> <opis> <polecenie...> — aż polecenie się uda
czekaj_az() {
    local koniec=$(( SECONDS + $1 )) opis="$2"; shift 2
    while [[ ${SECONDS} -lt ${koniec} ]]; do if "$@" >/dev/null 2>&1; then return 0; fi; sleep 1; done
    vm shot "${VM_DIR}/pulpit-blad.png" >/dev/null || true
    die "nie doczekałem się: ${opis} (zrzut: ${VM_DIR}/pulpit-blad.png)"
}
dziala() { vm ssh "pgrep -x '$1'"; }

sddm() {
    czekaj_az 60 "ekran logowania" dziala sddm-greeter-qt
    sleep 4
    [[ $# -eq 0 ]] || vm shot "$1"
    # Rogi: zegar i pola są w środku, a na dole przyciski
    ok "kolor ekranu logowania" "${KOLOR} ${KOLOR}" "$(vm ekran kolor 30,30 1880,60)"
}

zaloguj() {
    vm ssh 'cat > /root/w-sesji.sh && chmod 700 /root/w-sesji.sh' < "${HERE}/w-sesji.sh"
    vm qmp type "${HASLO}"; sleep 1; vm qmp key ret
    czekaj_az 90 "plasmashell" dziala plasmashell
    # Ekran powitalny KDE znika, gdy pulpit jest gotowy
    czekaj_az 60 "koniec ekranu powitalnego" bash -c "! bash '${HERE}/vm.sh' ssh 'pgrep -x ksplashqml'"
    sleep 6
    [[ $# -eq 0 ]] || vm shot "$1"
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    sddm|zaloguj|sesja|siec|blokada|wylacz|calosc) "${cmd}" "$@" ;;
    *) sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
