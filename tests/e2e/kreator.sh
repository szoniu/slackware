#!/usr/bin/env bash
# tests/e2e/kreator.sh — przejście całego kreatora na konsoli maszyny, na sucho
#
#   vm.sh live <dysk> && vm.sh wpusc && kreator.sh <katalog na zrzuty>
#
# Wpisuje klawisze przez QMP, tak jak zrobiłby to człowiek przy monitorze, i
# robi zrzut każdego ekranu. Zakłada świeżo uruchomione live ISO i pusty dysk.
# Czas między klawiszami jest z zapasem: gum przez chwilę po starcie zjada
# wejście (odpowiedzi terminala), więc zbyt szybki klawisz ginie.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="${1:?katalog na zrzuty}"
mkdir -p "${OUT}"
vm() { bash "${HERE}/vm.sh" "$@"; }

n=0
# ekran <nazwa> <klawisz | t:tekst> [przerwa w sekundach]
ekran() {
    n=$(( n + 1 ))
    vm shot "${OUT}/$(printf %02d "${n}")-$1.png"
    case "$2" in
        t:*) vm qmp type "${2#t:}\\n" ;;
        *)   vm qmp key "$2" ;;
    esac
    sleep "${3:-3}"
}

vm wgraj
vm qmp type 'root\n'; sleep 1
vm qmp type 'voidlinux\n'; sleep 2
vm qmp type 'clear; cd /root/slackware && ./install.sh --dry-run\n'; sleep 9

ekran witaj ret 5;       ekran wymagania ret;    ekran preset ret 7;      ekran sprzet ret
ekran dysk ret;          ekran pusty_dysk ret;   ekran system_plikow ret; ekran uklad ret
ekran migawki ret;       ekran luks ret;         ekran haslo1 "t:tajne haslo 1"
# Pytania o TRIM nie ma: dysk virtio przedstawia się jako obrotowy
ekran haslo2 "t:tajne haslo 1"
ekran wymiana ret;       ekran host ret;         ekran serwer ret;        ekran strefa ret
ekran jezyk ret;         ekran klawiatura ret;   ekran sesje ret
ekran root1 "t:abc12345"; ekran root2 "t:abc12345"; ekran login ret;      ekran imie ret
ekran konto1 "t:abc12345"; ekran konto2 "t:abc12345"; ekran grupy ret
ekran zapis_presetu down 1; ekran zapis_presetu_nie ret
ekran podsumowanie ret;  ekran ostrzezenie ret;  ekran potwierdzenie "t:YES" 18
ekran koniec ret

log=$(vm ssh cat /tmp/slackware-installer.log)
if grep -q '\[INFO\] Done\.$' <<< "${log}" && [[ -z "$(vm ssh lsblk -nro NAME /dev/vda | tail -n +2)" ]]; then
    echo "OK: kreator doszedł do końca, dysk bez partycji (zrzuty: ${OUT})"
else
    tail -15 <<< "${log}"
    echo "BŁĄD: kreator nie doszedł do końca albo dysk się zmienił" >&2
    exit 1
fi
