#!/usr/bin/env bash
# tests/test_wifi.sh — ekran sieci: kierunek, praca bez sieci, dziwne nazwy
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs
source "${TUI_DIR}/wifi_config.sh"

_screen() { local rc=0; ( screen_wifi_config ) >/dev/null 2>&1 || rc=$?; echo "${rc}"; }

echo "=== Sieć już działa ==="
has_network() { return 0; }
assert_eq "w przód: dalej" "${TUI_NEXT}" "$(_WIZARD_DIRECTION=next _screen)"
assert_eq "wstecz: dalej wstecz" "${TUI_BACK}" "$(_WIZARD_DIRECTION=back _screen)"
# Prawdziwy run_wizard: Wstecz z wyboru dysku ma dojść przed ekran sieci.
out=$( : > "${T}/ekrany"
       screen_a() { echo a >> "${T}/ekrany"; }
       screen_b() { echo b >> "${T}/ekrany"; [[ $(grep -c b "${T}/ekrany") -eq 1 ]] && return "${TUI_BACK}"; return 0; }
       register_wizard_screens screen_a screen_wifi_config screen_b
       run_wizard >/dev/null 2>&1; paste -sd' ' "${T}/ekrany" )
assert_eq "Wstecz przechodzi przez pomijany ekran" "a b a b" "${out}"

echo "=== Bez sieci ==="
has_network() { return 1; }
_wifi_list_interfaces() { :; }
dialog_yesno() { return "${ODP}"; }
assert_eq "bez karty, zgoda na pracę bez sieci: dalej" "${TUI_NEXT}" "$(ODP=0 _screen)"
assert_eq "…bez zgody: wstecz" "${TUI_BACK}" "$(ODP=1 _screen)"
_wifi_list_interfaces() { echo wlan0; }
_wifi_bring_up() { :; }
_wifi_scan_ssids() { echo Dom; }
dialog_infobox() { :; }
dialog_menu() { echo "__skip__"; }
assert_eq "z kartą Wi-Fi też da się pominąć" "${TUI_NEXT}" "$(ODP=0 _screen)"

echo "=== Nazwy sieci ze skanowania ==="
source "${TUI_DIR}/wifi_config.sh"
_wifi_nm_active() { return 1; }
iw() { printf '\tSSID: Zwykla\n\tSSID: \\xc5\\x81\\xc3\\xb3d\\xc5\\xba\n\tSSID: a\\x5cb\n\tSSID: \n'; }
assert_eq "iw: polskie litery i ukośnik odkodowane" "Zwykla|a\\b|Łódź" "$(_wifi_scan_ssids wlan0 | LC_ALL=C sort | paste -sd'|' -)"
_wifi_nm_active() { return 0; }
nmcli() { [[ "$*" == *"--escape no"* ]] && echo 'Dom: gora' || echo 'Dom\: gora'; }
assert_eq "nmcli: dwukropek bez ukośnika" "Dom: gora" "$(_wifi_scan_ssids wlan0)"

finish
