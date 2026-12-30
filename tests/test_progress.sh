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
        MODE="$1" RESUME_FOUND_PARTITION="$3" ROOT_PARTITION="$4" ESP_PARTITION=/dev/x1
        TARGET_DISK=$(partition_to_disk "${4:-/dev/x}")   # cel leży na wybranym dysku
        local mounts="$5" klawisz="$6" p
        DRY_RUN=0 NON_INTERACTIVE="${BEZ_OBSLUGI:-0}" LUKS_ENABLED="${SZYFR:-no}" LUKS_PARTITION=/dev/x2 _LUKS_PASSPHRASE="${Z_WEJSCIA:-}"
        luks_open_for_resume() { [[ "${SZYFR:-no}" != yes ]] || _LUKS_PASSPHRASE="stare haslo"; }
        if [[ -z "${Z_WEJSCIA:-}" ]]; then luks_prompt_passphrase() { _slad "nowe-haslo"; _LUKS_PASSPHRASE="nowe haslo"; }; fi
        luks_ensure_keyfile() { [[ "${SZYFR:-no}" != yes ]] || _slad "klucz:${_LUKS_PASSPHRASE% *}"; }
        rm -rf "${T}/cp" "${MOUNTPOINT}"; mkdir -p "${T}/cp" "${MOUNTPOINT}"; CHECKPOINT_DIR="${T}/cp"
        for p in $2; do touch "${T}/cp/${p}"; done
        : > "${T}/slad"
        _slad() { echo "$1" >> "${T}/slad"; }
        validate_config_gate() { :; }
        disk_execute_plan() { _slad FORMAT; ROOT_PARTITION="${ROOT_PARTITION:-${REAL_DEV}}"; }
        mount_filesystems() { _slad montuj; }
        findmnt() { echo "${ZAMONTOWANE:-${ROOT_PARTITION}}[/@]"; }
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
    ) >/dev/null 2>"${T}/err" || echo "STOP" >> "${T}/slad"
    paste -sd' ' "${T}/slad"
}
PKG="pkg_index pkg_download pkg_verify pkg_install"

echo "=== Nowa instalacja ==="
assert_eq "partycjonuje raz, potem reszta faz" "FORMAT montuj ${PKG} chroot" "$(_go full "" "" "" 1 tak)"

# --install omija kreator, który zwalnia cel. Z obcym systemem pod MOUNTPOINT wybrany dysk
# był formatowany, a pakiety szły na ten drugi (przegląd etapu 7).
_faza_dyskow() {   # <co widać pod celem po montowaniu>
    ( DRY_RUN=0 _KEEP_DISK=0 ROOT_PARTITION="${REAL_DEV}" LUKS_ENABLED=no; Z="${T}/kolejnosc"; : > "${Z}"
      for f in release_other_target disk_execute_plan mount_filesystems luks_ensure_keyfile checkpoint_migrate_to_target _save_config_to_target checkpoint_set; do eval "${f}() { echo ${f} >> '${Z}'; }"; done
      eval "findmnt() { echo '$1'; }"
      _execute_phase disks opis ) >/dev/null 2>"${T}/err" || echo STOP >> "${T}/kolejnosc"
    paste -sd' ' "${T}/kolejnosc"
}
assert_eq "najpierw zwalnia cel, potem partycjonuje" \
    "release_other_target disk_execute_plan mount_filesystems luks_ensure_keyfile checkpoint_migrate_to_target _save_config_to_target checkpoint_set" "$(_faza_dyskow "${REAL_DEV}[/@]")"
assert_eq "pod celem dalej coś obcego: stop, zanim cokolwiek tam trafi" "release_other_target disk_execute_plan mount_filesystems STOP" "$(_faza_dyskow /dev/obcy2)"
assert_contains "…z nazwą" "/dev/obcy2" "$(cat "${T}/err")"

echo "=== --resume nigdy nie partycjonuje ==="
# Pierwsze "montuj" jest przed sprawdzaniem punktów, drugie w fazie disks.
R="${REAL_DEV}"
assert_eq "punkt disks jest" "montuj montuj ${PKG} chroot" "$(_go resume disks "${R}" "${R}" 1 tak)"
assert_eq "punktu disks brakuje, ale dane znalezione na dysku" "montuj montuj ${PKG} chroot" "$(_go resume users "${R}" "${R}" 1 tak)"
assert_eq "partycja nie daje się zamontować: stop" "montuj STOP" "$(_go resume "disks pkg_install users" "${R}" "${R}" 0 tak)"
assert_contains "…z powodem" "cannot be mounted" "$(cat "${T}/err")"
# Skasowane punkty kazałyby przejść wszystkie fazy od nowa na gotowym systemie.
assert_eq "…i bez kasowania punktów kontrolnych" "disks,pkg_install,users" "$(command ls "${T}/cp" | paste -sd, -)"
DRUGI=$(lsblk -dnpo NAME 2>/dev/null | sed -n 2p); : "${DRUGI:=/dev/null}"
assert_eq "zamontowane jest co innego niż w konfiguracji: stop" "montuj STOP" "$(ZAMONTOWANE="${DRUGI}" _go install disks "" "${R}" 1 tak)"
assert_contains "…z obu nazwami i wyjściem" "umount -R" "$(cat "${T}/err")"
assert_eq "konfiguracja bez partycji, cel nadal zamontowany: stop" "STOP" "$(ZAMONTOWANE="${R}" _go install disks "" "" 1 tak | sed 's/montuj //')"
assert_eq "partycji nie ma (inna nazwa po restarcie): stop" "STOP" "$(_go resume disks /dev/nie-ma2 /dev/nie-ma2 1 tak)"
assert_contains "…z powodem" "cannot be mounted" "$(cat "${T}/err")"
assert_eq "…także bez punktu disks" "STOP" "$(_go resume users /dev/nie-ma2 /dev/nie-ma2 1 tak)"

echo "=== Ponowione --install w tej samej sesji ==="
assert_eq "wznów: bez partycjonowania" "montuj montuj ${PKG} chroot" "$(_go install disks "" "${R}" 1 tak)"
assert_eq "wznów, a dysk się nie montuje: stop" "montuj STOP" "$(_go install disks "" "${R}" 0 tak)"
assert_eq "przerwane przed partycjonowaniem: partycjonuje" "FORMAT montuj ${PKG} chroot" "$(_go install preflight "" "" 1 tak)"

echo "=== Zacznij od nowa ==="
assert_eq "--install: samo No nie wystarcza" "montuj STOP" "$(_go install disks "" "${R}" 1 nie)"
assert_contains "…z powodem" "Nothing was changed" "$(cat "${T}/err")"
assert_eq "--install: No i ERASE partycjonuje" "montuj FORMAT montuj ${PKG} chroot" "$(_go install disks "" "${R}" 1 nie+ERASE)"
assert_eq "--resume: nawet z ERASE, od nowa tylko przez kreator" "montuj STOP" "$(_go resume disks "${R}" "${R}" 1 nie+ERASE)"

echo "=== LUKS: nowy kontener nigdy nie dostaje hasła starego ==="
export SZYFR=yes
assert_eq "nowa instalacja: pytanie, format, potem klucz" "nowe-haslo FORMAT montuj klucz:nowe ${PKG} chroot" "$(_go full "" "" "" 1 tak)"
assert_eq "wznowienie: stare hasło, klucz sprawdzony przed fazami" "montuj klucz:stare montuj ${PKG} chroot" "$(_go resume disks "${R}" "${R}" 1 tak)"
assert_eq "od nowa na tym samym dysku: pyta o nowe" "montuj nowe-haslo FORMAT montuj klucz:nowe ${PKG} chroot" "$(_go install disks "" "${R}" 1 nie+ERASE)"
# Tu działa prawdziwe luks_prompt_passphrase: hasło ze stdin sprawdzone, zanim ruszy dysk
assert_eq "--passphrase-stdin z hasłem, którego GRUB nie przeczyta: stop przed formatem" "STOP" "$(BEZ_OBSLUGI=1 Z_WEJSCIA="złe hasło 1" _go full "" "" "" 1 tak)"
assert_contains "…z powodem" "GRUB cannot read" "$(cat "${T}/err")"
assert_eq "…z dobrym: instaluje bez pytań" "FORMAT montuj klucz:dobre ${PKG} chroot" "$(BEZ_OBSLUGI=1 Z_WEJSCIA="dobre haslo" _go full "" "" "" 1 tak)"
unset SZYFR
_LUKS_PASSPHRASE=stare; NON_INTERACTIVE=0 luks_forget_passphrase
assert_eq "kreator zaczyna bez hasła w pamięci" "[] 1" "[${_LUKS_PASSPHRASE}] $(sed -n '/^run_configuration_wizard/,/^}/p' "${SCRIPT_DIR}/install.sh" | grep -c luks_forget_passphrase)"

echo "=== Hasło LUKS przed przekierowaniem ekranu do logu ==="
# whiptail rysuje na stderr; pytanie zadane w trakcie faz szło do pliku.
out=$( ( MODE=install LUKS_ENABLED=yes DRY_RUN=0 TARGET_DISK=/dev/x CHECKPOINT_DIR="${T}/pusty" MOUNTPOINT="${T}/pusty2"
         unset _LUKS_PASSPHRASE
         validate_config_gate() { :; }; dialog_infobox() { :; }
         luks_prompt_passphrase() { echo "PYTANIE" >&2; return 1; }
         screen_progress ) 2>&1 || true )
assert_contains "pytanie trafia na ekran" "PYTANIE" "${out}"
assert_contains "bez hasła nie zaczyna" "no passphrase was given" "${out}"

echo "=== Próba na sucho nie mówi, że zainstalowała ==="
rm -rf "${MOUNTPOINT}"   # po poprzednich próbach są tam punkty kontrolne
out=$( ( MODE=full NON_INTERACTIVE=0 CHECKPOINT_DIR="${T}/sucho" TARGET_DISK=/dev/x FILESYSTEM=btrfs LUKS_ENABLED=no SWAP_TYPE=zram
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

echo "=== Sieć Wi-Fi przeżywa odcięcie prądu ==="
export WIFI_PROFILE_STAGE="${T}/wifi.nmconnection"; echo "psk=tajne" > "${WIFI_PROFILE_STAGE}"
( DRY_RUN=0; mountpoint() { return 0; }; _save_config_to_target ) 2>/dev/null
assert_eq "profil leży obok konfiguracji, tylko dla roota" "psk=tajne rw-------" "$(cat "${MOUNTPOINT}${WIFI_ON_TARGET}") $(file_mode "${MOUNTPOINT}${WIFI_ON_TARGET}")"
mkdir -p "${MOUNTPOINT}${CHECKPOINT_DIR_SUFFIX}"; touch "${MOUNTPOINT}${CHECKPOINT_DIR_SUFFIX}/disks"
_wroc() { ( CHECKPOINT_DIR="${T}/wroc"; CONFIG_FILE="${T}/wroc.conf"; _copy_resume_data "${MOUNTPOINT}" ) >/dev/null 2>&1; cat "${WIFI_PROFILE_STAGE}"; }
rm "${WIFI_PROFILE_STAGE}"
assert_eq "--resume przynosi go z powrotem" "psk=tajne" "$(_wroc)"
echo "psk=nowe" > "${WIFI_PROFILE_STAGE}"
assert_eq "…ale nie nadpisuje sieci ustawionej przed chwilą" "psk=nowe" "$(_wroc)"

echo "=== Przerwana instalacja na INNYM dysku wciąż zamontowana ==="
# _inny <źródło pod celem> <partycja pod mapperem> <czy daje się odmontować: tak|nie>
_inny() {
    ( DRY_RUN=0 TARGET_DISK=/dev/x PROC_MOUNTS="${T}/mounts" MOUNTPOINT=/cel ZRODLO="$1" POD="$2" DA="$3"
      # /home i /cel2 są na tym samym dysku co stary cel: to może być działający system
      printf '%s\n' "/dev/y3 /home ext4" "/dev/y4 /cel2 ext4" "x /cel btrfs" "x /cel/home btrfs" "/dev/y1 /cel/boot/efi vfat" > "${T}/mounts"
      rm -f "${T}/odmontowane"
      findmnt() { echo "${ZRODLO}"; }
      mountpoint() { [[ ! -e "${T}/odmontowane" ]]; }
      umount() { echo "umount ${*: -1}"; if [[ "${DA}" == tak ]]; then touch "${T}/odmontowane"; fi; }
      cryptsetup() { if [[ "$1" == status ]]; then echo "  device:  ${POD}"; else echo "$*"; fi; }
      swap_is_active() { return 1; }
      release_other_target && echo "dalej ${TARGET_DISK}" ) 2>"${T}/err" | paste -sd'|' - || true
}
CEL="umount /cel/home|umount /cel/boot/efi|umount /cel"
assert_eq "zwykła partycja innego dysku: odmontowany tylko cel, nie /home" "${CEL}|dalej /dev/x" "$(_inny "/dev/y2[/@]" "" tak)"
assert_eq "kontener LUKS na innym dysku: potem zamknięty" "${CEL}|luksClose cryptroot|dalej /dev/x" "$(_inny "/dev/mapper/cryptroot[/@]" /dev/y2 tak)"
assert_eq "ten sam dysk: nic do zwolnienia" "dalej /dev/x" "$(_inny "/dev/x2[/@]" "" tak)"
assert_eq "ten sam dysk pod LUKS: też" "dalej /dev/x" "$(_inny "/dev/mapper/cryptroot[/@]" /dev/x2 tak)"
assert_eq "nie daje się zwolnić: stop" "${CEL}" "$(_inny "/dev/y2[/@]" "" nie)"
assert_contains "…z powodem" "Nothing was changed" "$(_inny "/dev/y2[/@]" "" nie >/dev/null; cat "${T}/err")"
# W obu miejscach, które kasują punkty kontrolne: najpierw zwolnij, potem kasuj
for x in "${SCRIPT_DIR}/install.sh" "${TUI_DIR}/progress.sh"; do
    assert_eq "punkty innego dysku nie giną (${x##*/})" "release_other_target checkpoint_clear" \
        "$(grep -oE '^ +(release_other_target|checkpoint_clear)$' "${x}" | head -2 | tr -s ' ' | paste -sd' ' - | sed 's/^ //; s/  */ /g')"
done

echo "=== Próba na sucho nie zostawia otwartego dysku ==="
out=$( DRY_RUN=1 LUKS_ENABLED=yes LUKS_PARTITION="${REAL_DEV}" LUKS_NAME=slackware-test-brak LUKS_ALLOW_DISCARDS=yes _LUKS_PASSPHRASE=x
       cryptsetup() { cat >/dev/null; }
       luks_open_for_resume >/dev/null 2>&1; echo "${_DRY_LUKS_OPENED:-}"; DRY_RUN=0 _DRY_LUKS_OPENED=""
       luks_open_for_resume >/dev/null 2>&1; echo "[${_DRY_LUKS_OPENED:-}]" )
assert_eq "zapamiętuje, co ma zamknąć; prawdziwa instalacja nie" "slackware-test-brak []" "$(paste -sd' ' - <<< "${out}")"
assert_eq "pułapka wyjścia to zamyka" "1" "$(sed -n '/^cleanup()/,/^}/p' "${SCRIPT_DIR}/install.sh" | grep -c 'luksClose "${_DRY_LUKS_OPENED}"')"
wywolania=$( cryptsetup() { echo "$1"; }; DRY_RUN=1 LUKS_ALLOW_DISCARDS=yes _LUKS_PASSPHRASE=x _luks_catch_up_discards x )
assert_eq "TRIM-u otwartego kontenera nie zmienia" "" "${wywolania}"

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
