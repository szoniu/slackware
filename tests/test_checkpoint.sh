#!/usr/bin/env bash
# tests/test_checkpoint.sh — punkty kontrolne: zapis, sprawdzanie, przenosiny
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants logging utils
source "${TUI_DIR}/progress.sh"

TARGET="${MOUNTPOINT}${CHECKPOINT_DIR_SUFFIX}"
WORK="${T}/checkpoints"
_has() { [[ -f "$1/$2" ]] && echo jest || echo brak; }
_reset() { rm -rf "${WORK}" "${MOUNTPOINT}"; CHECKPOINT_DIR="${WORK}"; mkdir -p "${MOUNTPOINT}"; }
_installed() { mkdir -p "${MOUNTPOINT}/var/lib/pkgtools/packages" "${MOUNTPOINT}/bin"; install -m755 /dev/null "${MOUNTPOINT}/bin/bash"; }

echo "=== Zapis i odczyt ==="
_reset
checkpoint_set "users" 2>/dev/null
assert_true "ustawiony punkt jest osiągnięty" checkpoint_reached "users"
assert_false "nieustawiony nie" checkpoint_reached "fstab"
assert_eq "lista do okna" '  - users\n' "$(completed_checkpoints)"

echo "=== Sprawdzanie po awarii ==="
assert_false "preflight zawsze od nowa" checkpoint_validate preflight
assert_false "disks bez zamontowanego dysku jest nieważny" checkpoint_validate disks
assert_false "pkg_install bez bazy pakietów jest nieważny" checkpoint_validate pkg_install
_installed
assert_true "pkg_install z bazą pakietów i bashem jest ważny" checkpoint_validate pkg_install
assert_false "podpisy sprawdzone przed awarią nie liczą się, gdy instalacja pakietów nie skończona" \
    checkpoint_validate pkg_verify
checkpoint_set "pkg_install" 2>/dev/null
assert_true "…a po skończonej instalacji pakietów już tak" checkpoint_validate pkg_verify
assert_false "chroot bez końcowego punktu na dysku jest nieważny" checkpoint_validate chroot
mkdir -p "${TARGET}"; touch "${TARGET}/finalize"
assert_true "chroot z końcowym punktem jest ważny" checkpoint_validate chroot

echo "=== Unieważniony punkt nie wraca z dysku (void#36, gentoo#12) ==="
# Stan po awarii: na dysku komplet, w /tmp kopia przyniesiona przez --resume.
_reset
mkdir -p "${WORK}" "${TARGET}"
touch "${WORK}"/{pkg_install,users} "${TARGET}"/{pkg_install,users}
_validate_and_clean_checkpoints >/dev/null 2>&1
assert_eq "pkg_install zniknął z kopii roboczej" "brak" "$(_has "${WORK}" pkg_install)"
assert_eq "…i z dysku" "brak" "$(_has "${TARGET}" pkg_install)"
checkpoint_migrate_to_target
assert_false "po przenosinach na dysk faza dalej jest do zrobienia" checkpoint_reached pkg_install
assert_true "ważny punkt przetrwał" checkpoint_reached users

# Drugi wariant: unieważnienie, zanim dysk został zamontowany.
_reset
mkdir -p "${WORK}"; touch "${WORK}"/{pkg_install,users}
_validate_and_clean_checkpoints >/dev/null 2>&1
mkdir -p "${TARGET}"; touch "${TARGET}"/{pkg_install,users}
checkpoint_migrate_to_target
assert_false "punkt z dysku montowanego później też nie wraca" checkpoint_reached pkg_install

echo "=== Przenosiny na dysk ==="
_reset
checkpoint_set "disks" 2>/dev/null
echo "opis" > "${WORK}/users"
checkpoint_migrate_to_target
assert_eq "CHECKPOINT_DIR wskazuje dysk" "${TARGET}" "${CHECKPOINT_DIR}"
assert_true "punkt przeniesiony" checkpoint_reached disks
assert_eq "z treścią" "opis" "$(cat "${TARGET}/users")"
assert_false "katalog roboczy usunięty" test -e "${WORK}"
checkpoint_migrate_to_target
assert_true "drugie wywołanie niczego nie kasuje" checkpoint_reached disks

echo "=== xfs: katalog od razu na swoim miejscu, bo --resume szuka go bez dziennika ==="
fsfreeze() { echo "$1 ${2/#${MOUNTPOINT}/CEL} $([[ -f "${TARGET}/disks" ]] && echo po || echo przed)" >> "${T}/mroz"; [[ "$1" != -f || -z "${BEZ_MROZU:-}" ]]; }
mountpoint() { [[ "${NIE_ZAMONTOWANY:-}" != 1 ]]; }
for _fs in xfs ext4 btrfs; do
    _reset; : > "${T}/mroz"; checkpoint_set "disks" 2>/dev/null
    DRY_RUN=0 FILESYSTEM="${_fs}" checkpoint_migrate_to_target
    assert_eq "${_fs}" "$([[ "${_fs}" != xfs ]] || echo "-f CEL po|-u CEL po")" "$(paste -sd'|' - < "${T}/mroz")"
done
_reset; : > "${T}/mroz"; checkpoint_set "disks" 2>/dev/null
BEZ_MROZU=1 DRY_RUN=0 FILESYSTEM=xfs checkpoint_migrate_to_target
assert_eq "czego nie zamrożono, tego nie odmraża" "-f CEL po" "$(paste -sd'|' - < "${T}/mroz")"
# fsfreeze zamraża system plików, na którym leży katalog: w próbie na sucho dysk gospodarza
for _co in DRY_RUN NIE_ZAMONTOWANY; do
    _reset; : > "${T}/mroz"; checkpoint_set "disks" 2>/dev/null
    ( DRY_RUN=0; export "${_co}=1"; FILESYSTEM=xfs checkpoint_migrate_to_target )
    assert_eq "${_co}: niczego nie zamraża" "" "$(cat "${T}/mroz")"
done
unset -f fsfreeze mountpoint

echo "=== Zacznij od nowa czyści oba miejsca ==="
_reset
mkdir -p "${TARGET}"; touch "${TARGET}/users"
checkpoint_set "users" 2>/dev/null
echo "stara uwaga" > "${SKIPPED_LOG}"
checkpoint_clear 2>/dev/null
assert_false "uwagi z porzuconej próby nie trafią do podsumowania nowej" test -e "${SKIPPED_LOG}"
assert_eq "dysk wyczyszczony" "brak" "$(_has "${TARGET}" users)"
assert_false "kopia robocza też" checkpoint_reached users

echo "=== Uwagi z faz przed chrootem przeżywają odcięcie prądu ==="
_reset; SKIPPED_LOG="${T}/uwagi"; echo "czas zgubione pliki" > "${SKIPPED_LOG}"
checkpoint_set "preflight" 2>/dev/null
assert_false "zanim jest dysk: zostają na live ISO" test -e "${MOUNTPOINT}/var/log/slackware-installer-skipped.log"
( DRY_RUN=1 CHECKPOINT_DIR="${TARGET}"; checkpoint_set "disks" 2>/dev/null )
assert_eq "próba na sucho ich nie rusza" "czas zgubione pliki" "$(cat "${SKIPPED_LOG}")"
CHECKPOINT_DIR="${TARGET}"; DRY_RUN=0 checkpoint_set "pkg_install" 2>/dev/null; DRY_RUN=0 checkpoint_set "chroot" 2>/dev/null
assert_eq "z punktem kontrolnym są na dysku, raz" "czas zgubione pliki" "$(cat "${MOUNTPOINT}/var/log/slackware-installer-skipped.log")"
assert_eq "…więc po wznowieniu trafią do podsumowania" "" "$(cat "${SKIPPED_LOG}")"

echo "=== Dane trafiają na dysk przed punktem kontrolnym ==="
# Punkt, który przeżył odcięcie zasilania bez swoich danych, każe pominąć fazę z pustymi plikami
out=$( CHECKPOINT_DIR="${T}/sync"
       sync() { echo "sync $1 $([[ -e "${CHECKPOINT_DIR}/users" ]] && echo po || echo przed)"; }
       checkpoint_set users 2>/dev/null )
assert_eq "najpierw sync tego systemu plików" "sync -f przed" "${out}"

finish
