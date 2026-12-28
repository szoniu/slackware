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
mkdir "${T}/cudzy"
( GUM_CACHE_DIR="${T}/cudzy" bash "${SCRIPT_DIR}/install.sh" --help ) >/dev/null
assert_true "katalog podany z zewnątrz nie jest kasowany" test -d "${T}/cudzy"

cat > "${T}/pick.sh" <<'PICK'
#!/usr/bin/env bash
for m in constants logging utils dialog; do source "${LIB_DIR}/${m}.sh"; done
source "${TUI_DIR}/desktop_select.sh"
export DIALOG_CMD=gum
rc=0
"$@" > "${OUT}.txt" || rc=$?
echo "${rc} ${ENABLE_MANGO:-}${ENABLE_NIRI:-}" > "${OUT}.rc"
PICK

# _key <plik> <klawisz> <funkcja> <argumenty...> — klawisz co sekundę, aż jest
# wynik: start gumu trwa różnie, a wcześniejsze klawisze zjada _gum_drain_tty.
_key() {
    export OUT="${T}/$1"; local key="$2"; shift 2
    ( for _ in {1..15}; do sleep 1; [[ -s "${OUT}.rc" ]] && break; printf '%b' "${key}"; done ) | \
        PATH="${GUMBIN}:${PATH}" TERM=xterm-256color COLORFGBG="15;0" \
        timeout 20 script -qec "bash '${T}/pick.sh' $(printf '%q ' "$@")" /dev/null > /dev/null 2>&1 || true
}

echo "=== Klawisze ==="
_key esc '\e' dialog_yesno "Test" "Zapisać?" &
_key no '\e[B\r' dialog_yesno "Test" "Zapisać?" &
_key domyslne_no '\r' dialog_yesno "Test" "TRIM?" defaultno &
_key lista '\r' dialog_checklist "Test" \
    "plain" "Bez przecinka" "on" "niri" "niri (Waybar, fuzzel...)" "on" \
    "mango" "mango (Waybar, rofi...)" "off" "x" "Trzy (a, b, c)" "on" &
_key radio '\r' dialog_radiolist "Test" "a" "Pierwsza" "off" "b" "Druga (domyślna, z przecinkiem)" "on" &
_key sesje '\r' screen_desktop_select &
wait
assert_eq "Esc to 128 (wstecz), a nie odpowiedź" "128 " "$(cat "${T}/esc.rc" 2>/dev/null)"
assert_eq "No to 1" "1 " "$(cat "${T}/no.rc" 2>/dev/null)"
assert_eq "Enter przy domyślnym No to 1" "1 " "$(cat "${T}/domyslne_no.rc" 2>/dev/null)"
assert_eq "lista: Enter zachowuje zaznaczenia z przecinkiem w opisie" "plain niri x" "$(cat "${T}/lista.txt" 2>/dev/null)"
assert_eq "wybór jednej: Enter zostawia domyślną" "b" "$(cat "${T}/radio.txt" 2>/dev/null)"
assert_eq "ekran sesji: Enter zostawia mango i niri" "0 yesyes" "$(cat "${T}/sesje.rc" 2>/dev/null)"

finish
