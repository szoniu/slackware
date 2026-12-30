#!/usr/bin/env bash
# tests/e2e/wifi.sh <dysk> <katalog zrzutów> [mieszana] — ekran Wi-Fi kreatora z prawdziwym połączeniem
#
# Live ISO Fedory z punktem dostępowym w środku (wifi-w-gosciu.sh). Klawiszami: złe hasło,
# potem dobre, i dalej na sucho do wyboru dysku. Przedtem: VM_LIVE=fedora vm.sh setup.
# Sprawdza też profil odłożony dla instalowanego systemu: ma łączyć tak samo.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
export VM_LIVE=fedora EKRAN_PLIK=/root/ekran.txt
dysk="${1:?dysk}"; OUT="${2:?katalog zrzutów}"; mkdir -p "${OUT}"
source "${HERE}/okna.sh"
g() { vm ssh "bash /root/slackware/tests/e2e/wifi-w-gosciu.sh $*"; }

vm stop >/dev/null; vm live "${dysk}"; vm wpusc; vm wgraj; g start "${3:-}"
vm qmp key ctrl-alt-f3; sleep 2; vm qmp type 'root\n'; sleep 2
vm qmp type 'clear; cd /root/slackware && script -qfc "./install.sh --dry-run" /root/ekran.txt\n'
ekran witaj "Press OK to check" ret;     ekran wymagania "Prerequisites" ret
ekran preset "Load Preset" ret;          ekran sprzet "Hardware Detected" ret
ekran sieci "Select Wi-Fi Network" ret
ekran zle_haslo "Wi-Fi Password" "t:zupelnie zle haslo"
ekran nieudane "Connection Failed" ret
# Wstecz od ekranu sieci prowadzi do sprzętu
ekran sprzet_znowu "Hardware Detected" ret
ekran sieci_znowu "Select Wi-Fi Network" ret
ekran dobre_haslo "Wi-Fi Password" 't:tajne haslo;5$G'
ekran polaczone "Connected" ret
ekran dysk "Select Target Disk" esc
echo "== Połączenie"; g stan
echo "== Hasło: tylko klucz, nigdy wpisany tekst"
if vm ssh 'grep -rlF "tajne haslo;5" /tmp/slackware* /etc/NetworkManager /var/log 2>/dev/null'; then echo "ŹLE: hasło zapisane wprost" >&2; exit 1; fi
echo "== Ten sam profil, który dostanie instalowany system"
vm ssh 'nmcli connection delete slackware-installer >/dev/null; install -m 600 /tmp/slackware-installer-wifi.nmconnection /etc/NetworkManager/system-connections/ && nmcli connection reload && sleep 8 && nmcli -t -f NAME,TYPE,DEVICE connection show --active | grep slackware-installer'
g stan
echo "WI-FI OK"
