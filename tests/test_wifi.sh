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
dialog_menu() { echo "skip"; }
assert_eq "z kartą Wi-Fi też da się pominąć" "${TUI_NEXT}" "$(ODP=0 _screen)"

echo "=== Nazwy sieci ze skanowania ==="
source "${TUI_DIR}/wifi_config.sh"
_wifi_nm_active() { return 1; }
iw() { printf '\tSSID: Zwykla\n\tSSID: \\xc5\\x81\\xc3\\xb3d\\xc5\\xba\n\tSSID: a\\x5cb\n\tSSID: \n'; }
assert_eq "iw: polskie litery i ukośnik odkodowane" "Zwykla|a\\b|Łódź" "$(_wifi_scan_ssids wlan0 | LC_ALL=C sort | paste -sd'|' -)"
_wifi_nm_active() { return 0; }
nmcli() { [[ "$*" == *"--escape no"* ]] && echo 'Dom: gora' || echo 'Dom\: gora'; }
assert_eq "nmcli: dwukropek bez ukośnika" "Dom: gora" "$(_wifi_scan_ssids wlan0)"

# Nazwę wybiera właściciel punktu dostępowego, a menu wypisuje ją na terminal roota.
nmcli() { printf 'Dobra\nZ\033]0;x\007la\nTez\302\233zla\nŁódź\n'; }
assert_eq "nmcli: sekwencje sterujące odrzucone, polskie litery zostają" "Dobra|Łódź" "$(_wifi_scan_ssids wlan0 | paste -sd'|' -)"
_wifi_nm_active() { return 1; }
iw() { printf '\tSSID: Dobra\n\tSSID: Z\\x1b[2Jla\n\tSSID: Tez\\xc2\\x9bzla\n'; }
assert_eq "iw: tak samo po odkodowaniu" "Dobra" "$(_wifi_scan_ssids wlan0)"

echo "=== Wybór z listy ==="
_wifi_scan_ssids() { printf 'skip\nmanual\nDom\n'; }
_pick() { ( ODP="$1"; dialog_menu() { echo "${ODP}"; }; dialog_inputbox() { echo ukryta; }
            rc=0; _wifi_pick_ssid wlan0 || rc=$?; echo "${rc} ${_WIFI_SSID:-}" ); }
assert_eq "sieć nazwana skip to nadal sieć" "0 skip" "$(_pick 1)"
assert_eq "trzecia z listy" "0 Dom" "$(_pick 3)"
assert_eq "nazwa wpisana ręcznie" "0 ukryta" "$(_pick manual)"
assert_eq "pominięcie" "2 " "$(_pick skip)"

echo "=== Router z WPA2 i WPA3 naraz ==="
_profil() { ( _wifi_write_nm_keyfile "${T}/p.nm" Dom "$1" "$2"; sed -n '/^\[wifi-security\]/,/^$/p' "${T}/p.nm" | sed '/^$/d' | paste -sd' ' - ); }
assert_eq "z samym kluczem zostaje przy WPA2, bo do WPA3 trzeba hasła" "[wifi-security] key-mgmt=wpa-psk psk=abc pmf=1" "$(_profil abc 0)"
assert_eq "sieć otwarta: bez zabezpieczeń" "" "$(_profil "" 1)"

echo "=== Sieć ukryta ==="
_ukryta() { ( _WIFI_HIDDEN="$1"; _wifi_write_nm_keyfile "${T}/u.nm" Dom "$(printf 'a%.0s' {1..64})" 0; grep -c '^hidden=true$' "${T}/u.nm" || true
              wpa_supplicant() { cat "${*: -1}" > "${T}/u.wpa"; return 1; }; _wifi_stop_supplicants() { :; }
              _wifi_connect wlan0 Dom "$(printf 'a%.0s' {1..64})" 0 || true; grep -c 'scan_ssid=1' "${T}/u.wpa" || true ) 2>/dev/null | paste -sd' ' -; }
assert_eq "nazwa wpisana ręcznie: pytana wprost, na live ISO i w systemie" "1 1" "$(_ukryta 1)"
assert_eq "z listy: zwyczajnie" "0 0" "$(_ukryta 0)"
assert_eq "wybór ręczny to sieć ukryta" "1" "$( dialog_menu() { echo manual; }; dialog_inputbox() { echo x; }; _WIFI_HIDDEN=0; _wifi_pick_ssid wlan0; echo "${_WIFI_HIDDEN}" )"

echo "=== Hasło ==="
source "${TUI_DIR}/wifi_config.sh"
# Atrapa liczy skrót z nazwy i hasła, a na wyjściu ma też jawne hasło, jak prawdziwa.
# TERMINAL=1: jak w wpa_supplicant 2.11 z live ISO Voida, które z potoku nie czyta.
mkdir -p "${T}/bin"
cat > "${T}/bin/wpa_passphrase" <<'ATRAPA'
#!/usr/bin/env bash
echo "$#:$*" >> "${ARGUMENTY}"
if [[ -n "${TERMINAL:-}" && ! -t 0 ]]; then echo "tcgetattr: Inappropriate ioctl for device" >&2; exit 1; fi
if [[ -n "${ZEPSUTY:-}" ]]; then exit 1; fi
IFS= read -r haslo
printf 'network={\n\tssid="%s"\n\t#psk="%s"\n\tpsk=%s\n}\n' "$1" "${haslo}" "$(printf '%s|%s' "$1" "${haslo}" | sha256sum | cut -d' ' -f1)"
ATRAPA
chmod +x "${T}/bin/wpa_passphrase"; PATH="${T}/bin:${PATH}"; export ARGUMENTY="${T}/argumenty"; : > "${ARGUMENTY}"
SIEC="Dom \$(touch ${T}/wykonane); \"x\""; HASLO="tajne \$x \`y\` 'z' \"q\" \\ 1"
KLUCZ=$(printf '%s|%s' "${SIEC}" "${HASLO}" | sha256sum | cut -d' ' -f1)
assert_eq "klucz z potoku" "${KLUCZ}" "$(_wifi_psk "${SIEC}" "${HASLO}")"
assert_eq "program, który czyta hasło tylko z terminala: ten sam klucz" "${KLUCZ}" "$(TERMINAL=1 _wifi_psk "${SIEC}" "${HASLO}")"
assert_false "nazwa sieci nie jest poleceniem" test -e "${T}/wykonane"
assert_eq "w argumentach sama nazwa sieci, hasła nie ma nigdy" "1:${SIEC}" "$(sort -u "${ARGUMENTY}")"
assert_eq "hasła poprawne" "tak tak nie nie nie" "$(for h in 12345678 "$(printf 'a%.0s' {1..63})" 1234567 "$(printf 'a%.0s' {1..64})" $'12345678\x04'; do _wifi_passphrase_ok "${h}" && echo tak || echo nie; done | paste -sd' ' -)"
# Cały ekran: hasło dobre, za krótkie i program, który nie działa wcale
has_network() { return 1; }; _wifi_list_interfaces() { echo wlan0; }; _wifi_bring_up() { :; }; dialog_infobox() { :; }
_wifi_pick_ssid() { _WIFI_SSID="Dom"; }; _wifi_stage_nm_profile() { :; }
_wifi_connect() { echo "łączy: $3" >> "${T}/ekran"; }
dialog_msgbox() { echo "$1" >> "${T}/ekran"; }
dialog_passwordbox() { echo "${WPISANE}"; }
_ekran() { : > "${T}/ekran"; ( screen_wifi_config ) > "${T}/wyjscie" 2>&1 || true; paste -sd'|' "${T}/ekran"; }
export WPISANE="dobre-haslo"
assert_eq "dobre hasło na live ISO Voida: łączy" "łączy: $(printf 'Dom|dobre-haslo' | sha256sum | cut -d' ' -f1)|Connected" "$(TERMINAL=1 _ekran)"
assert_eq "…a hasła nie ma ani na ekranie, ani w logu" "0" "$(cat "${T}/wyjscie" "${LOG_FILE}" 2>/dev/null | grep -c dobre-haslo)"
assert_eq "za krótkie: mówi, że złe" "Invalid Passphrase" "$(WPISANE=krotkie _ekran)"
assert_eq "program nie działa: nie zwala winy na hasło" "No Wi-Fi Key" "$(ZEPSUTY=1 _ekran)"

echo "=== wpa_supplicant z live ISO ==="
source "${TUI_DIR}/wifi_config.sh"
# Usługa runit przywraca zabity proces, dopóki nie dostanie "down"
: > "${T}/dziala"; : > "${T}/kolejnosc"
sv() { echo "sv $*" >> "${T}/kolejnosc"; touch "${T}/usluga-stoi"; }
pkill() { echo "pkill $*" >> "${T}/kolejnosc"; [[ ! -e "${T}/usluga-stoi" ]] || rm -f "${T}/dziala"; }
pgrep() { [[ -e "${T}/dziala" ]]; }
_wifi_stop_supplicants
assert_false "proces z live ISO nie działa" test -e "${T}/dziala"
assert_eq "najpierw usługa, potem proces, bez nazwy karty, której nie ma w jego argumentach" "sv down wpa_supplicant|pkill -x wpa_supplicant" "$(paste -sd'|' "${T}/kolejnosc")"
unset -f sv pkill pgrep

finish
