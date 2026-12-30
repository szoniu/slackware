#!/usr/bin/env bash
# tests/test_preset_wizard.sh — kreator po wczytaniu presetu (void#35, void#41).
#
# Usterki, które wychodziły dopiero przy klawiaturze: przeskok mijał ekran
# haseł, zapis presetu zapętlał się z podsumowaniem, a samo przejście przez
# ekrany klawiszem Enter kasowało to, co przyniósł preset. Ekrany i run_wizard
# są prawdziwe; zaślepione są tylko okna dialogowe.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs
source "${DATA_DIR}/mirrors.sh"
for s in preset_load preset_save filesystem_select swap_config network_config locale_config user_config disk_select; do
    source "${TUI_DIR}/${s}.sh"
done

# ---------------------------------------------------------------------------
echo "=== Przeskok presetu: ekran haseł, gdy brakuje konta ==="

# _walk <kolejne kody ekranów "ekran=kod"...> — prawdziwy run_wizard na
# atrapach ekranów z listy z install.sh. Wypisuje odwiedzone ekrany.
_walk() {
    (
        local -a order
        read -ra order <<< "$(sed -n '/register_wizard_screens \\/,/screen_summary/p' \
            "${SCRIPT_DIR}/install.sh" | tr -d '\\' | tr '\n' ' ' | sed 's/register_wizard_screens//')"
        declare -A RC=()
        local pair s
        for pair in "$@"; do RC["${pair%%=*}"]="${pair#*=}"; done
        _visit() {
            VISITED+=("${1#screen_}")
            # Kod jednorazowy: drugi raz ten sam ekran idzie dalej.
            local rc="${RC[$1]:-0}"
            RC["$1"]=0
            return "${rc}"
        }
        VISITED=()
        for s in "${order[@]}"; do eval "${s}() { _visit ${s}; }"; done
        register_wizard_screens "${order[@]}"
        run_wizard >/dev/null 2>&1
        # Do disk_select włącznie droga jest zawsze ta sama — liczy się reszta.
        local out="${VISITED[*]}"
        echo "${out#*disk_select}"
    )
}

export _PRESET_SKIP_TO_USER=1
export USERNAME="jan" ROOT_PASSWORD_HASH='$6$a$b' USER_PASSWORD_HASH='$6$c$d'
assert_eq "komplet w presecie: prosto na podsumowanie" " summary" "$(_walk)"

for _missing in USERNAME ROOT_PASSWORD_HASH USER_PASSWORD_HASH; do
    assert_eq "brak ${_missing}: hasła, potem podsumowanie" " user_config summary" \
        "$(unset "${_missing}"; _walk)"
done

assert_eq "Wstecz z ekranu haseł: dalej już przegląd, bez przeskoku" \
    " user_config locale_config user_config preset_save summary" \
    "$(unset ROOT_PASSWORD_HASH; _walk screen_user_config=1)"

# Droga wstecz nie może zależeć od Esc na ekranie zapisu presetu: whiptail go
# nie obsługuje, a No prowadziło z powrotem na te same błędy.
assert_eq 'Wstecz z podsumowania omija zapis presetu' \
    " summary user_config preset_save summary" "$(_walk screen_summary=1)"

assert_eq "bez przeskoku kreator idzie przez wszystkie ekrany" "filesystem_select" \
    "$(unset _PRESET_SKIP_TO_USER; _walk | awk '{print $1}')"

# Zgoda na przeskok, powrót do ekranu presetu i „zacznij od nowa”: stara flaga
# nie może przeskoczyć świeżej konfiguracji.
dialog_menu() { echo "skip"; }
_PRESET_SKIP_TO_USER=1
screen_preset_load >/dev/null 2>&1 || true
assert_eq 'Start fresh kasuje wcześniejszą zgodę na przeskok' "0" "${_PRESET_SKIP_TO_USER:-0}"
unset -f dialog_menu
unset _PRESET_SKIP_TO_USER

# ---------------------------------------------------------------------------
echo '=== Zapis presetu: Esc cofa, No idzie dalej ==='

dialog_msgbox() { :; }
eval "_prawdziwy_$(declare -f preset_export)"
preset_export() { EXPORTED+=("[$1]"); }

# _save <kod dialog_yesno> <kod inputbox> <ścieżka> — kod ekranu i zapisane pliki
_save() {
    local yn="$1" in_rc="$2" path="$3" rc=0
    EXPORTED=()
    dialog_yesno() { return "${yn}"; }
    dialog_inputbox() { [[ "${in_rc}" -eq 0 ]] || return "${in_rc}"; echo "${path}"; }
    screen_preset_save >/dev/null 2>&1 || rc=$?
    echo "${rc}:${EXPORTED[*]:-}"
}
assert_eq "No: dalej, bez zapisu"               "${TUI_NEXT}:"       "$(_save 1 0 /x)"
assert_eq "Esc w gumie (128): wstecz"           "${TUI_BACK}:"       "$(_save 128 0 /x)"
assert_eq "Esc w dialog/whiptail (255): wstecz" "${TUI_BACK}:"       "$(_save 255 0 /x)"
assert_eq "Esc w polu ścieżki: wstecz"          "${TUI_BACK}:"       "$(_save 0 1 /x)"
assert_eq "pusta ścieżka: dalej, bez zapisu"    "${TUI_NEXT}:"       "$(_save 0 0 "")"
assert_eq "Yes i ścieżka: zapis i dalej"        "${TUI_NEXT}:[/x.conf]" "$(_save 0 0 /x.conf)"

# Nieudany zapis: komunikat, pytanie o ścieżkę jeszcze raz, żadnego "Preset Saved".
out=$( eval "$(declare -f _prawdziwy_preset_export | sed '1s/_prawdziwy_//')"
       n="${T}/proby"; echo 0 > "${n}"
       dialog_yesno() { return 0; }
       dialog_msgbox() { echo "OKNO: $1"; }
       dialog_inputbox() { local i; i=$(<"${n}"); echo $(( i + 1 )) > "${n}"; [[ ${i} -eq 0 ]] && echo /proc/nie/ma.conf || echo "${T}/udany.conf"; }
       screen_preset_save 2>/dev/null )
assert_eq "zapis do złej ścieżki nie udaje sukcesu" "OKNO: Preset NOT Saved
OKNO: Preset Saved" "${out}"
assert_true "za drugim razem plik jest" test -s "${T}/udany.conf"

# ---------------------------------------------------------------------------
echo "=== Samo Enter na każdym ekranie niczego nie gubi (void#35, void#41) ==="

# Użytkownik wciska tylko Enter: menu oddaje pierwszą pozycję, listy to, co było
# zaznaczone, pole tekstowe swoją podpowiedź, a pytanie to, na czym stoi kursor.
dialog_menu() { shift; echo "$1"; }
dialog_checklist() {
    shift
    local -a on=()
    while [[ $# -gt 0 ]]; do [[ "$3" == "on" ]] && on+=("$1"); shift 3; done
    echo "${on[*]:-}"
}
dialog_radiolist() {
    shift
    while [[ $# -gt 0 ]]; do [[ "$3" == "on" ]] && echo "$1"; shift 3; done
    return 0
}
dialog_inputbox() { echo "${3:-}"; }
dialog_yesno() { [[ "${3:-}" != "defaultno" ]]; }
luks_prompt_passphrase() { _LUKS_PASSPHRASE=x; }
_disk_is_rotational() { return 1; }

SCREENS=(filesystem_select swap_config network_config locale_config)
_enter_all() {
    local s
    for s in "${SCREENS[@]}"; do "screen_${s}" >/dev/null 2>&1 || echo "ekran ${s} cofnął"; done
}
WATCH=(FILESYSTEM BTRFS_SUBVOLUMES ENABLE_SNAPSHOTS LUKS_ENABLED LUKS_ALLOW_DISCARDS SWAP_TYPE SWAP_SIZE_MIB HIBERNATION
       HOSTNAME MIRROR_URL TIMEZONE LOCALE KEYMAP)
_state() { local v; for v in "${WATCH[@]}"; do echo "${v}=${!v-brak}"; done; }

export PROC_MEMINFO="${T}/meminfo"; echo "MemTotal: 1024000 kB" > "${PROC_MEMINFO}"    # 1000 MiB
# Każda wartość inna niż domyślna i, gdzie się da, spoza listy na ekranie.
cat > "${T}/wlasny.conf" <<'CONF'
FILESYSTEM='btrfs'
BTRFS_SUBVOLUMES='@:/:@home:/home:@srv:/srv'
ENABLE_SNAPSHOTS='no'
LUKS_ENABLED='yes'
LUKS_ALLOW_DISCARDS='yes'
SWAP_TYPE='file'
SWAP_SIZE_MIB='1234'
HIBERNATION='yes'
HOSTNAME='moj-host'
MIRROR_URL='https://lustro.example/slackware'
TIMEZONE='Asia/Tokyo'
LOCALE='nl_NL.UTF-8'
KEYMAP='dvorak'
CONF
for v in "${WATCH[@]}"; do unset "${v}"; done
preset_import "${T}/wlasny.conf" 2>/dev/null
before=$(_state)
assert_eq "preset z wartościami spoza list: ekrany nic nie cofają" "" "$(_enter_all)"
_enter_all
assert_eq "…i nic nie zmieniają" "${before}" "$(_state)"

printf "FILESYSTEM='btrfs'\nLOCALE='pl_PL.UTF-8'\nKEYMAP='pl'\nMIRROR_URL='https://ftp.slackware.pl/pub/slackware'\nSWAP_TYPE='zram'\nLUKS_ENABLED='no'\n" > "${T}/pl.conf"
for v in "${WATCH[@]}"; do unset "${v}"; done
preset_import "${T}/pl.conf" 2>/dev/null
_enter_all
assert_eq "wartości z środka listy zostają" "pl_PL.UTF-8 pl https://ftp.slackware.pl/pub/slackware" "${LOCALE} ${KEYMAP} ${MIRROR_URL}"
assert_eq "wyłączone szyfrowanie zostaje wyłączone" "no" "${LUKS_ENABLED}"

for v in "${WATCH[@]}"; do unset "${v}"; done
_enter_all
assert_eq "bez presetu: btrfs, układ domyślny, migawki, LUKS, zram" \
    "btrfs ${BTRFS_DEFAULT_SUBVOLUMES} yes yes zram" \
    "${FILESYSTEM} ${BTRFS_SUBVOLUMES} ${ENABLE_SNAPSHOTS} ${LUKS_ENABLED} ${SWAP_TYPE}"
assert_eq "wybór bez kodu: podsumowanie odsyła do wyboru, zanim zapyta o skasowanie dysku" "1 Not Available Yet" \
    "$( source "${TUI_DIR}/summary.sh"; DRY_RUN=0 MODE=full; validate_config() { :; }; missing_phase_functions() { echo "x_build (x, stage 9)"; }
        dialog_msgbox() { echo "$1" >> "${T}/okna"; }; dialog_inputbox() { echo ERASE >> "${T}/okna"; echo YES; }
        rc=0; screen_summary >/dev/null 2>&1 || rc=$?; echo "${rc} $(paste -sd, "${T}/okna")" )"
# _podsum <DRY_RUN> <MODE> — tytuł pierwszego okna podsumowania
_podsum() { ( source "${TUI_DIR}/summary.sh"; DRY_RUN="$1" MODE="$2"; validate_config() { :; }; missing_phase_functions() { echo x; }
              dialog_msgbox() { echo "$1" >&3; exit 0; }; screen_summary >/dev/null 2>&1 ) 3>&1; }
assert_eq "…ale --configure i próbę na sucho da się skończyć" "Installation Summary Installation Summary" "$(_podsum 0 configure) $(_podsum 1 full)"
_powitanie() { ( source "${TUI_DIR}/welcome.sh"; FORCE="$1"
                 is_supported_arch() { :; }; is_efi_32bit() { return 1; }; is_root() { :; }; is_efi() { :; }; has_network() { :; }
                 eval "is_secure_boot() { return $2; }"; dialog_msgbox() { printf '%s\n' "$2" >&3; }; dialog_yesno() { :; }
                 rc=0; screen_welcome >/dev/null 2>&1 || rc=$?; echo "kod ${rc}" >&3 ) 3>&1; }
out=$(_powitanie 0 0)
assert_contains "Secure Boot: ekran powitalny mówi o nim" "Secure Boot is on" "${out}"
assert_contains "…i kończy kreator, zanim zacznie" "kod ${TUI_ABORT}" "${out}"
assert_contains "…chyba że --force" "kod ${TUI_NEXT}" "$(_powitanie 1 0)"
assert_not_contains "bez Secure Boot ani słowa o błędzie" "Secure Boot is on" "$(_powitanie 0 1)"
USERNAME=jan ROOT_PASSWORD_HASH=x USER_PASSWORD_HASH=x TARGET_DISK=/dev/sda
assert_eq "domyślne odpowiedzi dają konfigurację, którą walidacja przyjmuje" "" "$(validate_config || true)"

FILESYSTEM=ext4
screen_filesystem_select >/dev/null 2>&1
FILESYSTEM=btrfs
screen_filesystem_select >/dev/null 2>&1
assert_eq "ext4, powrót i btrfs: znów układ domyślny, nie pusty" "${BTRFS_DEFAULT_SUBVOLUMES}" "${BTRFS_SUBVOLUMES}"

# _migawki <odpowiedź na pytanie o migawki> — Enter na liście zostawia to, co domyślne
_migawki() { ( FILESYSTEM=btrfs LUKS_ENABLED=no; BTRFS_SUBVOLUMES="${BTRFS_DEFAULT_SUBVOLUMES}"; ODP="$1"
               _screen_btrfs_layout() { :; }; _screen_luks_prompt() { :; }
               dialog_yesno() { case "$1:${ODP}:${3:-}" in *Snapshots:esc:*) return 128 ;; *Snapshots:enter:defaultno) return 1 ;; esac; return 0; }
               eval "${2:-}"; rc=0; screen_filesystem_select >/dev/null 2>&1 || rc=$?; echo "${rc} ${ENABLE_SNAPSHOTS:-brak}" ); }
assert_eq "Esc przy migawkach cofa, a nie wyłącza" "1 yes" "$(ENABLE_SNAPSHOTS=yes _migawki esc)"
assert_eq "ext4 po drodze to nie odpowiedź 'nie': Enter dalej daje migawki" "0 yes" \
    "$(unset ENABLE_SNAPSHOTS; _migawki enter 'FILESYSTEM=ext4; screen_filesystem_select >/dev/null 2>&1; FILESYSTEM=btrfs; BTRFS_SUBVOLUMES="${BTRFS_DEFAULT_SUBVOLUMES}"')"
assert_eq "…ale świadome 'nie' zostaje" "0 no" "$(ENABLE_SNAPSHOTS=no _migawki enter)"

echo "=== Ostatnie pytanie przed skasowaniem dysku ==="
_zgoda() { ( source "${TUI_DIR}/summary.sh"; ODP="$1" DIALOG_CMD=gum; validate_config() { :; }; missing_phase_functions() { :; }; disk_contents() { :; }
             dialog_msgbox() { :; }; dialog_inputbox() { echo "${ODP}"; }; dialog_gauge() { cat >/dev/null; }; sleep() { :; }
             rc=0; screen_summary >/dev/null 2>&1 || rc=$?; echo "${rc}" ); }
assert_eq "YES: dalej" "${TUI_NEXT}" "$(_zgoda YES)"
for odp in "" yes Y "YES " NO; do assert_eq "'${odp}' to nie zgoda" "${TUI_BACK}" "$(_zgoda "${odp}")"; done

echo "=== Rozmyślenie się po wczytaniu presetu ==="
printf "PACKAGE_SET='minimal'\nLUKS_VARIANT='luks1'\nFILESYSTEM='xfs'\n" > "${T}/obcy.conf"
out=$( unset PACKAGE_SET LUKS_VARIANT; TARGET_DISK=/dev/sda GPU_VENDOR=intel
       dialog_menu() { echo file; }; dialog_inputbox() { echo "${T}/obcy.conf"; }; dialog_yesno() { return 1; }
       screen_preset_load >/dev/null 2>&1; echo "${PACKAGE_SET:-brak} ${LUKS_VARIANT:-brak}"
       dialog_menu() { echo skip; }; screen_preset_load >/dev/null 2>&1
       echo "${PACKAGE_SET:-brak} ${LUKS_VARIANT:-brak} ${TARGET_DISK} ${GPU_VENDOR}" )
assert_eq "'od nowa' zapomina preset, a wykryty sprzęt zostaje" "minimal luks1|brak brak /dev/sda intel" "$(paste -sd'|' - <<< "${out}")"
out=$( HOSTNAME=moja; dialog_menu() { echo skip; }; screen_preset_load >/dev/null 2>&1; echo "${HOSTNAME:-brak}" )
assert_eq "bez presetu 'od nowa' nie kasuje tego, co już wpisane" "moja" "${out}"

out=$( FILESYSTEM=btrfs LUKS_ENABLED=yes LUKS_ALLOW_DISCARDS=yes; luks_prompt_passphrase() { return 1; }
       rc=0; screen_filesystem_select >/dev/null 2>&1 || rc=$?; echo "${rc} ${LUKS_ENABLED} ${LUKS_ALLOW_DISCARDS}" )
assert_eq "Esc przy haśle cofa, ale nie wyłącza szyfrowania na następny raz" "1 yes yes" "${out}"

SWAP_TYPE=partition LUKS_ENABLED=yes ENABLE_SNAPSHOTS=yes
screen_swap_config >/dev/null 2>&1
assert_eq "przy LUKS jawna partycja wymiany nie jest proponowana" "zram" "${SWAP_TYPE}"

# ---------------------------------------------------------------------------
echo "=== Wybór dysku: ERASE, gdy cokolwiek na nim jest ==="
AVAILABLE_DISKS=("sda|1T|Dysk Testowy|sata")
_disk() {   # <zawartość> <odpowiedź na ERASE>
    ( unset TARGET_DISK; ESP_PARTITION=/dev/stara1 PARTITION_SCHEME=dual-boot
      eval "disk_contents() { printf '%s' '$1'; }"
      eval "dialog_inputbox() { echo '$2'; }"
      rc=0; screen_disk_select >/dev/null 2>&1 || rc=$?
      echo "${rc} ${TARGET_DISK:-brak} ${PARTITION_SCHEME} [${ESP_PARTITION}]" )
}
assert_eq "pusty dysk: wystarczy zgoda" "0 /dev/sda auto []" "$(_disk '' '')"
assert_eq "niepusty, wpisane ERASE" "0 /dev/sda auto []" "$(_disk '/dev/sda1: 1T' ERASE)"
assert_eq "niepusty, samo Enter: cofa i nie wybiera" "1 brak dual-boot [/dev/stara1]" "$(_disk '/dev/sda1: 1T' '')"
assert_eq "niepusty, erase małymi literami: cofa" "1 brak dual-boot [/dev/stara1]" "$(_disk '/dev/sda1: 1T' erase)"

# ---------------------------------------------------------------------------
echo "=== Konto: grupy z presetu i pełne imię ==="

dialog_passwordbox() { echo "tajne"; }
generate_password_hash() { echo '$6$x$y'; }
dialog_inputbox() { echo "${3:-}"; }

USERNAME="jan" USER_GROUPS="wheel,plugdev" USER_FULLNAME="Jan Kowalski"
screen_user_config >/dev/null 2>&1
assert_eq "grupy z presetu przechodzą przez ekran" "wheel,plugdev" "${USER_GROUPS}"
assert_eq "pełne imię z presetu przechodzi przez ekran" "Jan Kowalski" "${USER_FULLNAME:-}"

unset USER_GROUPS USER_FULLNAME
screen_user_config >/dev/null 2>&1
assert_eq "bez presetu: domyślne grupy" "${DEFAULT_USER_GROUPS}" "${USER_GROUPS}"
assert_eq "pełne imię jest opcjonalne" "" "${USER_FULLNAME:-}"

# Dwukropek rozdziela pola /etc/passwd; useradd go odrzuca, więc ekran pyta
# ponownie, a walidacja łapie ręcznie pisany preset.
echo 0 > "${T}/asked"
dialog_inputbox() {
    [[ "$1" == "Full Name" ]] || { echo "${3:-}"; return 0; }
    local n; n=$(<"${T}/asked"); echo $(( n + 1 )) > "${T}/asked"
    [[ "${n}" -eq 0 ]] && echo "Jan:root" || echo "Jan Kowalski"
}
screen_user_config >/dev/null 2>&1
assert_eq "dwukropek w pełnym imieniu: pytanie wraca" "Jan Kowalski" "${USER_FULLNAME:-}"
assert_eq "USER_FULLNAME zapisuje się w konfiguracji" "1" \
    "$(printf '%s\n' "${CONFIG_VARS[@]}" | grep -cx USER_FULLNAME)"
assert_eq "walidacja odrzuca dwukropek" "1" \
    "$(USER_FULLNAME='a:b' validate_config | grep -c USER_FULLNAME || true)"
assert_eq "walidacja przyjmuje polskie znaki" "0" \
    "$(USER_FULLNAME='Żaneta Łoś' validate_config | grep -c USER_FULLNAME || true)"

# _account <czy konto istnieje 0/1> — polecenia, którymi powstaje konto
_account() {
    (
        CALLS="${T}/acct"; : > "${CALLS}"
        local exists="$1"
        id() { [[ "${exists}" -eq 1 ]]; }
        getent() { :; }
        useradd() { printf '[%s]' useradd "$@" >> "${CALLS}"; }
        usermod() { printf '[%s]' usermod "$@" >> "${CALLS}"; }
        try() { shift; "$@"; }
        _configure_sudo_wheel() { :; }
        _set_password_hash() { :; }
        ROOT_PASSWORD_HASH=x
        export SYS_ROOT="${T}/puste"  # nigdy /etc maszyny, na której działa test
        USER_GROUPS="wheel"
        system_create_users >/dev/null 2>&1
        cat "${CALLS}"
    )
}
USERNAME="jan" USER_FULLNAME="Jan Kowalski"
assert_eq "useradd dostaje pełne imię jako jeden argument" \
    "[useradd][-m][-G][wheel][-s][/bin/bash][-c][Jan Kowalski][jan]" "$(_account 0)"
assert_eq "konto z przerwanej instalacji dostaje imię przez usermod" \
    "[usermod][-G][wheel][-s][/bin/bash][-c][Jan Kowalski][jan]" "$(_account 1)"
USER_FULLNAME=""
assert_eq "bez pełnego imienia: useradd bez -c" \
    "[useradd][-m][-G][wheel][-s][/bin/bash][jan]" "$(_account 0)"

out=$( ( export SYS_ROOT="${T}/puste"; DRY_RUN=1 USERNAME=games ROOT_PASSWORD_HASH=x; id() { [[ "$1" == -u ]] && echo 12; return 0; }
         getent() { :; }; _set_password_hash() { :; }; system_create_users ) 2>&1 ) && rc=0 || rc=$?
assert_eq "konto systemowe o tej nazwie: stop zamiast hasła na koncie bez powłoki" "1" "${rc}"
assert_contains "…z powodem" "system account" "${out}"

# ---------------------------------------------------------------------------
echo "=== Konfiguracja w chroocie ==="

# Kreator zapisuje konfigurację PRZED partycjonowaniem. Chroot musi dostać stan
# po montowaniu, inaczej config_load cofnie rozpoznane @ do pustego układu.
_chroot_layout() {
    (
        CONFIG_FILE="${T}/wizard.conf"
        BTRFS_SUBVOLUMES=""; config_save "${CONFIG_FILE}" >/dev/null 2>&1
        BTRFS_SUBVOLUMES="@:/"
        SCRIPT_DIR="${T}/src"; mkdir -p "${SCRIPT_DIR}"
        touch "${SCRIPT_DIR}/install.sh" "${SCRIPT_DIR}/configure.sh"
        mkdir -p "${SCRIPT_DIR}/lib" "${SCRIPT_DIR}/.git" "${SCRIPT_DIR}/tests"
        MOUNTPOINT="${T}/chroot"; mkdir -p "${MOUNTPOINT}"
        DRY_RUN=0
        copy_installer_to_chroot >/dev/null 2>&1
        unset BTRFS_SUBVOLUMES
        config_load "${MOUNTPOINT}${CHROOT_INSTALLER_DIR}/wizard.conf" >/dev/null 2>&1
        echo "${BTRFS_SUBVOLUMES}"
    )
}
assert_eq "układ rozpoznany przy montowaniu dociera do chroota" "@:/" "$(_chroot_layout)"

assert_eq "kopiowane jest tylko to, co się uruchamia" "configure.sh install.sh lib wizard.conf" \
    "$(command ls -A "${T}/chroot${CHROOT_INSTALLER_DIR}" | paste -sd' ' -)"
assert_eq "konfiguracja w chroocie tylko dla właściciela" "rw-------" \
    "$(file_mode "${T}/chroot${CHROOT_INSTALLER_DIR}/wizard.conf")"

finish
