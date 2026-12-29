#!/usr/bin/env bash
# tests/e2e/kreator.sh — przejście całego kreatora na konsoli maszyny, na sucho
#
#   vm.sh live <dysk> && vm.sh wpusc && kreator.sh <katalog na zrzuty>
#
# Wpisuje klawisze przez QMP, tak jak zrobiłby to człowiek przy monitorze, i
# robi zrzut każdego ekranu. Zakłada świeżo uruchomione live ISO i pusty dysk.
# Na okno czeka, czytając tekst konsoli (/dev/vcs1), a nie zegar: sama kontrola
# sieci trwa od 1 do 14 s. Enter wciśnięty, zanim okno przejmie terminal (#10),
# sprawdza tests/test_gum_keys.sh; stąd nie da się w tę chwilę trafić.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="${1:?katalog na zrzuty}"
mkdir -p "${OUT}"
vm() { bash "${HERE}/vm.sh" "$@"; }

n=0
tekst() { vm ssh 'tr -d "\0" < /dev/vcs1' 2>/dev/null; }
# ekran <nazwa> <tytuł okna> <klawisz | t:tekst>
ekran() {
    local i przed
    n=$(( n + 1 ))
    for i in $(seq 1 100); do
        if [[ "$(tekst)" == *"$2"* ]]; then break; fi
        [[ ${i} -lt 100 ]] || { vm shot "${OUT}/brak.png"; echo "BŁĄD: nie ma okna '$2' (brak.png)" >&2; exit 1; }
        sleep 0.4
    done
    # Szybszej odpowiedzi okno nie przyjmuje
    sleep 1
    vm shot "${OUT}/$(printf %02d "${n}")-$1.png"
    przed=$(tekst)
    klawisz "$3"
    # Dwa okna po sobie miewają ten sam tytuł, więc dalej dopiero, gdy to zniknie
    for i in $(seq 1 50); do if [[ "$(tekst)" != "${przed}" ]]; then break; fi; sleep 0.2; done
}
klawisz() { case "$1" in t:*) vm qmp type "${1#t:}\\n" ;; *) vm qmp key "$1" ;; esac; }

vm wgraj
vm qmp type 'root\n'; sleep 1
vm qmp type 'voidlinux\n'; sleep 2
vm qmp type 'clear; cd /root/slackware && ./install.sh --dry-run\n'

ekran witaj "Press OK to check" ret;     ekran wymagania "Prerequisites - OK" ret
ekran preset "Load Preset" ret;          ekran sprzet "Hardware Detected" ret
ekran dysk "Select Target Disk" ret;     ekran pusty_dysk "Confirm Disk" ret
ekran system_plikow "Root Filesystem" ret; ekran uklad "Btrfs Subvolumes" ret
ekran migawki "Btrfs Snapshots" ret;     ekran luks "Disk Encryption" ret
ekran haslo1 "LUKS Passphrase" "t:tajne haslo 1"
ekran haslo2 "Confirm Passphrase" "t:tajne haslo 1"
ekran trim "TRIM on the Encrypted Disk" ret
ekran wymiana "Swap Configuration" ret
ekran host "Hostname" ret;               ekran serwer "Package Server" ret
ekran strefa "Timezone" ret;             ekran jezyk "System Locale" ret
ekran klawiatura "Console Keymap" ret;   ekran sesje "Sessions Next To" ret
ekran root1 "Root Password" "t:abc12345"; ekran root2 "Root Password" "t:abc12345"
ekran login "Username" ret;              ekran imie "Full Name" ret
ekran konto1 "User Password" "t:abc12345"; ekran konto2 "User Password" "t:abc12345"
ekran grupy "User Groups" ret
ekran zapis_presetu "Save Preset" down;  ekran zapis_presetu_nie "Save Preset" ret
ekran podsumowanie "Installation Summary" ret; ekran ostrzezenie "DATA DESTRUCTION" ret
ekran potwierdzenie "Confirm Installation" "t:YES"
ekran koniec "Dry Run Finished" ret
sleep 2

log=$(vm ssh cat /tmp/slackware-installer.log)
if grep -F 'TRIM enabled on the encrypted root' <<< "${log}" >/dev/null || ! grep -F 'Filesystem: btrfs, LUKS: yes' <<< "${log}" >/dev/null; then
    echo "BŁĄD: inne odpowiedzi niż podświetlone domyślnie" >&2; exit 1
fi
if grep -q '\[INFO\] Done\.$' <<< "${log}" && [[ -z "$(vm ssh lsblk -nro NAME /dev/sda | tail -n +2)" ]]; then
    echo "OK: kreator doszedł do końca, dysk bez partycji (zrzuty: ${OUT})"
else
    tail -15 <<< "${log}"
    echo "BŁĄD: kreator nie doszedł do końca albo dysk się zmienił" >&2
    exit 1
fi
