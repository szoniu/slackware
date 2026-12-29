#!/usr/bin/env bash
# tests/e2e/komplet.sh — jeden komputer od presetu do cofniętej aktualizacji, z trzema sesjami
#
# Przedtem: VM_GPU=3d, vm.sh starsze pelne, preset zapisany przez czlowiek.sh kreator.
#   komplet.sh instaluj <dysk> <preset> <zrzuty>      z presetu, klawiszami, ze starszego drzewa; Plasma
#   komplet.sh buduj <katalog wizarda>                mango, niri i reszta wizardem z dotfiles
#   komplet.sh sesje <dysk> <zrzuty> <etykieta>       zimny start i logowanie do mango, niri i Plasmy
#   komplet.sh aktualizuj <dysk>                      migawka, nowsze drzewo, przebudowa, zimny start
#   komplet.sh cofnij <dysk>                          start z migawki, cofnięcie, każdy plik jak przedtem
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
vm()   { bash "${HERE}/vm.sh" "$@"; }
inst() { bash "${HERE}/instalacja.sh" "$@"; }
akt()  { bash "${HERE}/aktualizacja.sh" "$@"; }
die()  { echo "komplet.sh: $*" >&2; exit 1; }

instaluj() {
    local dysk="$1" preset="$2" z="$3" p; mkdir -p "${z}"
    p="${z}/preset-starsze.conf"
    # Preset z innej maszyny, zmieniony ręcznie w jednym miejscu: serwer pakietów
    sed "s|^MIRROR_URL=.*|MIRROR_URL='https://10.0.2.2:8443/starsze-pelne'|" "${preset}" > "${p}"
    ! grep -E 'PASSWORD|TARGET_DISK|PARTITION=' "${p}" || die "preset niesie hasła albo dysk poprzedniej maszyny"
    vm stop >/dev/null; rm -f "${VM_DIR}/${dysk}".{qcow2,vars.fd}
    vm live "${dysk}"; vm wpusc; vm wgraj
    bash "${HERE}/czlowiek.sh" preset "${z}/kreator" "${p}" CURL_CA_BUNDLE=/root/serwer.crt PKG_MAX_AGE_DAYS=3650
    bash "${HERE}/czlowiek.sh" koniec "${z}/kreator"
    inst zimny "${dysk}" | tail -1; inst sprawdz | tail -1
    bash "${HERE}/pulpit.sh" sddm | tail -1; bash "${HERE}/pulpit.sh" zaloguj "${z}/plasma-pierwsza.png" | tail -1
    bash "${HERE}/pulpit.sh" sesja | tail -1
    echo "INSTALACJA Z PRESETU OK"
}
buduj() { bash "${HERE}/kompozytory.sh" wgraj "$1"; bash "${HERE}/kompozytory.sh" buduj; }
sesje() {
    local dysk="$1" z="$2" e="$3" co stan; mkdir -p "${z}"
    stan=$(vm ssh "sed -n 's/^Session=//p' /var/lib/sddm/state.conf")
    for co in mango niri; do bash "${HERE}/kompozytory.sh" sesja "${dysk}" "${co}" "${z}/${e}-${co}.png" | tail -1; done
    vm ssh "printf '[Last]\nSession=%s\nUser=jan\n' /usr/share/wayland-sessions/plasma.desktop > /var/lib/sddm/state.conf; sync"
    vm stop >/dev/null; inst start_z_dysku "${dysk}" | tail -1
    bash "${HERE}/pulpit.sh" sddm | tail -1; bash "${HERE}/pulpit.sh" zaloguj "${z}/${e}-plasma.png" | tail -1
    bash "${HERE}/pulpit.sh" sesja | tail -1
    echo "TRZY SESJE OK: ${e} (przedtem ostatnia: ${stan##*/})"
}
aktualizuj() {
    akt przygotuj; bash "${HERE}/kompozytory.sh" aktualizuj 25
    akt zimny "$1"; echo "jądro: $(cat "${VM_DIR}/jadro-przed.txt") -> $(vm ssh 'uname -r')"
    [[ "$(vm ssh 'uname -r')" != "$(cat "${VM_DIR}/jadro-przed.txt")" ]] || die "jądro się nie zmieniło"
    inst sprawdz | grep -E 'ŹLE|WSZYSTKO|BŁĘDY'
    echo "AKTUALIZACJA OK"
}
cofnij() {
    akt z_migawki "$1"; vm ssh 'findmnt -nro FSROOT /'
    akt cofnij; akt zimny "$1"; akt kontrola
    echo "COFNIĘCIE OK"
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    instaluj|buduj|sesje|aktualizuj|cofnij) "${cmd}" "$@" ;;
    *) sed -n '2,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
