#!/usr/bin/env bash
# tests/test_progress.sh — kiedy dysk wolno partycjonować, a kiedy nigdy
#
# Prawdziwy screen_progress; zaślepione są kroki, które dotykają dysku. Każdy
# zostawia ślad, więc widać, czy i w jakiej kolejności by ruszyły.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs
source "${TUI_DIR}/disk_select.sh"
source "${TUI_DIR}/progress.sh"

# Potrzebny jest prawdziwy plik urządzenia, bo kod sprawdza [[ -b ]]. Nic go nie
# otwiera: montowanie i partycjonowanie są zaślepione.
REAL_DEV=$(lsblk -dnpo NAME 2>/dev/null | head -1 || true)
if [[ ! -b "${REAL_DEV}" ]]; then
    echo "POMINIĘTE: brak urządzenia blokowego"; echo "PASSED (pominięte)"; exit 0
fi

# _go <tryb> <punkty> <znaleziona partycja> <root> <czy montowanie działa 0/1> <odpowiedź: tak|nie|nie+ERASE>
_go() {
    (
        MODE="$1" RESUME_FOUND_PARTITION="$3" ROOT_PARTITION="$4" ESP_PARTITION=/dev/x1 TARGET_DISK=/dev/x
        local mounts="$5" klawisz="$6" p
        DRY_RUN=0 NON_INTERACTIVE=0 LUKS_ENABLED=no
        rm -rf "${T}/cp" "${MOUNTPOINT}"; mkdir -p "${T}/cp" "${MOUNTPOINT}"; CHECKPOINT_DIR="${T}/cp"
        for p in $2; do touch "${T}/cp/${p}"; done
        : > "${T}/slad"
        _slad() { echo "$1" >> "${T}/slad"; }
        validate_config_gate() { :; }
        disk_execute_plan() { _slad FORMAT; }
        mount_filesystems() { _slad montuj; }
        mountpoint() { [[ "${mounts}" == "1" ]] && grep -q montuj "${T}/slad"; }
        preflight_checks() { :; }
        run_step() { _slad "$1"; }
        _run_chroot_with_live_output() { _slad chroot; }
        disk_contents() { echo "/dev/x1: 1T"; }
        dialog_infobox() { :; }
        dialog_msgbox() { :; }
        dialog_yesno() { [[ "${klawisz}" == tak ]]; }
        dialog_inputbox() { [[ "${klawisz}" == *ERASE ]] && echo ERASE || echo ""; }
        screen_progress || _slad "kod $?"
    ) >/dev/null 2>&1 || echo "STOP" >> "${T}/slad"
    uniq "${T}/slad" | paste -sd' ' -
}
PKG="pkg_index pkg_download pkg_verify pkg_install"

echo "=== Nowa instalacja ==="
assert_eq "partycjonuje raz, potem reszta faz" "FORMAT montuj ${PKG} chroot" "$(_go full "" "" "" 1 tak)"

echo "=== --resume nigdy nie partycjonuje ==="
R="${REAL_DEV}"
assert_eq "punkt disks jest" "montuj ${PKG} chroot" "$(_go resume disks "${R}" "${R}" 1 tak)"
assert_eq "punktu disks brakuje, ale dane znalezione na dysku" "montuj ${PKG} chroot" "$(_go resume users "${R}" "${R}" 1 tak)"
assert_not_contains "partycja nie daje się zamontować" "FORMAT" "$(_go resume disks "${R}" "${R}" 0 tak)"
assert_eq "partycji nie ma (inna nazwa po restarcie)" "STOP" "$(_go resume disks /dev/nie-ma2 /dev/nie-ma2 1 tak)"
assert_eq "…także bez punktu disks" "STOP" "$(_go resume users /dev/nie-ma2 /dev/nie-ma2 1 tak)"

echo "=== Ponowione --install w tej samej sesji ==="
assert_eq "wznów: bez partycjonowania" "montuj ${PKG} chroot" "$(_go install disks "" "${R}" 1 tak)"
assert_not_contains "wznów, a dysk się nie montuje: nadal bez partycjonowania" "FORMAT" "$(_go install disks "" "${R}" 0 tak)"
assert_eq "przerwane przed partycjonowaniem: partycjonuje" "FORMAT montuj ${PKG} chroot" "$(_go install preflight "" "" 1 tak)"

echo "=== Zacznij od nowa wymaga ERASE ==="
assert_not_contains "samo No nie wystarcza" "FORMAT" "$(_go install disks "" "${R}" 1 nie)"
assert_contains "No i ERASE: partycjonuje" "FORMAT" "$(_go install disks "" "${R}" 1 nie+ERASE)"

echo "=== Próba na sucho nie mówi, że zainstalowała ==="
rm -rf "${MOUNTPOINT}"   # po poprzednich próbach są tam punkty kontrolne
out=$( ( MODE=full CHECKPOINT_DIR="${T}/sucho" TARGET_DISK=/dev/x FILESYSTEM=btrfs LUKS_ENABLED=no SWAP_TYPE=zram
         validate_config_gate() { :; }; preflight_checks() { :; }; run_step() { :; }; run_chroot_phase() { :; }
         sleep() { :; }; dialog_infobox() { :; }; dialog_msgbox() { echo "OKNO $1: $2"; }
         screen_progress ) 2>/dev/null )
assert_contains "mówi, że nic się nie zmieniło" "no disk was changed" "${out}"
assert_not_contains "nie mówi o udanej instalacji" "successfully installed" "${out}"

echo "=== Konfiguracja z partycjami zapisana też lokalnie ==="
( DRY_RUN=0 ROOT_PARTITION=/dev/sda2 MOUNTPOINT="${T}/nie-ma"; _save_config_to_target ) 2>/dev/null
assert_eq "drugie --install zna partycje" "1" "$(grep -c "^ROOT_PARTITION='/dev/sda2'" "${CONFIG_FILE}")"

( DRY_RUN=0 CONFIG_FILE="${T}/moja nazwa.conf" HOSTNAME=proba; mkdir -p "${MOUNTPOINT}${TARGET_STATE_DIR}"
  mountpoint() { return 0; }; _save_config_to_target ) 2>/dev/null
assert_eq "przy --config z inną nazwą kopia na dysku leży tam, gdzie szuka jej --resume" "1" \
    "$(grep -c "^HOSTNAME='proba'" "${MOUNTPOINT}${CONFIG_ON_TARGET}" || true)"

echo "=== Otwarty kontener LUKS o tej samej nazwie ==="
_open() { ( DRY_RUN=0 LUKS_ENABLED=yes LUKS_PARTITION="${REAL_DEV}" LUKS_NAME="$1"
            eval "cryptsetup() { [[ \"\$1\" == status ]] && echo '  device:  $2'; return 0; }"
            luks_open_for_resume ) >/dev/null 2>&1 && echo ok || echo stop; }
DM=$(find /dev/mapper -type l -o -type b 2>/dev/null | head -1 || true)
if [[ -b "${DM}" ]]; then
    assert_eq "na naszej partycji: przyjęty" "ok" "$(_open "${DM##*/}" "${REAL_DEV}")"
    assert_eq "na innym dysku: odrzucony" "stop" "$(_open "${DM##*/}" /dev/inny2)"
else
    echo "  POMINIĘTE: brak otwartego urządzenia dm na tej maszynie"
fi

finish
