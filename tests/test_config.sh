#!/usr/bin/env bash
# tests/test_config.sh — zapis i odczyt konfiguracji
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants logging utils config

echo "=== Zapis i odczyt ==="
FILESYSTEM="btrfs" HOSTNAME="test-host" LOCALE="pl_PL.UTF-8" SWAP_TYPE="zram"
BTRFS_SUBVOLUMES="@:/:@home:/home:@var-log:/var/log" ENABLE_SNAPSHOTS="yes"
USER_FULLNAME="Żaneta O'Łoś \$HOME \`x\`" ROOT_PASSWORD_HASH='$6$sól$a/b.c'
config_save "${T}/a.conf" 2>/dev/null
assert_eq "plik ma prawa 600" "rw-------" "$(file_mode "${T}/a.conf")"
unset FILESYSTEM HOSTNAME LOCALE SWAP_TYPE BTRFS_SUBVOLUMES ENABLE_SNAPSHOTS USER_FULLNAME ROOT_PASSWORD_HASH
config_load "${T}/a.conf" 2>/dev/null
assert_eq "FILESYSTEM" "btrfs" "${FILESYSTEM:-}"
assert_eq "HOSTNAME" "test-host" "${HOSTNAME:-}"
assert_eq "układ btrfs z dwukropkami" "@:/:@home:/home:@var-log:/var/log" "${BTRFS_SUBVOLUMES:-}"
assert_eq "ENABLE_SNAPSHOTS" "yes" "${ENABLE_SNAPSHOTS:-}"
assert_eq "polskie znaki, apostrof i znaki powłoki" "Żaneta O'Łoś \$HOME \`x\`" "${USER_FULLNAME:-}"
assert_eq "hash z dolarami" '$6$sól$a/b.c' "${ROOT_PASSWORD_HASH:-}"

: > "${T}/stary.conf"; chmod 644 "${T}/stary.conf"
config_save "${T}/stary.conf" 2>/dev/null
assert_eq "nadpisany plik też dostaje 600" "rw-------" "$(file_mode "${T}/stary.conf")"

# Live ISO bywa w locale C: @Q zapisuje wtedy polskie znaki jako $'\305\273…'
( LC_ALL=C; USER_FULLNAME="Żaneta Łoś"; config_save "${T}/c.conf" ) 2>/dev/null
assert_contains "zapis w locale C używa postaci ósemkowej" "\$'" "$(grep USER_FULLNAME "${T}/c.conf")"
unset USER_FULLNAME
config_load "${T}/c.conf" 2>/dev/null
assert_eq "…i czyta się z powrotem" "Żaneta Łoś" "${USER_FULLNAME:-}"

echo "=== Wartość z pliku nigdy się nie wykonuje (void#40, gentoo#9) ==="
_attack() {
    printf 'FILESYSTEM=ext4\n%s\n' "$1" > "${T}/zly.conf"
    rm -f "${T}/wykonane"
    ( FILESYSTEM=btrfs HOSTNAME=stary
      rc=0; config_load "${T}/zly.conf" >/dev/null 2>&1 || rc=$?
      echo "${rc} ${FILESYSTEM} $([[ -e "${T}/wykonane" ]] && echo WYKONANE || echo czysto)" )
}
for v in "HOSTNAME=\"\$(touch ${T}/wykonane)\"" "HOSTNAME=\`touch ${T}/wykonane\`" \
         "HOSTNAME='a'; touch ${T}/wykonane" "HOSTNAME='a' touch ${T}/wykonane" \
         "HOSTNAME=\$(touch ${T}/wykonane)" "HOSTNAME='a'\$(touch ${T}/wykonane)" \
         'HOSTNAME="$HOME"' "HOSTNAME='niedomknięty" "touch ${T}/wykonane"; do
    assert_eq "odrzucone w całości: ${v//${T}/T}" "1 btrfs czysto" "$(_attack "${v}")"
done
out=$(config_load "${T}/zly.conf" 2>&1 || true)
assert_contains "komunikat podaje numer linii" "zly.conf:2" "${out}"
printf "ROOT_PASSWORD_HASH='\$6\$TAJNE\$x' ; id\n" > "${T}/zly.conf"
out=$(config_load "${T}/zly.conf" 2>&1 || true)
assert_not_contains "komunikat nie zdradza wartości" "TAJNE" "${out}$(cat "${LOG_FILE}")"

echo "=== Ręcznie pisany plik ==="
printf '%s\n' '# komentarz' '' '  FILESYSTEM="xfs"   # opis' 'SWAP_TYPE=none' $'HOSTNAME=\'dos\'\r' \
    'NIEZNANA=1' > "${T}/reczny.conf"
printf 'KEYMAP=pl' >> "${T}/reczny.conf"   # bez znaku końca linii
config_load "${T}/reczny.conf" 2>/dev/null
assert_eq "cudzysłów i komentarz po wartości" "xfs" "${FILESYSTEM}"
assert_eq "gołe słowo" "none" "${SWAP_TYPE}"
assert_eq "końce linii z Windows" "dos" "${HOSTNAME}"
assert_eq "ostatnia linia bez końca" "pl" "${KEYMAP}"
assert_eq "nieznana zmienna nie wchodzi" "" "${NIEZNANA:-}"

echo "=== Układ btrfs, gdy nikt go nie wybrał ==="
_layout_after() {
    ( printf '%s\n' "$@" > "${T}/l.conf"; unset FILESYSTEM BTRFS_SUBVOLUMES
      config_load "${T}/l.conf" >/dev/null 2>&1; echo "[${BTRFS_SUBVOLUMES-brak}]" )
}
assert_eq "btrfs bez układu: domyślny" "[${BTRFS_DEFAULT_SUBVOLUMES}]" "$(_layout_after "FILESYSTEM='btrfs'")"
assert_eq "układ jawnie pusty zostaje" "[]" "$(_layout_after "FILESYSTEM='btrfs'" "BTRFS_SUBVOLUMES=''")"
assert_eq "ext4 nie dostaje układu" "[brak]" "$(_layout_after "FILESYSTEM='ext4'")"

echo "=== Przykładowe presety z repo ==="
for f in "${SCRIPT_DIR}"/presets/*.conf; do
    out=$(config_load "${f}" 2>&1) && rc=0 || rc=$?
    assert_eq "${f##*/} wczytuje się bez uwag" "0:" "${rc}:$(grep -E 'WARN|ERROR' <<< "${out}" || true)"
done

finish
