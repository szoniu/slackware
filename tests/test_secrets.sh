#!/usr/bin/env bash
# tests/test_secrets.sh — hash hasła nie wycieka do logu ani do cudzych oczu.
#
# try() zapisuje do logu całe polecenie, więc hash podany w argumencie lądował
# w logu gotowego systemu, czytelnym dla każdego (gentoo#9).
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants logging utils config system preset

echo "=== Log: tylko dla właściciela ==="
rm -f "${LOG_FILE}"
( umask 022; init_logging >/dev/null 2>&1 )
assert_eq "nowy log ma prawa 600" "rw-------" "$(file_mode "${LOG_FILE}")"
chmod 644 "${LOG_FILE}"
( LOG_APPEND=1; init_logging >/dev/null 2>&1 )
assert_eq "log z przerwanej instalacji też" "rw-------" "$(file_mode "${LOG_FILE}")"

echo "=== Hasła: hash dociera do chpasswd, ale nie do logu ani argumentów ==="
# Zaślepki są programami, nie funkcjami: chpasswd uruchamia osobna powłoka.
# ps w zaślepce widzi argumenty tej powłoki, tak jak zobaczyłby je każdy.
BIN="${T}/bin"; mkdir -p "${BIN}"
cat > "${BIN}/chpasswd" <<'STUB'
#!/usr/bin/env bash
cat >> "${T}/chpasswd.in"
ps -o args= -p "${PPID}" >> "${T}/argv" 2>/dev/null || true
STUB
chmod +x "${BIN}/chpasswd"

ROOT_PASSWORD_HASH='$6$sol$HASHROOTA' USERNAME="jan" USER_PASSWORD_HASH='$6$sol$HASHKONTA' USER_GROUPS="wheel"
(
    export PATH="${BIN}:${PATH}"
    getent() { :; }
    id() { return 1; }
    useradd() { :; }
    _configure_sudo_wheel() { :; }
    echo 'root:$6$x:1::::::' > "${T}/shadow"; SHADOW_FILE="${T}/shadow"
    export SYS_ROOT="${T}/puste"  # nigdy /etc maszyny, na której działa test
    DRY_RUN=0
    system_create_users >/dev/null 2>&1
)
assert_eq "chpasswd dostaje oba konta z hashami" \
    'root:$6$sol$HASHROOTA|jan:$6$sol$HASHKONTA' "$(paste -sd'|' - < "${T}/chpasswd.in")"
assert_eq "w logu nie ma hasha" "0" "$(grep -c 'HASHROOTA\|HASHKONTA' "${LOG_FILE}" || true)"
assert_true "argumenty procesu w ogóle zebrane" test -s "${T}/argv"
assert_eq "w argumentach procesu nie ma hasha" "0" "$(grep -c 'HASHROOTA\|HASHKONTA' "${T}/argv" || true)"
assert_contains "log mówi, czyje hasło ustawiono" "Setting password for jan" "$(cat "${LOG_FILE}")"

echo "=== Preset: bez hashy i tylko dla właściciela (gentoo#9) ==="
FILESYSTEM=btrfs TARGET_DISK=/dev/sda LUKS_PARTITION=/dev/sda2
(
    umask 022
    preset_export "${T}/nowy.conf" >/dev/null 2>&1
    : > "${T}/stary.conf"; chmod 644 "${T}/stary.conf"
    preset_export "${T}/stary.conf" >/dev/null 2>&1
)
assert_eq "nowy preset ma prawa 600" "rw-------" "$(file_mode "${T}/nowy.conf")"
assert_eq "nadpisany preset też" "rw-------" "$(file_mode "${T}/stary.conf")"
assert_eq "żadnego hasha w presecie, także w komentarzu" "0" "$(grep -c 'HASH\|\$6\$' "${T}/nowy.conf" || true)"
assert_eq "ustawienia są" "1" "$(grep -c "^FILESYSTEM='btrfs'" "${T}/nowy.conf")"
assert_eq "dysk tej maszyny nie idzie do presetu" "0" "$(grep -c '/dev/sda' "${T}/nowy.conf" || true)"
config_save "${T}/konf.conf" 2>/dev/null
assert_eq "konfiguracja instalacji hashe ma, bo ich potrzebuje chroot" "2" "$(grep -c '_HASH=' "${T}/konf.conf")"

echo "=== Import presetu ==="
printf "FILESYSTEM='xfs'\nTARGET_DISK='/dev/cudzy'\nROOT_PARTITION='/dev/cudzy2'\n" > "${T}/p.conf"
TARGET_DISK=/dev/sda; unset ROOT_PARTITION
preset_import "${T}/p.conf" 2>/dev/null
assert_eq "ustawienie wchodzi" "xfs" "${FILESYSTEM}"
assert_eq "wykryty dysk wygrywa z presetem" "/dev/sda" "${TARGET_DISK}"
assert_eq "partycja z cudzej maszyny nie wchodzi" "brak" "${ROOT_PARTITION-brak}"
printf "FILESYSTEM='ext4'\nHOSTNAME=\$(id)\n" > "${T}/p.conf"
assert_eq "zepsuty preset: kod 1" "1" "$(rc_of preset_import "${T}/p.conf")"
preset_import "${T}/p.conf" >/dev/null 2>&1 || true
assert_eq "…i nic z niego nie wchodzi" "xfs" "${FILESYSTEM}"

echo "=== Wi-Fi: nazwa sieci nie wybiera, gdzie pisze root (void#47) ==="
source "${TUI_DIR}/wifi_config.sh"
( NM_PROFILE_DIR="${T}/nm/a/b"; nmcli() { :; }; ensure_dns() { :; }; has_network() { :; }
  _wifi_connect_nm '../../../wyjscie' "$(printf 'a%.0s' {1..64})" 0 ) >/dev/null 2>&1
P="${T}/nm/a/b/slackware-installer.nmconnection"
assert_eq "jeden plik, w swoim katalogu" "${T}/nm/a/b/slackware-installer.nmconnection" "$(find "${T}" -name '*.nmconnection')"
assert_eq "…tylko dla właściciela, bo ma klucz" "rw-------" "$(file_mode "${T}/nm/a/b/slackware-installer.nmconnection")"

assert_eq "nazwa sieci zapisana bajtami" "$(printf '../../../wyjscie' | od -An -v -tu1 | tr -s ' \n' ';' | sed 's/^;//')" "$(sed -n 's/^ssid=//p' "${P}")"
_wifi_write_nm_keyfile "${T}/zly" $'a\npsk=podlozony\n[inna]' "$(printf 'a%.0s' {1..64})" 0
assert_eq "koniec linii w nazwie nie dopisuje ustawień" "0" "$(grep -c 'podlozony\|inna' "${T}/zly" || true)"

echo "=== Hashe nie wchodzą do środowiska procesów potomnych ==="
printf "ROOT_PASSWORD_HASH='\$6\$a\$SEKRET'\nHOSTNAME='jawny'\n" > "${T}/env.conf"
out=$( env -i PATH="${PATH}" LIB_DIR="${LIB_DIR}" LOG_FILE=/dev/null _SLACKWARE_INSTALLER=1 bash -c '
    for m in constants logging utils config; do source "${LIB_DIR}/${m}.sh"; done
    config_load "$1" 2>/dev/null; echo "w powłoce: ${ROOT_PASSWORD_HASH}"; env' -- "${T}/env.conf" )
assert_contains "wartość jest w instalatorze" 'w powłoce: $6$a$SEKRET' "${out}"
assert_eq "…a nie w środowisku" "1" "$(grep -c SEKRET <<< "${out}")"
assert_contains "zwykłe ustawienie w środowisku jest" "HOSTNAME=jawny" "${out}"

echo "=== Powłoka ratunkowa nie dostaje sekretu ==="
# Nieudane polecenie z hasłem w środowisku i wybór „shell” z menu naprawczego.
mkdir -p "${T}/rbin"; printf '#!/bin/sh\nenv > "%s/ratunkowa"\n' "${T}" > "${T}/rbin/bash"; chmod +x "${T}/rbin/bash"
( NON_INTERACTIVE=0 DRY_RUN=0 DIALOG_CMD=true PATH="${T}/rbin:${PATH}"
  dialog_menu() { [[ -e "${T}/ratunkowa" ]] && echo abort || echo shell; }
  _SLACKWARE_SECRET_STDIN=TAJNE1 _PASSWORD_HASH=TAJNE2 try "nieudane" false ) >/dev/null 2>&1 || true
assert_true "powłoka się uruchomiła" test -s "${T}/ratunkowa"
assert_eq "bez hasła i hasha" "0" "$(grep -c 'TAJNE' "${T}/ratunkowa" || true)"

finish
