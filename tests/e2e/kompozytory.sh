#!/usr/bin/env bash
# tests/e2e/kompozytory.sh — mango i niri z zewnętrznego wizarda na systemie z tego instalatora
#
# Instalator buduje tylko Plasmę (docs/pulpit.md). Tu sprawdzamy, czy na jego systemie da się
# dobudować resztę i czy przeżywa ona aktualizację. Wizard to prywatne repo autora, więc
# katalog z nim podaje się jawnie; bez niego tej próby nie ma.
# Przedtem: VM_GPU=3d, system z PACKAGE_SET=full (instalacja.sh calosc albo aktualizacja.sh stary).
#   kompozytory.sh wgraj <katalog wizarda>    kopia do /home/jan/dotfiles
#   kompozytory.sh buduj [opcje wizarda]      wizard --pulpity jako jan; wypisuje czas i podsumowanie
#   kompozytory.sh sesja <dysk> <mango|niri> [zrzut.png]   zimny start, logowanie przez SDDM, kontrola
#   kompozytory.sh ekran_dla_innych [plik.png]   udostępnianie ekranu przez portal, w trwającej sesji
#   kompozytory.sh aktualizuj                 aktualizacja systemu i przebudowa tak, jak robi to wizard
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
vm()   { bash "${HERE}/vm.sh" "$@"; }
inst() { bash "${HERE}/instalacja.sh" "$@"; }
die()  { echo "kompozytory.sh: $*" >&2; exit 1; }
ok()   { if [[ "$2" == "$3" ]]; then echo "  OK   $1: $3"; else echo "  ŹLE  $1: oczekiwano '$2', jest '$3'"; exit 1; fi; }
mkdir -p "${VM_DIR}/log"
HASLO="jan-haslo-1"      # z konf.sh, istnieje tylko w maszynie testowej

w_sesji() { vm ssh "/root/w-sesji.sh $*"; }
czekaj_az() {
    local koniec=$(( SECONDS + $1 )) opis="$2"; shift 2
    while [[ ${SECONDS} -lt ${koniec} ]]; do if "$@" >/dev/null 2>&1; then return 0; fi; sleep 1; done
    vm shot "${VM_DIR}/kompozytor-blad.png" >/dev/null || true
    die "nie doczekałem się: ${opis} (zrzut: ${VM_DIR}/kompozytor-blad.png)"
}
dziala() { vm ssh "pgrep -u jan -x '$1'"; }

wgraj() {
    local kat="${1:?katalog wizarda}"
    [[ -f "${kat}/wizard.sh" ]] || die "w ${kat} nie ma wizard.sh"
    vm ssh 'rm -rf /home/jan/dotfiles && install -d -o jan -g users /home/jan/dotfiles'
    git -C "${kat}" archive HEAD | vm ssh 'su jan -c "tar -C /home/jan/dotfiles -xf - && cd /home/jan/dotfiles && git init -q"'
}

# _wizard <polecenie> <log> — jako jan, w powłoce logowania i z terminalem, bez odpowiadającego
_wizard() {
    local rc=0 t0=${SECONDS}
    # Pytanie o hasło w środku budowy zatrzymałoby próbę
    trap 'vm ssh "rm -f /etc/sudoers.d/99-proba; sync"' EXIT
    vm ssh 'echo "Defaults:jan !authenticate" > /etc/sudoers.d/99-proba && chmod 440 /etc/sudoers.d/99-proba'
    vm ssh "su -l jan -c 'cd ~/dotfiles && script -qec \"$1\" /dev/null' < /dev/null" > "$2" 2>&1 || rc=$?
    sed -i 's/\r$//' "$2"
    vm ssh 'rm -f /etc/sudoers.d/99-proba; sync'
    echo "kod ${rc}, $(( SECONDS - t0 )) s, log: $2"
    return "${rc}"
}
buduj() {
    local rc=0 log="${VM_DIR}/log/wizard-buduj.txt"
    _wizard "bash wizard.sh --pulpity --tak $*" "${log}" || rc=$?
    tail -45 "${log}"
    vm ssh 'cat /home/jan/.cache/dotfiles-zrodla/logi/*.log 2>/dev/null | grep -c "^== instalacja" | sed "s/^/zbudowane ze źródeł: /"; df -h / | tail -1; sync'
    return "${rc}"
}

# aktualizuj — te same funkcje i kolejność co "Aktualizuj WSZYSTKO", bez programów spoza systemu
aktualizuj() {
    local rc=0 log="${VM_DIR}/log/wizard-aktualizuj.txt"
    # shellcheck disable=SC2016  # rozwija powłoka w maszynie
    vm ssh 'cd /home/jan/dotfiles && { sed "/^case \"\${1:-}\" in\$/,\$d" wizard.sh; cat; } > wizard-proba.sh && chown jan wizard-proba.sh' <<'PROBA'
update_system_packages; echo "AKTUALIZACJA kod $?"
zrodla_przebuduj; echo "PRZEBUDOWA kod $?"
PROBA
    _wizard "bash wizard-proba.sh" "${log}" || rc=$?
    { grep -vE '^(dracut|Skipping|[[:space:]]*$)' "${log}" || true; } | tail -n "${1:-70}"
    return "${rc}"
}

sesja() {
    local dysk="$1" co="$2" plik
    vm stan >/dev/null || inst start_z_dysku "${dysk}"
    vm ssh 'cat > /root/w-sesji.sh && chmod 700 /root/w-sesji.sh' < "${HERE}/w-sesji.sh"
    plik=$(vm ssh "ls /usr/share/wayland-sessions/${co}-dbus.desktop /usr/share/wayland-sessions/${co}.desktop 2>/dev/null | head -1")
    [[ -n "${plik}" ]] || die "nie ma sesji ${co}"
    # SDDM podpowiada ostatnio wybraną sesję i ostatniego użytkownika, jak u człowieka, który już tu był
    vm ssh "printf '[Last]\nSession=${plik}\nUser=jan\n' > /var/lib/sddm/state.conf; rm -f /tmp/z-terminala; sync"
    vm stop >/dev/null; inst start_z_dysku "${dysk}"
    czekaj_az 60 "ekran logowania" vm ssh 'pgrep -x sddm-greeter-qt'
    sleep 5; vm qmp type "${HASLO}"; sleep 1; vm qmp key ret
    czekaj_az 60 "kompozytor ${co}" dziala "${co}"
    czekaj_az 60 "pasek" dziala waybar
    sleep 8
    echo "== ${co} ${plik##*/}"
    vm qmp key meta_l-ret; czekaj_az 15 "terminal po Super+Enter" dziala foot; sleep 3
    vm qmp type 'id -un > /tmp/z-terminala; xclock &\n'; sleep 4
    ok "terminal ze skrótu wykonuje polecenia jako" "jan" "$(vm ssh 'cat /tmp/z-terminala')"
    ok "program X11 ma okno" "xclock" "$(w_sesji xlsclients 2>/dev/null | grep -o xclock | head -1)"
    [[ -z "${3:-}" ]] || vm shot "$3"
    vm qmp key meta_l-d; czekaj_az 15 "menu programów po Super+D" dziala fuzzel
    echo "  OK   menu programów otwiera się skrótem"
    [[ -z "${3:-}" ]] || { sleep 1; vm shot "${3%.png}-menu.png"; }
    vm qmp key esc; sleep 1
    vm ssh "bash -s ${co}" < "${HERE}/po-kompozytorze.sh"
}

# ekran_dla_innych [plik.png] — jak przeglądarka: portal, zgoda myszą, jedna klatka z PipeWire
ekran_dla_innych() {
    local wynik="${VM_DIR}/log/udostepnianie.txt"
    vm ssh 'cat > /tmp/udostepnianie.py' < "${HERE}/udostepnianie.py"
    vm ssh 'rm -f /tmp/klatka.png; /root/w-sesji.sh python3 /tmp/udostepnianie.py /tmp/klatka.png' > "${wynik}" 2>&1 & local p=$!
    # Portal pyta, który ekran: wskazanie kliknięciem
    sleep 5; vm qmp click 960,500
    wait "${p}" || { cat "${wynik}"; die "udostępnianie ekranu nie działa"; }
    sed 's/^/  /' "${wynik}"
    if [[ -n "${1:-}" ]]; then vm ssh 'cat /tmp/klatka.png' > "$1"; fi
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    wgraj|buduj|sesja|aktualizuj|ekran_dla_innych) "${cmd}" "$@" ;;
    *) sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
