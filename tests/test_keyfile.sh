#!/usr/bin/env bash
# tests/test_keyfile.sh — klucz LUKS dla initrd: gdzie powstaje, kto go czyta
#
# Klucz otwiera cały dysk. Może leżeć tylko w zaszyfrowanym kontenerze i tylko dla
# roota: jako plik i w środku initrd. Zaślepione są polecenia (cryptsetup, findmnt).
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs
DRY_RUN=0 LUKS_ENABLED=yes LUKS_NAME=cryptroot LUKS_PARTITION=/dev/x2
HASLO="tajne haslo 1"

# Prawdziwe pliki wykonywalne: instalator woła cryptsetup także z bash -c
mkdir -p "${T:?}/bin" "${T:?}/atrapa"; export PATH="${T}/bin:${PATH}" ATRAPA="${T}/atrapa"
cat > "${T}/bin/cryptsetup" <<'STUB'
#!/usr/bin/env bash
# Kontener: hasło w pliku "haslo", klucze w plikach "slot.*"
echo "$*" >> "${ATRAPA}/argv"
klucz=""; poprz=""
for a in "$@"; do [[ "${poprz}" == --key-file ]] && klucz="$a"; poprz="$a"; done
# Klucz ma prawa 000: root czyta go zawsze, zwykły użytkownik w teście nie
_czytaj() { local p; p=$(stat -c %a "$1"); chmod 400 "$1"; cat "$1"; chmod "$p" "$1"; }
_pasuje() { local s; for s in "${ATRAPA}"/haslo "${ATRAPA}"/slot.*; do [[ -f "$s" ]] && cmp -s "$1" "$s" && return 0; done; return 1; }
case "$1" in
    status) echo "  device:  $(cat "${ATRAPA}/pod" 2>/dev/null)" ;;
    open)   if [[ "${klucz}" == - ]]; then cat > "${ATRAPA}/wejscie"; else _czytaj "${klucz}" > "${ATRAPA}/wejscie"; fi
            _pasuje "${ATRAPA}/wejscie" && if [[ "$*" == *--verbose* ]]; then echo "Key slot 1 unlocked."; echo "Command successful."; fi ;;
    isLuks) [[ ! -e "${ATRAPA}/luks1" ]] ;;
    luksAddKey) cat > "${ATRAPA}/wejscie"; _pasuje "${ATRAPA}/wejscie" || exit 2
            _czytaj "${@: -1}" > "${ATRAPA}/slot.$(command ls "${ATRAPA}" | wc -l)" ;;
esac
STUB
chmod +x "${T}/bin/cryptsetup"
ZRODLO=/dev/mapper/cryptroot
findmnt() { echo "${ZRODLO}[/@]"; }
chown() { echo "$*" >> "${ATRAPA}/chown"; }

# _start — nowy, pusty cel z kontenerem otwieranym hasłem
_start() {
    find "${ATRAPA:?}" -type f -delete
    rm -rf "${MOUNTPOINT:?}"; mkdir -p "${MOUNTPOINT}"
    printf '%s' "${HASLO}" > "${ATRAPA}/haslo"; echo /dev/x2 > "${ATRAPA}/pod"
    : > "${LOG_FILE}"; : > "${SKIPPED_LOG}"
}
KLUCZ="${MOUNTPOINT}${LUKS_KEYFILE_TARGET}"
_klucz() { local rc=0; ( _LUKS_PASSPHRASE="${1-${HASLO}}"; luks_ensure_keyfile ) > "${T}/wy" 2>&1 || rc=$?; echo "${rc}"; }
_slotow() { find "${ATRAPA}" -name 'slot.*' | wc -l | tr -d ' '; }

echo "=== Klucz powstaje na zaszyfrowanym dysku ==="
_start
assert_eq "nowa instalacja" "0" "$(_klucz)"
assert_eq "plik bez praw dla kogokolwiek" "---------" "$(file_mode "${KLUCZ}")"
assert_eq "4096 bajtów" "4096" "$(cat "${ATRAPA}"/slot.* | wc -c | tr -d ' ')"
assert_eq "dopisany do kontenera raz" "1" "$(_slotow)"
assert_not_contains "hasła nie ma w argumentach" "${HASLO}" "$(cat "${ATRAPA}/argv")"
assert_not_contains "…ani w logu" "${HASLO}" "$(cat "${LOG_FILE}" "${T}/wy")"
assert_not_contains "żadna ścieżka klucza nie prowadzi do /tmp" "luks" "$(grep -rhoE '/tmp/[^" ]*' "${LIB_DIR}" "${SCRIPT_DIR}/install.sh")"
assert_contains "klucz losowy nie potrzebuje wolnego przeliczania" "--pbkdf pbkdf2 --pbkdf-force-iterations 1000" "$(grep luksAddKey "${ATRAPA}/argv")"

assert_eq "slot klucza próbowany pierwszy, bez liczenia hasła" "config --priority prefer --key-slot 1 /dev/x2" "$(grep '^config' "${ATRAPA}/argv")"
_start; touch "${ATRAPA}/luks1"
assert_eq "LUKS1 nie zna priorytetów: bez nich, ale z kluczem" "0 1 0" "$(_klucz) $(_slotow) $(grep -c '^config' "${ATRAPA}/argv" || true)"
_start; _klucz >/dev/null

echo "=== Wznowienie ==="
suma=$(cat "${ATRAPA}"/slot.* | cksum)
assert_eq "klucz pasuje: nic się nie zmienia, nawet bez hasła" "0 1" "$(_klucz "") $(_slotow)"
chmod 400 "${KLUCZ}"
assert_eq "…ten sam plik" "${suma}" "$(cksum < "${KLUCZ}")"
_start; mkdir -p "${KLUCZ%/*}"; : > "${KLUCZ}"
assert_eq "pusty plik po awarii: nowy klucz" "0 1" "$(_klucz) $(_slotow)"
_start; mkdir -p "${KLUCZ%/*}"; echo obcy > "${KLUCZ}"
assert_eq "klucz do innego kontenera: nowy klucz" "0 1" "$(_klucz) $(_slotow)"
_start
assert_eq "bez hasła: stop" "1 0" "$(_klucz "") $(_slotow)"
assert_eq "złe hasło: stop" "1 0" "$(_klucz "nie to haslo") $(_slotow)"
assert_false "…i żadnego osieroconego pliku" test -e "${KLUCZ}"

echo "=== /boot poza kontenerem: nigdy ==="
_start; ZRODLO=/dev/x2
assert_eq "zamontowana jest zwykła partycja: stop" "1" "$(_klucz)"
assert_contains "…z powodem" "readable by anyone" "$(cat "${T}/wy")"
assert_false "…klucz nie powstał" test -e "${KLUCZ}"
ZRODLO=/dev/mapper/cryptroot; echo /dev/inny2 > "${ATRAPA}/pod"
assert_eq "ta sama nazwa, ale kontener z innego dysku: stop" "1" "$(_klucz)"

echo "=== Klucz w zainstalowanym systemie ==="
LUKS_KEYFILE_TARGET="${T}/sys/boot/luks-keyfile"
# _w_systemie <źródło /boot> <klucz: pasuje|obcy|brak> — faza fstab w chroocie
_w_systemie() {
    _start; ZRODLO="$1"
    rm -rf "${T:?}/sys"; mkdir -p "${T}/sys/boot"
    case "$2" in
        pasuje) echo k > "${ATRAPA}/slot.1"; echo k > "${LUKS_KEYFILE_TARGET}" ;;
        obcy)   echo x > "${LUKS_KEYFILE_TARGET}" ;;
    esac
    if [[ -e "${LUKS_KEYFILE_TARGET}" ]]; then chmod 644 "${LUKS_KEYFILE_TARGET}"; fi
    ( LUKS_CRYPTTAB="${T}/sys/crypttab" LUKS_DRACUT_CONF="${T}/sys/dracut.conf"; get_uuid() { echo 1234; }
      luks_configure_system ) >/dev/null 2>"${T}/wy" && echo ok || echo stop
}
assert_eq "klucz pasuje" "ok" "$(_w_systemie /dev/mapper/cryptroot pasuje)"
assert_eq "crypttab go wskazuje" "cryptroot UUID=1234 ${LUKS_KEYFILE_TARGET} luks" "$(cat "${T}/sys/crypttab")"
assert_contains "dracut wkłada go do initrd" "${LUKS_KEYFILE_TARGET}" "$(cat "${T}/sys/dracut.conf")"
assert_eq "GRUB mówi dracutowi, że klucz jest w initrd, a nie na którymś dysku" "rd.luks.uuid=1234 rd.luks.key=${LUKS_KEYFILE_TARGET}:/" \
    "$(get_uuid() { echo 1234; }; luks_grub_cmdline)"
assert_eq "zbyt szerokie prawa poprawione" "---------" "$(file_mode "${LUKS_KEYFILE_TARGET}")"
assert_eq "…a właścicielem jest root" "0:0 ${LUKS_KEYFILE_TARGET}" "$(cat "${ATRAPA}/chown")"
assert_eq "crypttab tylko dla roota" "rw-------" "$(file_mode "${T}/sys/crypttab")"
assert_eq "/boot poza kontenerem: stop" "stop" "$(_w_systemie /dev/x3 pasuje)"
assert_contains "…z powodem" "refusing to put its key into the initrd" "$(cat "${T}/wy")"
assert_false "…dracut nic o kluczu nie wie" test -e "${T}/sys/dracut.conf"
for x in obcy brak; do
    assert_eq "klucz ${x}: system działa, tylko pyta dwa razy" "ok" "$(_w_systemie /dev/mapper/cryptroot "${x}")"
    assert_eq "…crypttab bez klucza" "cryptroot UUID=1234 none luks" "$(cat "${T}/sys/crypttab")"
    assert_contains "…i ślad w podsumowaniu" "asked twice" "$(cat "${SKIPPED_LOG}")"
done

echo "=== initrd z kluczem ==="
OBRAZ="${T}/initrd.img"
LISTA="-rwxr-xr-x 1 root root 1 Jan 1 12:00 usr/sbin/cryptroot-ask
-rwxr-xr-x 1 root root 1 Jan 1 12:00 sbin/cryptsetup
-rw------- 1 root root 1 Jan 1 12:00 etc/crypttab
---------- 1 root root 4096 Jan 1 12:00 ${LUKS_KEYFILE_TARGET#/}"
_initrd() { ( : > "${OBRAZ}"; luks_check_initrd "${OBRAZ}" "$1" ) 2>"${T}/wy" && echo ok || echo stop; }
: > "${LUKS_KEYFILE_TARGET}"; : > "${OBRAZ}"; command chmod 644 "${OBRAZ}"
assert_eq "komplet" "ok" "$(_initrd "${LISTA}")"
assert_eq "czytelny dla innych: prawa poprawione" "rw-------" "$(file_mode "${OBRAZ}")"
command chmod 644 "${OBRAZ}"
assert_eq "praw nie da się zmienić: stop" "stop" "$(chmod() { :; }; _initrd "${LISTA}")"
assert_contains "…z powodem" "holds the key to the disk" "$(cat "${T}/wy")"
for x in cryptroot-ask cryptsetup etc/crypttab luks-keyfile; do
    assert_eq "bez ${x}: stop" "stop" "$(_initrd "$(grep -v "${x}" <<< "${LISTA}")")"
done
rm -f "${LUKS_KEYFILE_TARGET}"
assert_eq "systemu bez klucza to nie zatrzymuje" "ok" "$(_initrd "$(grep -v luks-keyfile <<< "${LISTA}")")"
assert_eq "bez LUKS nic nie sprawdza" "ok" "$(LUKS_ENABLED=no; luks_check_initrd /nie-ma "" && echo ok || echo stop)"

finish
