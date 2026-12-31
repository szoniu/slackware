#!/usr/bin/env bash
# tests/e2e/czlowiek.sh — prawdziwa instalacja z konsoli maszyny, klawiszami, jak człowiek
#
# Przedtem: vm.sh live <dysk> && vm.sh wpusc && vm.sh wgraj, pusty dysk.
#   czlowiek.sh kreator <katalog zrzutów> [zmienne przed install.sh]
#       od zera, z rozmyślaniem się: odmowa na dysku, ext4 i partycja wymiany, powrót o trzy
#       ekrany, btrfs z LUKS, pomyłka w haśle, zapis presetu do /root/proba.conf
#   czlowiek.sh preset <katalog zrzutów> <plik presetu na gospodarzu> [zmienne przed install.sh]
#       ten sam wynik z presetu: dysk, hasła, podsumowanie
#   czlowiek.sh osobno <katalog zrzutów>   ten sam kreator jako --configure, potem --install z pliku,
#       w którym człowiek zmienił serwer pakietów na testowy
#   czlowiek.sh koniec <katalog zrzutów> [sekundy]   czekaj na okno końcowe i odmów restartu
#
# Hasła i nazwy są te co w instalacja.sh i konf.sh, więc dalej działa "instalacja.sh zimny"
# i "sprawdz". Bez zmiennych pakiety idą z prawdziwego serwera; serwer testowy:
# 'CURL_CA_BUNDLE=/root/serwer.crt PKG_MAX_AGE_DAYS=3650'.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
cmd="${1:-}"; OUT="${2:-}"
[[ "${cmd}" =~ ^(kreator|osobno|preset|koniec)$ && -n "${OUT}" ]] || { sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
shift 2
mkdir -p "${OUT}"
source "${HERE}/okna.sh"
HASLO=$(sed -n 's/^HASLO_LUKS="\(.*\)" .*/\1/p' "${HERE}/instalacja.sh")
[[ -n "${HASLO}" ]] || { echo "nie znam hasła z instalacja.sh" >&2; exit 1; }

# moze <nazwa> <tytuł> <klawisz> <tytuł następnego okna> — okno, które nie zawsze się pojawia
moze() {
    local i t
    for i in $(seq 1 300); do
        t=$(tekst)
        if [[ "${t}" == *"$2"* ]]; then ekran "$1" "$2" "$3"; return 0; fi
        if [[ "${t}" == *"$4"* ]]; then return 0; fi
        sleep 0.4
    done
    vm shot "${OUT}/brak.png"; echo "BŁĄD: ani '$2', ani '$4' (brak.png)" >&2; exit 1
}
poczatek() {
    printf '%s' "${HASLO}" | vm ssh 'umask 077; cat > /root/.haslo'    # dla "instalacja.sh zimny"
    # Preset mówi, czy była hibernacja; kreator niżej zawsze ją wybiera
    local hibernacja=yes
    if [[ "${cmd}" == preset ]]; then hibernacja=$(sed -n "s/^HIBERNATION='\{0,1\}\([a-z]*\).*/\1/p" "${plik}"); fi
    printf 'LUKS_ENABLED=yes\nSWAP_TYPE=%s\nHIBERNATION=%s\nLUKS_ALLOW_DISCARDS=yes\nPACKAGE_SET=full\nIMIE_ASCII=1\n' "$1" "${hibernacja:-no}" > "${VM_DIR}/konf.txt"
    shift
    zaloguj_konsole
    vm qmp type "clear; cd /root/slackware && $* ./install.sh ${TRYB:-}\\n"
    ekran witaj "Press OK to check" ret
    moze narzedzia "Missing Tools" ret "Prerequisites - OK"
    ekran wymagania "Prerequisites - OK" ret
}
konta() {
    ekran root1 "Root Password" "t:root-haslo-1"; ekran root2 "Root Password" "t:root-haslo-1"
    if [[ "$1" == nowe ]]; then
        ekran login "Username" "n:jan"
        ekran imie "Full Name" "t:Jan Probny"
    else
        ekran login "Username" ret; ekran imie "Full Name" ret
    fi
    ekran konto1 "User Password" "t:jan-haslo-1"; ekran konto2 "User Password" "t:jan-haslo-1"
    ekran grupy "User Groups" ret
}
zgoda() {
    ekran podsumowanie "Installation Summary" ret; ekran ostrzezenie "DATA DESTRUCTION" ret
    ekran potwierdzenie "Confirm Installation" "t:YES"
}

TRYB=""; if [[ "${cmd}" == osobno ]]; then TRYB="--configure"; fi
case "${cmd}" in
    kreator|osobno)
        poczatek file "$@"
        ekran preset "Load Preset" ret;          ekran sprzet "Hardware Detected" ret
        ekran dysk "Select Target Disk" ret;     ekran pusty_dysk_nie "Confirm Disk" "k:down ret"
        # Odmowa cofa do sprzętu, a nie dalej
        moze sprzet_znowu "Hardware Detected" ret "Select Target Disk"
        ekran dysk_znowu "Select Target Disk" ret; ekran pusty_dysk_tak "Confirm Disk" ret
        ekran ext4 "Root Filesystem" "k:down ret"
        ekran bez_luks "Disk Encryption" "k:down ret"
        ekran wymiana_partycja "Swap Configuration" "k:down ret"
        ekran hibernacja_nie "Hibernation" ret
        ekran rozmiar_partycji "Swap Partition Size" "n:3000"
        # Rozmyśla się: wstecz przez wymianę do systemu plików
        ekran host_wstecz "Hostname" esc
        ekran wymiana_wstecz "Swap Configuration" esc
        ekran btrfs "Root Filesystem" "k:up ret"
        ekran uklad "Btrfs Subvolumes" ret
        ekran migawki "Btrfs Snapshots" ret
        # Po poprzednim "nie" pierwsze na liście jest No
        ekran luks "Disk Encryption" "k:down ret"
        moze narzedzia_luks "Missing Tools" ret "LUKS Passphrase"
        ekran haslo_pomylka1 "LUKS Passphrase" "t:pierwsza proba"
        ekran haslo_pomylka2 "Confirm Passphrase" "t:druga proba"
        moze haslo_rozne "Passphrases Differ" ret "LUKS Passphrase"
        ekran haslo1 "LUKS Passphrase" "t:${HASLO}"
        ekran haslo2 "Confirm Passphrase" "t:${HASLO}"
        ekran trim "TRIM on the Encrypted Disk" "k:down ret"
        ekran wymiana_plik "Swap Configuration" "k:down ret"
        # Pierwsze na liście jest No, bo hibernacja jest tylko na życzenie
        ekran hibernacja_tak "Hibernation" "k:down ret"
        ekran rozmiar_za_maly "Swap File Size" "n:2048"
        ekran za_maly "Too Small for Hibernation" ret
        ekran rozmiar_pliku "Swap File Size" ret
        ekran host "Hostname" "n:proba"
        ekran serwer "Package Server" ret
        ekran strefa "Timezone" ret
        # Polski jest na obu listach siódmy
        ekran jezyk "System Locale" "k:down down down down down down ret"
        ekran klawiatura "Console Keymap" "k:down down down down down down ret"
        konta nowe
        ekran zapis_presetu "Save Preset" ret
        ekran plik_presetu "Preset File" "n:/root/proba.conf"
        ekran preset_zapisany "Preset Saved" ret
        zgoda
        if [[ "${cmd}" == osobno ]]; then
            sleep 13    # odliczanie; --configure kończy się w powłoce
            [[ -z "$(vm ssh 'lsblk -nro NAME /dev/sda | tail -n +2')" ]] || { echo "BŁĄD: --configure ruszyło dysk" >&2; exit 1; }
            vm ssh "sed -i \"s|^MIRROR_URL=.*|MIRROR_URL='https://10.0.2.2:8443/dobre'|\" /tmp/slackware-installer.conf; ls -l /tmp/slackware-installer.conf"
            vm qmp type 'clear; CURL_CA_BUNDLE=/root/serwer.crt PKG_MAX_AGE_DAYS=3650 ./install.sh --install\n'
            # Hasła do dysku w pliku nie ma
            ekran haslo1 "LUKS Passphrase" "t:${HASLO}"
            ekran haslo2 "Confirm Passphrase" "t:${HASLO}"
        fi ;;
    preset)
        plik="$1"; shift
        vm ssh 'cat > /root/moj.conf' < "${plik}"
        poczatek "$(sed -n "s/^SWAP_TYPE='\{0,1\}\([a-z]*\).*/\1/p" "${plik}")" "$@"
        ekran preset "Load Preset" "k:down ret"
        ekran plik_presetu "Preset File" "n:/root/moj.conf"
        ekran preset_wczytany "Preset Loaded" ret
        ekran sprzet "Hardware Detected" ret
        ekran dysk "Select Target Disk" ret;     ekran pusty_dysk "Confirm Disk" ret
        konta z-presetu
        zgoda
        # Hasła do dysku w presecie nie ma, więc pyta dopiero teraz
        moze narzedzia_luks "Missing Tools" ret "LUKS Passphrase"
        ekran haslo1 "LUKS Passphrase" "t:${HASLO}"
        ekran haslo2 "Confirm Passphrase" "t:${HASLO}" ;;
    koniec)
        t0=${SECONDS}; cicho=0
        while [[ $(( SECONDS - t0 )) -lt ${1:-5400} ]]; do
            # Chwilowy błąd SSH to nie koniec instalacji, trwały już tak
            if t=$(tekst); then cicho=0; else
                cicho=$(( cicho + 1 ))
                if [[ ${cicho} -ge 20 ]]; then vm shot "${OUT}/blad.png" || true; echo "BŁĄD: maszyna nie odpowiada (blad.png)" >&2; exit 1; fi
                sleep 5; continue
            fi
            if [[ "${t}" == *"Installation Complete"* || "${t}" == *"Installation Incomplete"* ]]; then break; fi
            # Ostatnie pytanie przed dyskiem: live ISO bez curl, xz albo gpg
            if [[ "${t}" == *"Missing Tools"* ]]; then ekran narzedzia_przed_dyskiem "Missing Tools" ret; continue; fi
            # Menu po błędzie kroku i powłoka po przerwaniu też kończą czekanie
            if [[ "${t}" == *"Installer exited with code"* || "${t}" == *"Skip this step"* ]]; then
                vm shot "${OUT}/blad.png"; echo "BŁĄD: instalator stanął (blad.png)" >&2; exit 1
            fi
            sleep 5
        done
        # Preset z kreatora dla następnej maszyny; na live ISO zniknie razem z nim
        vm ssh 'cat /root/proba.conf 2>/dev/null' > "${OUT}/proba.conf" || rm -f "${OUT}/proba.conf"
        ekran koniec "Installation Complete" ret
        ekran restart "Reboot" "k:down ret"
        echo "instalacja skończona" ;;
esac
