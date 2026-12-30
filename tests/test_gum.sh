#!/usr/bin/env bash
# tests/test_gum.sh — prawdziwy gum z repo na pseudoterminalu.
# Zaślepka nie wie, jak gum dzieli --selected ani jaki kod daje Esc.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants logging utils dialog

if [[ "$(uname -sm)" != "Linux x86_64" ]] || ! command -v script &>/dev/null; then
    echo "POMINIĘTE: gum wymaga Linux x86_64 i polecenia script"
    echo "PASSED (pominięte)"
    exit 0
fi

echo "=== Teksty na konsolę ==="
# Font konsoli Linuksa nie ma pauzy, strzałek ani zaokrąglonych ramek; na ekranie
# wychodzą kwadraciki (widać było na maszynie testowej). Komentarze bez ograniczeń.
assert_eq "teksty w ASCII, wyjątkiem jest ramka z ═" "" \
    "$(cd "${SCRIPT_DIR}" && LC_ALL=C.UTF-8 awk '!/^[[:space:]]*#/ { l = $0; gsub(/═/, "", l); if (l ~ /[^\001-\177]/) print FILENAME ":" FNR }' install.sh lib/*.sh tui/*.sh data/*.sh)"
assert_eq "bez zaokrąglonych ramek" "0" "$(grep -c 'border rounded' "${LIB_DIR}/dialog.sh" || true)"

echo "=== Cudzy tekst nie steruje terminalem ==="
# Etykieta dysku w postaci z lsblk, nazwa sieci z ukośnikiem, prawdziwy bajt ESC
# i CSI zapisane w UTF-8. Zostać ma napis, zniknąć znaki sterujące.
load_libs hardware
_esc() { printf '%s' "$1" | LC_ALL=C grep -c "$(printf '[\001-\010\013-\037\177]')" || true; }
gum() { printf '%s\n' "${@: -1}"; }
lsblk() { echo 'PATH="/dev/sdc1" TYPE="part" SIZE="1G" FSTYPE="ext4" LABEL="x\x1b[2Jy" MOUNTPOINT=""'; }
out=$(_gum_style_box "Tytuł" "Usunięte zostanie:\n\n  $(disk_contents /dev/sdc)")
assert_eq "etykieta dysku" "0" "$(_esc "${out}")"
assert_contains "…widoczna jako tekst" 'x\x1b[2Jy' "${out}"
assert_contains "…a \n nadal łamie linię" $'zostanie:\n\n  /dev/sdc1' "${out}"
out=$(_gum_style_box "T" "$(printf 'a\\e[2J b\033[2J c\302\2332J Łódź')")
assert_eq "nazwa sieci, ESC i CSI" "0" "$(_esc "${out}")"
assert_eq "CSI w UTF-8 też znika" "0" "$(printf '%s' "${out}" | LC_ALL=C grep -c "$(printf '\302\233')" || true)"
assert_contains "polskie litery zostają" "Łódź" "${out}"
unset -f gum lsblk
AVAILABLE_DISKS=('sdc|1T|M\x1b[2J|usb') DETECTED_OSES=() GPU_DEVICE_NAME='G\e[2J'
assert_eq "podsumowanie sprzętu" "0" "$(_esc "$(get_hardware_summary)")"

echo "=== Rozpakowanie z repo ==="
export TMPDIR="${T}"
( command() { [[ "$*" == "-v gum" ]] && return 1; builtin command "$@"; }
  _try_gum_backend; echo "${_GUM_DIR}" > "${T}/gdzie"; file_mode "${_GUM_DIR}" > "${T}/prawa" )
_GUM_DIR=$(cat "${T}/gdzie")
assert_true "gum działa" "${_GUM_DIR}/gum" --version
# Stała ścieżka w /tmp pozwalała podłożyć własny program, który uruchomi root.
assert_eq "katalog tylko dla właściciela" "rwx------" "$(cat "${T}/prawa")"
GUMBIN="${T}/gumbin"; cp -R "${_GUM_DIR}" "${GUMBIN}"
dir="${_GUM_DIR}"; remove_bundled_gum
assert_false "sprzątanie usuwa katalog" test -e "${dir}"
# Nazwę katalogu w /tmp widzi każdy, a po skasowaniu i w chroocie jest wolna. W PATH
# katalog założony pod nią byłby pierwszy dla każdego polecenia roota (gentoo#27).
( command() { [[ "$*" == "-v gum" ]] && return 1; builtin command "$@"; }
  przed="${PATH}"; _try_gum_backend; [[ "${PATH}" == "${przed}" ]] && echo "ten sam"; gum --version | cut -c1-12
  dir="${_GUM_DIR}"; remove_bundled_gum
  mkdir "${dir}"; printf '#!/bin/sh\necho podłożony\n' > "${dir}/mountpoint"; chmod +x "${dir}/mountpoint"; cp "${dir}/mountpoint" "${dir}/gum"
  mountpoint -q / || true; gum --version || true; rm -rf "${dir}" ) > "${T}/sciezka" 2>/dev/null || true
assert_eq "PATH bez zmian, a gum działa" "ten sam|gum version " "$(head -2 "${T}/sciezka" | paste -sd'|')"
assert_eq "katalog założony pod zwolnioną nazwą nie jest używany" "0" "$(grep -c podłożony "${T}/sciezka" || true)"
mkdir "${T}/cudzy"
( GUM_CACHE_DIR="${T}/cudzy" bash "${SCRIPT_DIR}/install.sh" --help ) >/dev/null
assert_true "katalog podany z zewnątrz nie jest kasowany" test -d "${T}/cudzy"

cat > "${T}/pick.sh" <<'PICK'
#!/usr/bin/env bash
for m in constants logging utils dialog; do source "${LIB_DIR}/${m}.sh"; done
export DIALOG_CMD=gum
rc=0
"$@" > "${OUT}.txt" || rc=$?
echo "${rc} " > "${OUT}.rc"
PICK

# _key <plik> <klawisz> <funkcja> <argumenty...> — klawisz, gdy lista jest już na
# ekranie, i ponownie co 2 sekundy, aż jest wynik. Klawisz wciśnięty przed oknem
# sprawdza test_gum_keys.
_key() {
    export OUT="${T}/$1"; local key="$2"; shift 2
    ( for _ in {1..100}; do if grep -aF '> ' "${OUT}.ekran" >/dev/null 2>&1; then break; fi; sleep 0.2; done
      for _ in {1..8}; do sleep 0.5; [[ -s "${OUT}.rc" ]] && break; printf '%b' "${key}"; sleep 1.5; done ) | \
        PATH="${GUMBIN}:${PATH}" TERM=xterm-256color COLORFGBG="15;0" \
        timeout 40 script -qefc "bash '${T}/pick.sh' $(printf '%q ' "$@")" "${OUT}.ekran" > /dev/null 2>&1 || true
}

echo "=== gum, który od razu się zamyka: zwykłe pytanie ==="
# Zamiast niego jedno pytanie w wierszu. Enter to odpowiedź domyślna, a Esc cofa: dotąd oba
# znaczyły "nie", więc na ekranie LUKS wyłączały szyfrowanie (przegląd etapu 7).
PRAWDZIWY="${GUMBIN}/gum"; mkdir "${T}/gumbin2"
printf '#!/bin/sh\n[ "$1" = choose ] && exit 1\nexec "%s" "$@"\n' "${PRAWDZIWY}" > "${T}/gumbin2/gum"; chmod +x "${T}/gumbin2/gum"
_key_wiersz() {   # jak _key, ale czeka na pytanie w wierszu
    export OUT="${T}/$1"; local key="$2"; shift 2
    ( for _ in {1..100}; do if grep -aF 'o go back): ' "${OUT}.ekran" >/dev/null 2>&1; then break; fi; sleep 0.2; done
      for _ in {1..6}; do sleep 0.4; [[ -s "${OUT}.rc" ]] && break; printf '%b' "${key}"; sleep 1; done ) | \
        PATH="${T}/gumbin2:${PATH}" TERM=xterm-256color COLORFGBG="15;0" \
        timeout 40 script -qefc "bash '${T}/pick.sh' $(printf '%q ' "$@")" "${OUT}.ekran" > /dev/null 2>&1 || true
}
_key_wiersz z_enter '\r' dialog_yesno "Test" "Szyfrować?" &
_key_wiersz z_enter_no '\r' dialog_yesno "Test" "TRIM?" defaultno &
_key_wiersz z_esc '\e' dialog_yesno "Test" "Szyfrować?" &
_key_wiersz z_n 'n' dialog_yesno "Test" "Szyfrować?" &
# Odliczanie przed skasowaniem dysku: okno whiptail wyłączało Ctrl+C
cat > "${T}/odlicz.sh" <<'ODLICZ'
for m in constants logging utils dialog; do source "${LIB_DIR}/${m}.sh"; done; source "${TUI_DIR}/summary.sh"
DIALOG_CMD=whiptail; TARGET_DISK=/dev/x
validate_config() { :; }; disk_contents() { :; }; dialog_msgbox() { :; }; dialog_inputbox() { echo YES; }
screen_summary; echo DALEJ > "${OUT}.rc"
ODLICZ
( export OUT="${T}/ctrlc"; ( for _ in {1..50}; do if grep -aF 'Ctrl+C to abort' "${OUT}.ekran" >/dev/null 2>&1; then break; fi; sleep 0.2; done; sleep 1; printf '\003'; sleep 2 ) | \
    timeout 30 script -qefc "bash '${T}/odlicz.sh'" "${OUT}.ekran" > /dev/null 2>&1 || true ) &
wait
assert_eq "Enter: odpowiedź domyślna" "0 1" "$(cat "${T}/z_enter.rc" 2>/dev/null)$(tr -d ' ' < "${T}/z_enter_no.rc" 2>/dev/null)"
assert_eq "Esc: wstecz, a nie 'nie'" "128 " "$(cat "${T}/z_esc.rc" 2>/dev/null)"
assert_eq "n: nie" "1 " "$(cat "${T}/z_n.rc" 2>/dev/null)"
assert_contains "whiptail: odliczanie widać" "Installation will begin in" "$(cat "${T}/ctrlc.ekran" 2>/dev/null)"
assert_false "…i Ctrl+C je przerywa" test -e "${T}/ctrlc.rc"

out=$( DIALOG_CMD=gum; gum() { :; }; _gum_ask() { return "${_GUM_NO_ANSWER}"; }; _gum_drain_tty() { :; }; _read_key() { return 1; }; stty() { :; }
       printf() { :; }; rc=0; dialog_yesno "Reboot" "Restart?" 2>/dev/null || rc=$?; echo "kod ${rc}" )
assert_contains "terminala nie da się odczytać: to nie jest zgoda" "kod 128" "${out}"

echo "=== Klawisze ==="
_key esc '\e' dialog_yesno "Test" "Zapisać?" &
_key no '\e[B\r' dialog_yesno "Test" "Zapisać?" &
_key domyslne_no '\r' dialog_yesno "Test" "TRIM?" defaultno &
_key lista '\r' dialog_checklist "Test" \
    "plain" "Bez przecinka" "on" "niri" "niri (Waybar, fuzzel...)" "on" \
    "mango" "mango (Waybar, rofi...)" "off" "x" "Trzy (a, b, c)" "on" &
_key radio '\r' dialog_radiolist "Test" "a" "Pierwsza" "off" "b" "Druga (domyślna, z przecinkiem)" "on" &
wait
assert_eq "Esc to 128 (wstecz), a nie odpowiedź" "128 " "$(cat "${T}/esc.rc" 2>/dev/null)"
assert_eq "No to 1" "1 " "$(cat "${T}/no.rc" 2>/dev/null)"
assert_eq "Enter przy domyślnym No to 1" "1 " "$(cat "${T}/domyslne_no.rc" 2>/dev/null)"
assert_eq "lista: Enter zachowuje zaznaczenia z przecinkiem w opisie" "plain niri x" "$(cat "${T}/lista.txt" 2>/dev/null)"
assert_eq "wybór jednej: Enter zostawia domyślną" "b" "$(cat "${T}/radio.txt" 2>/dev/null)"

finish
