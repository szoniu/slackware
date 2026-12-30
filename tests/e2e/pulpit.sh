#!/usr/bin/env bash
# tests/e2e/pulpit.sh — Plasma na zainstalowanym systemie, po zimnym starcie
#
# Przedtem: VM_GPU=3d instalacja.sh calosc <dysk> PACKAGE_SET=full ...
# Wszystko idzie tak jak u człowieka: klawiszami i myszą maszyny. Wynik czyta SSH.
#   pulpit.sh sddm [zrzut.png]        ekran logowania: jest, ma kolor i polską klawiaturę
#   pulpit.sh zaloguj [zrzut.png]     jan przez SDDM do domyślnej sesji
#   pulpit.sh sesja                   Wayland, elogind, D-Bus, dźwięk, klawiatura, kolor (po-zalogowaniu.sh)
#   pulpit.sh siec [zrzut.png]        rozłączenie i połączenie z apletu sieci
#   pulpit.sh uprawnienia [zrzut.png] okno polkit przyjmuje hasło użytkownika z wheel
#   pulpit.sh blokada [zrzut.png]     blokada, złe hasło, dobre hasło
#   pulpit.sh wylacz [zrzut.png]      wyłączenie z menu programów
#   pulpit.sh hibernacja <dysk>       czy system hibernuje, a jeśli tak, to czy z tego wstaje
#   pulpit.sh calosc <dysk> <katalog zrzutów>    zimny start i wszystko po kolei
#
# Miejsca kliknięć są z ekranu 1920x1080 i Plasmy 6.7. Po większej zmianie wyglądu
# trzeba je odczytać ze zrzutów od nowa.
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
    # Serwer X bierze układ urządzenia po pierwszym klawiszu z niego
    vm qmp key shift; sleep 1
    # shellcheck disable=SC2016  # rozwija powłoka w maszynie
    ok "klawiatura ekranu logowania" "pl" "$(vm ssh 'p=$(pgrep -xo sddm-greeter-qt); export $(tr "\0" "\n" < /proc/$p/environ | grep -E "^(DISPLAY|XAUTHORITY)=");
        xkbcomp -xkb "$DISPLAY" - 2>/dev/null | sed -n "s/^xkb_symbols \"pc+\([a-z]*\).*/\1/p"')"
}

# panel_widac — pasek na dole ma inny kolor niż pulpit nad nim
panel_widac() { local k; k=$(vm ekran kolor 960,1050 960,900) && [[ "${k% *}" != "${k#* }" ]]; }
zaloguj() {
    vm ssh 'cat > /root/w-sesji.sh && chmod 700 /root/w-sesji.sh' < "${HERE}/w-sesji.sh"
    vm qmp type "${HASLO}"; sleep 1; vm qmp key ret
    czekaj_az 90 "plasmashell" dziala plasmashell
    local od=${SECONDS}
    # Ekran powitalny KDE znika, gdy pulpit jest gotowy
    # Negacja w maszynie, nie tutaj: brak połączenia też jest „nieudany”
    czekaj_az 60 "koniec ekranu powitalnego" vm ssh '! pgrep -x ksplashqml >/dev/null'
    # Procesy działają na długo przed tym, zanim cokolwiek widać. Pierwsze logowanie nowego
    # konta na zajętym gospodarzu: panel po 27 s (29.12.2026), a zrzut po 6 s był pusty.
    czekaj_az 120 "panel" panel_widac; echo "  panel widać po $(( SECONDS - od )) s od startu plasmashell"
    sleep 3
    [[ $# -eq 0 ]] || vm shot "$1"
}

sesja() { vm ssh 'bash -s' < "${HERE}/po-zalogowaniu.sh"; }

siec() {
    vm qmp click 1725,1049; sleep 3
    [[ $# -eq 0 ]] || vm shot "$1"
    vm qmp click 1838,701; sleep 4
    # Maszynę widać tylko przez tę sieć, więc rozłączenie poznajemy po ciszy
    if timeout 8 bash "${HERE}/vm.sh" ssh true 2>/dev/null; then die "po rozłączeniu w aplecie sieć dalej działa"; fi
    echo "  OK   aplet rozłącza sieć"
    vm qmp click 1838,701
    czekaj_az 30 "sieć po połączeniu w aplecie" vm ssh true
    echo "  OK   aplet łączy z powrotem, bez pytania o hasło"
    vm qmp key esc; sleep 1
}

uprawnienia() {
    vm ssh 'rm -f /tmp/pkexec-wynik'
    vm qmp key ctrl-alt-t; sleep 5
    vm qmp type "pkexec sh -c 'id -u > /tmp/pkexec-wynik'\\n"; sleep 4
    [[ $# -eq 0 ]] || vm shot "$1"
    ok "okno czeka na hasło, nic się jeszcze nie wykonało" "nie ma" "$(vm ssh 'test -e /tmp/pkexec-wynik && echo jest || echo nie ma')"
    vm qmp type "${HASLO}\\n"; sleep 3
    ok "program z okna polkit działa jako root, po haśle jana" "0" "$(vm ssh 'cat /tmp/pkexec-wynik 2>/dev/null')"
    vm qmp type 'exit\n'; sleep 1
}

zablokowany() { w_sesji gdbus call --session --dest org.freedesktop.ScreenSaver --object-path /ScreenSaver --method org.freedesktop.ScreenSaver.GetActive; }
blokada() {
    vm qmp key meta_l-l; sleep 5
    ok "Meta+L blokuje" "(true,)" "$(zablokowany)"
    ok "kolor blokady" "${KOLOR} ${KOLOR}" "$(vm ekran kolor 30,30 1880,1050)"
    [[ $# -eq 0 ]] || vm shot "$1"
    vm qmp key shift; sleep 2
    vm qmp type 'zle-haslo\n'; sleep 4
    ok "złe hasło nie odblokowuje" "(true,)" "$(zablokowany)"
    vm qmp type "${HASLO}\\n"; sleep 4
    ok "dobre hasło odblokowuje" "(false,)" "$(zablokowany)"
}

wylacz() {
    vm qmp key meta_l; sleep 2
    [[ $# -eq 0 ]] || vm shot "$1"
    vm qmp click 560,994; sleep 3
    vm qmp key ret
    local i
    for i in $(seq 1 60); do
        if ! vm stan >/dev/null; then
            # Awaria QEMU i limit pamięci też zatrzymują maszynę
            ok "menu wyłącza maszynę (po ${i} s), a QEMU kończy się samo" "0 false" "$(docker inspect -f '{{.State.ExitCode}} {{.State.OOMKilled}}' vm-slackware)"
            return 0
        fi
        sleep 1
    done
    vm shot "${VM_DIR}/pulpit-blad.png"; die "maszyna działa minutę po wyłączeniu z menu"
}

# hibernacja <dysk> — bez resume= komputer zapisuje pamięć, a potem startuje od zera
hibernacja() {
    local moze i; vm stop >/dev/null; inst start_z_dysku "$1" | tail -1
    moze=$(vm ssh 'gdbus call --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1 --method org.freedesktop.login1.Manager.CanHibernate')
    echo "  elogind: czy można hibernować: ${moze}"
    if [[ "${moze}" != *yes* ]]; then echo "HIBERNACJA NIEDOSTĘPNA"; return 0; fi
    vm ssh 'touch /run/niezapisana-praca; sync; nohup sh -c "sleep 1; loginctl hibernate" > /root/hibernacja.log 2>&1 < /dev/null &'
    for i in $(seq 1 90); do vm stan >/dev/null || break; sleep 1; done
    if vm stan >/dev/null; then
        vm ssh 'cat /root/hibernacja.log; grep -ihE "elogind.*(sleep|hibern|suspend)" /var/log/messages /var/log/syslog /var/log/secure 2>/dev/null | tail -6; lsmod | grep -iE "virtio_gpu|bochs|balloon"; dmesg | grep -iE "PM: |hibern|swap" | tail -12; free -m | head -3; cat /proc/swaps /sys/power/state /sys/power/disk /sys/power/resume' || vm shot "${VM_DIR}/pulpit-blad.png"
        die "maszyna nie zahibernowała w 90 s"
    fi
    echo "  zapisała pamięć i wyłączyła się po ${i} s"
    inst start_z_dysku "$1" | tail -1
    if vm ssh 'test -e /run/niezapisana-praca'; then echo "HIBERNACJA DZIAŁA"; else die "po hibernacji system wstał od zera: niezapisana praca przepadła"; fi
}

calosc() {
    local dysk="$1" z="$2"
    mkdir -p "${z}"
    vm stop >/dev/null; inst start_z_dysku "${dysk}"
    echo "== Ekran logowania"; sddm "${z}/1-logowanie.png"
    echo "== Logowanie"; zaloguj "${z}/2-pulpit.png"
    ok "kolor pulpitu" "${KOLOR} ${KOLOR}" "$(vm ekran kolor 960,300 1500,800)"
    sesja
    echo "== Sieć z apletu"; siec "${z}/3-siec.png"
    echo "== Uprawnienia"; uprawnienia "${z}/4-uprawnienia.png"
    echo "== Blokada"; blokada "${z}/5-blokada.png"
    echo "== Wyłączenie"; wylacz "${z}/6-menu.png"
    echo "PULPIT OK"
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    sddm|zaloguj|sesja|siec|uprawnienia|blokada|wylacz|hibernacja|calosc) "${cmd}" "$@" ;;
    *) sed -n '2,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
