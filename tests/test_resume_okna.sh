#!/usr/bin/env bash
# tests/test_resume_okna.sh — --resume szyfrowanej instalacji oczami człowieka
#
# Prawdziwy install.sh i prawdziwy gum na pseudoterminalu; hasło wpisują klawisze.
# Podstawione są polecenia, które dotykają dysku: lsblk, cryptsetup, mount. Pytanie
# o hasło pada w trakcie szukania instalacji, zanim znana jest konfiguracja.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants logging utils resume

# Kod sprawdza [[ -b ]], więc "partycją" jest istniejące urządzenie. Nic go nie otwiera.
CZESC=$(command ls /dev/loop0 /dev/dm-0 /dev/sda1 /dev/vda1 2>/dev/null | head -1 || true)
if [[ "$(uname -sm)" != "Linux x86_64" ]] || ! command -v script &>/dev/null || [[ ! -b "${CZESC}" ]]; then
    echo "POMINIĘTE: potrzebny Linux x86_64, polecenie script i urządzenie blokowe"
    echo "PASSED (pominięte)"
    exit 0
fi

export HASLO="yZ1 @#[;'/~haslo" CZESC
export LUKS_NAME=slackware-test-brak
mkdir -p "${T}/bin" "${T}/dysk/@/etc" "${T}/dysk/@${CHECKPOINT_DIR_SUFFIX}"
touch "${T}/dysk/@${CHECKPOINT_DIR_SUFFIX}"/{disks,pkg_index}
chmod 700 "${T}/dysk/@${TARGET_STATE_DIR}"
cat > "${T}/dysk/@${CONFIG_ON_TARGET}" <<K
TARGET_DISK='/dev/nie-ma'
ROOT_PARTITION='/dev/mapper/${LUKS_NAME}'
LUKS_ENABLED='yes'
LUKS_NAME='${LUKS_NAME}'
LUKS_PARTITION='${CZESC}'
HOSTNAME='z-szyfrowanego'
USERNAME='jan'
FILESYSTEM='btrfs'
PACKAGE_SET='minimal'
ENABLE_SNAPSHOTS='no'
K
export DYSK="${T}/dysk"

_atrapa() { { echo '#!/usr/bin/env bash'; cat; } > "${T}/bin/$1"; chmod +x "${T}/bin/$1"; }
_atrapa cryptsetup <<'A'
echo "$*" >> "${STAN}/argv"
case "$1" in
    status) if [[ -e "${STAN}/otwarty" ]]; then echo "  device:  ${CZESC}"; else exit 4; fi ;;
    open|luksOpen) [[ "$(cat)" == "${HASLO}" ]] || exit 2
        if [[ "$1" == luksOpen ]]; then touch "${STAN}/otwarty"; fi ;;
esac
A
_atrapa lsblk <<'A'
case "$*" in
    *"PATH,FSTYPE") echo "${CZESC} crypto_LUKS" ;;
    *"PATH,FSTYPE ${CZESC}") echo "${CZESC} crypto_LUKS"; if [[ -e "${STAN}/otwarty" ]]; then echo "/dev/mapper/${LUKS_NAME} btrfs"; fi ;;
    *"TYPE ${CZESC}") echo part ;;
esac
A
_atrapa mount <<'A'
echo "$*" >> "${STAN}/mount"
[[ "$2" == ro,*subvol=@ && "$3" == "/dev/mapper/${LUKS_NAME}" ]] || exit 32
cp -a "${DYSK}/@/." "$4/"
A
_atrapa blockdev <<'A'
[[ "$1" != --getro ]] || echo 0
A
_atrapa umount <<'A'
case "$1" in "${TMPDIR}"/slackware-resume.*) find "$1" -mindepth 1 -delete ;; esac
A
for x in findmnt mountpoint; do echo 'exit 1' | _atrapa "${x}"; done
echo 'exit 0' | _atrapa udevadm

# _na_ekranie <tekst> [sekundy]; _pisz <klawisze> <tekst, który ma się potem pojawić>
_na_ekranie() { local i; for (( i = 0; i < ${2:-20} * 5; i++ )); do if grep -aqF "$1" "${EKRAN}" 2>/dev/null; then return 0; fi; sleep 0.2; done; return 1; }
# Ponawiane: na wolnej maszynie okno odrzuca klawisze wpisane, zanim gum ruszył
_pisz() {
    local n
    for n in {1..5}; do
        sleep 2; printf '%s\r' "$1"
        if _na_ekranie "$2" 4; then return 0; fi
    done
    echo "nie pojawiło się: $2" >> "${STAN}/brak"
}

# _wznow <nazwa> <klawisze i oczekiwane teksty, na zmianę> — cały przebieg we własnym
# katalogu ${T}/<nazwa>, więc przebiegi mogą iść równolegle
_wznow() {
    export STAN="${T}/$1" EKRAN="${T}/$1/ekran"; shift
    mkdir -p "${STAN}/tmp"; : > "${EKRAN}"
    (
        _na_ekranie "is encrypted" 30 || echo "brak pytania o hasło" >> "${STAN}/brak"
        while [[ $# -gt 1 ]]; do _pisz "$1" "$2"; shift 2; done
        for _ in {1..20}; do [[ -s "${STAN}/koniec" ]] && break; sleep 1; printf '\r'; done
    ) | env -u DRY_RUN -u NON_INTERACTIVE PATH="${T}/bin:${PATH}" TERM=xterm-256color COLORFGBG="15;0" TMPDIR="${STAN}/tmp" \
        CHECKPOINT_DIR="${STAN}/cp" CONFIG_FILE="${STAN}/run.conf" LOG_FILE="${STAN}/run.log" MOUNTPOINT="${STAN}/cel" LOCK_FILE="${STAN}/lock" \
        timeout 90 script -qefc "bash '${SCRIPT_DIR}/install.sh' --resume; echo \"kod \$?\" > '${STAN}/koniec'" "${EKRAN}" >/dev/null 2>&1 || true
}

_wznow dobre "zle-haslo-1" "(try 2 of 3)" "${HASLO}" "Data Recovered" &
_wznow zle "zle-haslo-1" "(try 2 of 3)" "zle-haslo-2" "(try 3 of 3)" "zle-haslo-3" "were not unlocked" &
wait

echo "=== Pomyłka, potem dobre hasło ==="
S="${T}/dobre"
assert_eq "każde okno pojawiło się po swoim klawiszu" "" "$(cat "${S}/brak" 2>/dev/null)"
assert_contains "pytanie nazywa partycję" "${CZESC} is encrypted" "$(cat "${S}/ekran")"
assert_contains "po odblokowaniu widać, co znaleziono" "z-szyfrowanego" "$(cat "${S}/ekran")"
assert_not_contains "hasła nie widać na ekranie" "${HASLO}" "$(cat "${S}/ekran")"
assert_not_contains "…ani w argumentach" "haslo" "$(cat "${S}/argv")"
assert_not_contains "…ani w logu" "${HASLO}" "$(cat "${S}/run.log" 2>/dev/null)"
assert_eq "dysk tylko do odczytu" "" "$(grep -v '^-o ro' "${S}/mount" || true)"
assert_eq "nic nie formatuje" "" "$(grep -E 'luksFormat|luksAddKey' "${S}/argv" || true)"

echo "=== Trzy pomyłki ==="
S="${T}/zle"
assert_eq "trzy pytania i komunikat" "" "$(cat "${S}/brak" 2>/dev/null)"
assert_contains "z nazwą partycji" "not unlocked: ${CZESC}" "$(cat "${S}/ekran")"
assert_eq "kod 1, bez kreatora nowej instalacji" "kod 1 0" "$(cat "${S}/koniec" 2>/dev/null) $(grep -ac 'Nothing Found' "${S}/ekran" || true)"

finish
