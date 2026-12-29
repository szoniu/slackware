#!/usr/bin/env bash
# tests/test_clock.sh — zegar sprzętowy i czas z sieci
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs
DRY_RUN=0
ATRAPY="${T:?}/atrapy"; mkdir -p "${ATRAPY}"; PATH="${ATRAPY}:${PATH}"
_atrapa() { printf '#!/bin/bash\n%s\n' "$2" > "${ATRAPY}/$1"; chmod +x "${ATRAPY}/$1"; }

# _zegar <o ile sekund serwer jest za nami> [kod hwclock] — serwer odpowiada nagłówkiem Date
_zegar() {
    : > "${SKIPPED_LOG}"; : > "${T}/slad"
    export SERWER; SERWER=$(LC_ALL=C date -u -d "@$(( $(date +%s) - $1 ))" '+%a, %d %b %Y %H:%M:%S GMT')
    # Najpierw przekierowanie z innego serwera, którego zegar jest zły: liczy się ostatni
    _atrapa curl 'printf "HTTP/1.1 302 Found\r\nDate: Mon, 01 Jan 2001 00:00:00 GMT\r\n\r\nHTTP/2 200\r\ndate: %s\r\n\r\n" "${SERWER}"'
    _atrapa chroot "echo \"\$*\" >> '${T}/slad'; exit ${2:-0}"
    save_hardware_clock > "${T}/wy" 2>&1
}
uwagi() { cut -f2 "${SKIPPED_LOG}"; }
zapis() { if grep -F 'hwclock --utc --systohc' "${T}/slad" >/dev/null; then echo zapisany; else echo nietkniety; fi; }

echo "=== Zapis do zegara sprzętowego ==="
MIRROR_URL=https://serwer.example.org/slackware
RC="${MOUNTPOINT}/etc/rc.d/rc.ntpd"; mkdir -p "${RC%/*}"; install -m 755 /dev/null "${RC}"
_zegar 0
assert_eq "dobry czas: zapisany w UTC, bez uwag" "zapisany " "$(zapis) $(uwagi)"
assert_contains "…programem z zainstalowanego systemu" "${MOUNTPOINT} /usr/bin/env -i" "$(cat "${T}/slad")"
_zegar 90
assert_eq "półtorej minuty różnicy: już nie" "nietkniety" "$(zapis)"
_zegar 20
assert_eq "kilkanaście sekund różnicy: dalej dobry" "zapisany " "$(zapis) $(uwagi)"
# Pamięć podręczna po drodze: stara data i jej wiek
_zegar 2400; _atrapa curl 'printf "HTTP/1.1 302 Found\r\nAge: 99999\r\n\r\nHTTP/2 200\r\nage: 2400\r\ndate: %s\r\n\r\n" "${SERWER}"'
: > "${SKIPPED_LOG}"; : > "${T}/slad"; save_hardware_clock >/dev/null 2>&1
assert_eq "odpowiedź sprzed 40 minut z pamięci podręcznej, zegar dobry: zapisany" "zapisany " "$(zapis) $(uwagi)"
_zegar 0; _atrapa curl 'printf "HTTP/1.1 302 Found\r\nAge: 99999\r\n\r\nHTTP/2 200\r\ndate: %s\r\n\r\n" "${SERWER}"'
: > "${SKIPPED_LOG}"; : > "${T}/slad"; save_hardware_clock >/dev/null 2>&1
assert_eq "wiek dotyczy tylko swojej odpowiedzi, nie przekierowania przed nią" "zapisany " "$(zapis) $(uwagi)"
_zegar 3600
assert_eq "godzina do przodu, jak po Windows: zegar nietknięty" "nietkniety" "$(zapis)"
assert_contains "…a podsumowanie mówi, o ile" "differ by 36" "$(uwagi)"
assert_contains "…i że system poprawi to sam" "takes the time from the network by itself" "$(uwagi)"
_zegar -7200
assert_eq "dwie godziny do tyłu: tak samo" "nietkniety" "$(zapis)"
assert_contains "…różnica bez znaku" "differ by 7" "$(uwagi)"
chmod 644 "${RC}"; _zegar 3600
assert_contains "bez działającego ntpd: ta sama uwaga" "differ by 36" "$(uwagi)"
assert_not_contains "…ale bez obietnicy, że czas poprawi się sam" "by itself" "$(uwagi)"
chmod 755 "${RC}"
_zegar 0; _atrapa curl "echo \"\$*\" >> '${T}/slad'"
: > "${T}/slad"; save_hardware_clock >/dev/null 2>&1
assert_contains "pyta wybrany serwer, tylko przez https i raz" "--proto =https --proto-redir =https" "$(cat "${T}/slad")"
assert_contains "…o mały plik z drzewa" "https://serwer.example.org/slackware/slackware64-current/CHECKSUMS.md5.asc" "$(cat "${T}/slad")"
assert_eq "…bez ponawiania w nieskończoność" "--retry 0" "$(grep -oE -- '--retry [0-9]+' "${T}/slad" | tail -1)"
: > "${T}/slad"; ( PKG_MIRROR=https://lustro.example.org/s; save_hardware_clock ) >/dev/null 2>&1
assert_contains "serwer, na którym stanęło po przekierowaniu, ma pierwszeństwo" "https://lustro.example.org/s/slackware64-current/" "$(cat "${T}/slad")"
_atrapa curl 'printf "HTTP/1.1 302 Found\r\nDate: %s\r\n\r\nHTTP/2 200\r\n\r\n" "$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S GMT")"'
: > "${T}/slad"; : > "${SKIPPED_LOG}"; save_hardware_clock >/dev/null 2>&1
assert_eq "odpowiedź bez daty: data przekierowania jej nie zastępuje" "nietkniety 1" "$(zapis) $(uwagi | grep -c 'could not be compared')"
_zegar 0 1
assert_contains "hwclock się nie udał: ślad" "could not be set" "$(uwagi)"
_zegar 0; _atrapa curl 'exit 6'; : > "${T}/slad"; save_hardware_clock >/dev/null 2>&1
assert_eq "bez sieci: zegar nietknięty" "nietkniety" "$(zapis)"
assert_contains "…i ślad" "could not be compared" "$(uwagi)"
_atrapa curl 'printf "HTTP/2 200\r\ndate: wczoraj wieczorem albo i nie\r\n\r\n"'; : > "${T}/slad"; : > "${SKIPPED_LOG}"; save_hardware_clock >/dev/null 2>&1
assert_eq "data, której nie da się odczytać: tak samo" "nietkniety 1" "$(zapis) $(uwagi | grep -c 'could not be compared')"
_atrapa curl "echo pytanie >> '${T}/slad'"; : > "${T}/slad"; : > "${SKIPPED_LOG}"; ( DRY_RUN=1; save_hardware_clock )
assert_eq "próba na sucho niczego nie zapisuje i nie pyta serwera" "" "$(cat "${T}/slad" "${SKIPPED_LOG}")"

echo "=== Kiedy: po fazach w chroocie, dopóki cel ma /dev ==="
kolejnosc=$(
    source "${TUI_DIR}/progress.sh"; exec 4>&2
    ESP_PARTITION="" LOG_FILE="${T}/faza.log"; clear() { :; }; sleep() { :; }; checkpoint_set() { :; }
    copy_installer_to_chroot() { :; }; copy_dns_info() { :; }; drop_dns_info() { :; }
    for f in chroot_setup run_chroot_phase save_hardware_clock chroot_teardown; do eval "${f}() { echo ${f} >> '${T}/kolejnosc'; }"; done
    _run_chroot_with_live_output >/dev/null 2>&1; paste -sd' ' "${T}/kolejnosc" )
assert_eq "zapis zegara między fazami a odmontowaniem" "chroot_setup run_chroot_phase save_hardware_clock chroot_teardown" "${kolejnosc}"

echo "=== ntpd ==="
# _ntp <PACKAGE_SET> — pliki o treści z pakietu ntp-4.2.8p18-x86_64-10
_ntp() {
    R=$(mktemp -d "${T}/sys.XXXXXX"); export SYS_ROOT="${R}"; mkdir -p "${R}/etc/rc.d"
    local s
    for s in syslog messagebus elogind networkmanager; do install -m 644 /dev/null "${R}/etc/rc.d/rc.${s}"; done
    install -m 644 /dev/null "${R}/etc/rc.d/rc.ntpd"
    printf '%s\n' 'server	127.127.1.0	# local clock' 'fudge	127.127.1.0 stratum 10	' '#' '# NTP server (list one or more) to synchronize with:' \
        '#server 0.pool.ntp.org iburst' '#server 1.pool.ntp.org iburst' '#server 2.pool.ntp.org iburst' '#server 3.pool.ntp.org iburst' \
        '#multicastclient 224.0.1.1		# listen on default 224.0.1.1' 'restrict default limited kod nomodify notrap nopeer noquery' > "${R}/etc/ntp.conf"
    : > "${SKIPPED_LOG}"
    PACKAGE_SET="$1"
}
serwery() { awk '$1 == "server" || $1 == "fudge" { print $2 }' "${R}/etc/ntp.conf" | paste -sd' ' -; }
_ntp full; services_enable >/dev/null 2>&1
# Własny zegar komputera jako źródło zużywa jedyną dużą poprawkę, zanim jest sieć
assert_eq "pełny zestaw: cztery serwery i nic poza nimi, usługa włączona, bez uwag" "0.pool.ntp.org 1.pool.ntp.org 2.pool.ntp.org 3.pool.ntp.org rwxr-xr-x " \
    "$(serwery) $(file_mode "${R}/etc/rc.d/rc.ntpd") $(uwagi)"
assert_eq "…ograniczenia dostępu bez zmian" "1" "$(grep -c '^restrict default limited kod nomodify notrap nopeer noquery$' "${R}/etc/ntp.conf")"
assert_eq "…a multicast dalej wyłączony" "0" "$(grep -c '^multicastclient' "${R}/etc/ntp.conf" || true)"
services_enable >/dev/null 2>&1
assert_eq "drugi przebieg niczego nie dubluje" "4" "$(grep -c '^server [0-9]' "${R}/etc/ntp.conf")"
_ntp minimal; services_enable >/dev/null 2>&1
assert_eq "krótka lista: plik jak z pakietu, bez uwag" "127.127.1.0 127.127.1.0 rw-r--r-- " "$(serwery) $(file_mode "${R}/etc/rc.d/rc.ntpd") $(uwagi)"
_ntp full; sed -i '/pool.ntp.org/d' "${R}/etc/ntp.conf"; services_enable >/dev/null 2>&1
assert_contains "plik bez serwerów (zmieniony pakiet): ślad" "No servers in /etc/ntp.conf" "$(uwagi)"
assert_eq "…i usługa, która nic by nie robiła, zostaje wyłączona" "rw-r--r--" "$(file_mode "${R}/etc/rc.d/rc.ntpd")"
_ntp full; rm "${R}/etc/rc.d/rc.ntpd"; services_enable >/dev/null 2>&1
assert_contains "bez pakietu ntp: ślad" "ntpd is not installed" "$(uwagi)"

finish
