#!/usr/bin/env bash
# tests/test_install.sh — prawdziwy install.sh jako osobny proces
#
# Reszta testów wczytuje moduły. Tu sprawdzane jest to, co widać dopiero po
# uruchomieniu całości: bramka, tryby, zmienne środowiska i kolejność faz.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants

I="${SCRIPT_DIR}/install.sh"
# _run <argumenty...> — czyste środowisko, własne ścieżki, bez terminala (setsid: także
# wtedy, gdy testy puszcza człowiek w swoim)
_run() {
    env -i PATH="${PATH}" HOME="${T}" TERM=dumb TMPDIR="${T}" \
        LOG_FILE="${T}/run.log" SKIPPED_LOG="${T}/run.skipped" CONFIG_FILE="${T}/run.conf" \
        MOUNTPOINT="${T}/cel" CHECKPOINT_DIR="${CP:-${T}/cp}" CHECKPOINT_DIR_SUFFIX="${T}/w-chroocie" \
        LOCK_FILE="${T}/lock" HOOKS_DIR="${T}/haki" GUM_BACKEND=0 setsid -w bash "${I}" "$@" 2>&1 < /dev/null
}

echo "=== Niedokończony instalator nie dotyka dysku ==="
# --resume szuka instalacji na dyskach; test nie ma czego szukać na tej maszynie
mkdir -p "${T}/bezdyskow"; printf '#!/bin/sh\nexit 0\n' > "${T}/bezdyskow/lsblk"; chmod +x "${T}/bezdyskow/lsblk"
cat > "${T}/run.conf" <<'CONF'
TARGET_DISK='/dev/nie-ma-takiego'
FILESYSTEM='btrfs'
HOSTNAME='proba'
TIMEZONE='Europe/Warsaw'
LOCALE='pl_PL.UTF-8'
USERNAME='jan'
ROOT_PASSWORD_HASH='$6$a$b'
USER_PASSWORD_HASH='$6$c$d'
ENABLE_SNAPSHOTS='yes'
CONF
# Wszystkie zaplanowane kroki mają kod, więc bramkę sprawdza kopia, której brakuje migawek
mkdir -p "${T}/kopia0"; cp -a "${SCRIPT_DIR}"/{install.sh,lib,tui,data,hooks} "${T}/kopia0/"
sed -i 's/^snapshots_setup()/niegotowe()/' "${T}/kopia0/lib/snapshots.sh"
assert_eq "kopia bez snapshots_setup" "1" "$(grep -c '^niegotowe()' "${T}/kopia0/lib/snapshots.sh")"
# Bez terminala: tryby z kreatorem stają przed pierwszym oknem, a nie kręcą się w kółko
for mode in "" --resume; do
    rc=0
    # shellcheck disable=SC2086
    out=$(PATH="${T}/bezdyskow:${PATH}" _run ${mode}) || rc=$?
    assert_eq "tryb '${mode:-pełny}' bez terminala: kod 1" "1" "${rc}"
    assert_contains "…z powodem i drogą bez niego" "needs a terminal" "${out}"
    assert_not_contains "…bez żadnego okna" "wizard screen" "${out}"
done
I="${T}/kopia0/install.sh"
for mode in --install "--install --force --non-interactive"; do
    rc=0
    # shellcheck disable=SC2086  # argumenty mają się rozdzielić
    out=$(PATH="${T}/bezdyskow:${PATH}" _run ${mode}) || rc=$?
    assert_eq "tryb '${mode:-pełny}': kod 1" "1" "${rc}"
    assert_contains "…mówi, czego brakuje i w którym etapie" "snapshots_setup (snapshots, stage 3)" "${out}"
    assert_not_contains "…nie zaczyna żadnej fazy" "Phase:" "${out}"
done
assert_not_contains "…chyba że nikt tego nie wybrał" "NOT finished yet" "$(sed -i "s/^ENABLE_SNAPSHOTS=.*/ENABLE_SNAPSHOTS='no'/" "${T}/run.conf"; _run --install --non-interactive || true)"
I="${SCRIPT_DIR}/install.sh"
# To repo ma cały kod; dalej zatrzymuje je sprawdzenie dysku.
cp "${T}/run.conf" "${T}/pelny.conf"
_brama() { cp "${T}/pelny.conf" "${T}/run.conf"; printf '%s\n' "$@" >> "${T}/run.conf"
           _run --install --non-interactive || true; }
for x in "PACKAGE_SET='full'" "PACKAGE_SET='minimal'"; do
    out=$(_brama "${x}" "LUKS_ENABLED='yes'" "ENABLE_SNAPSHOTS='yes'")
    assert_not_contains "${x} z LUKS i migawkami przechodzi przez bramkę" "NOT finished yet" "${out}"
    assert_contains "…i staje na sprawdzeniu konfiguracji" "block device does not exist" "${out}"
done
# Zapisane przez wcześniejszą wersję: mango i niri buduje się po instalacji (docs/pulpit.md)
out=$(_brama "ENABLE_MANGO='yes'")
assert_contains "zmienna usunięta z instalatora: ostrzeżenie z nazwą, a nie błąd" "Unknown variable at line 10: ENABLE_MANGO" "${out}"
cp "${T}/pelny.conf" "${T}/run.conf"
assert_false "żaden punkt kontrolny nie powstał" test -e "${T}/cp"

# Kreator zaczyna, gdy nic nie jest jeszcze wybrane; wybór bez kodu zatrzymuje bramka po nim
sed -i '$d; s|{ : > /dev/tty; }|{ :; }|' "${T}/kopia0/install.sh"
cat >> "${T}/kopia0/install.sh" <<'KONIEC'
init_dialog() { :; }; register_wizard_screens() { :; }; run_wizard() { ENABLE_SNAPSHOTS=yes; }
release_other_target() { echo DYSK; }; screen_progress() { echo DYSK; }
main
KONIEC
I="${T}/kopia0/install.sh"; rc=0; out=$(_run) || rc=$?; I="${SCRIPT_DIR}/install.sh"
cp "${T}/pelny.conf" "${T}/run.conf"    # kreator zapisuje swój wybór
assert_eq "wybór bez kodu w kreatorze: kod 1" "1" "${rc}"
assert_contains "…z nazwą brakującej części" "snapshots_setup (snapshots, stage 3)" "${out}"
assert_not_contains "…zanim cokolwiek ruszy dysk" "DYSK" "${out}"

echo "=== Hasło LUKS tylko z klawiatury albo ze standardowego wejścia ==="
out=$(_run --install --passphrase-stdin 2>&1 || true)
assert_contains "--passphrase-stdin wymaga --non-interactive" "only works together with --non-interactive" "${out}"
# Prawdziwy install.sh, w którym zamiast main jest pytanie, co wie o haśle
mkdir -p "${T}/kopia"; cp -a "${SCRIPT_DIR}"/{install.sh,lib,tui,data,hooks} "${T}/kopia/"
sed -i '$d' "${T}/kopia/install.sh"
cat >> "${T}/kopia/install.sh" <<'KONIEC'
printf '[%s] potomek:%s wejscie:%s\n' "${_LUKS_PASSPHRASE}" "$(env | grep -c _LUKS_PASSPHRASE || true)" "$(cat)"
KONIEC
_haslo() { _LUKS_PASSPHRASE="ze srodowiska" bash "${T}/kopia/install.sh" --install --non-interactive "$@" 2>/dev/null; }
assert_eq "pierwsza linia wejścia; reszta przepada, potomkowie hasła nie widzą" \
    "[ze spacja i \\ ' ] potomek:0 wejscie:" "$(printf '%s\n' "ze spacja i \\ ' " druga | _haslo --passphrase-stdin)"
assert_eq "hasło ze środowiska jest pomijane" "[] potomek:0 wejscie:" "$(_haslo < /dev/null)"

echo "=== --resume pyta o hasło w trakcie szukania, więc okna muszą być gotowe ==="
mkdir -p "${T}/kopia2"; cp -a "${SCRIPT_DIR}"/{install.sh,lib,tui,data,hooks} "${T}/kopia2/"
sed -i '$d' "${T}/kopia2/install.sh"
cat >> "${T}/kopia2/install.sh" <<'KONIEC'
try_resume_from_disk() { echo "okna: [${DIALOG_CMD:-BRAK}]"; RESUME_LOCKED="/dev/x2 /dev/y3"; return 3; }
init_dialog() { DIALOG_CMD=atrapa; }
take_lock() { :; }
cryptsetup() { :; }
main
KONIEC
rc=0; out=$(CHECKPOINT_DIR="${T}/cp3" LOG_FILE="${T}/r.log" bash "${T}/kopia2/install.sh" --resume 2>&1 < /dev/null) || rc=$?
assert_eq "kod 1" "1" "${rc}"
assert_contains "okna gotowe przed szukaniem" "okna: [atrapa]" "${out}"
assert_contains "nieotwarte kontenery: stop z ich nazwami, bez nowej instalacji" "were not unlocked: /dev/x2 /dev/y3" "${out}"

sed -i 's|^try_resume_from_disk() .*|try_resume_from_disk() { RESUME_LOCKED=""; RESUME_UNREADABLE="/dev/x5"; return 3; }|' "${T}/kopia2/install.sh"
rc=0; out=$(CHECKPOINT_DIR="${T}/cp3" LOG_FILE="${T}/r.log" bash "${T}/kopia2/install.sh" --resume 2>&1 < /dev/null) || rc=$?
assert_contains "partycja, której nie dało się obejrzeć: stop z jej nazwą, bez nowej instalacji" "1 could not be examined, the interrupted installation may be on one of them: /dev/x5." "${rc} $(grep -o 'could not be examined.*' <<< "${out}")"

# _odmowa <kod skanu> <czy ustawienia pasują: 0|1> — co zostaje na live ISO po --resume
_odmowa() {
    { sed '/^try_resume_from_disk() /,$d' "${T}/kopia2/install.sh"; cat <<'KONIEC'
try_resume_from_disk() { mkdir -p "${CHECKPOINT_DIR}"; touch "${CHECKPOINT_DIR}/disks"; echo "TARGET_DISK='/dev/stary'" > "${CONFIG_FILE}"; RESUME_FOUND_PARTITION=/dev/x2; return "${KOD_SKANU}"; }
init_dialog() { DIALOG_CMD=atrapa; }
take_lock() { :; }
assert_phases_implemented() { :; }
infer_config_from_partition() { return 0; }
rebase_on_found_partition() { TARGET_DISK=/dev/nowy; return "${PASUJE}"; }
notify() { exit 0; }
main
KONIEC
    } > "${T}/kopia2/odmowa.sh"
    rm -rf "${T}/cp4" "${T}/k4.conf"
    KOD_SKANU="$1" PASUJE="$2" CHECKPOINT_DIR="${T}/cp4" CONFIG_FILE="${T}/k4.conf" LOG_FILE="${T}/r.log" \
        bash "${T}/kopia2/odmowa.sh" --resume >/dev/null 2>&1 < /dev/null || true
    echo "$([[ -e "${T}/cp4" ]] && echo punkty) $(sed -n "s/^TARGET_DISK='\(.*\)'/\1/p" "${T}/k4.conf" 2>/dev/null)"
}
for x in 0 1; do
    assert_eq "ustawienia nie pasują do dysku (skan ${x}): nic nie zostaje dla następnego --install" " " "$(_odmowa "${x}" 1)"
    assert_eq "pasują (skan ${x}): zapisane nazwy z tego startu" "punkty /dev/nowy" "$(_odmowa "${x}" 0)"
done

echo "=== Faza w chroocie (próba na sucho) ==="
rc=0
out=$(_run --dry-run __chroot_phase) || rc=$?
assert_eq "kod 0" "0" "${rc}"
assert_false "bez śladu w katalogu punktów kontrolnych" test -e "${T}/w-chroocie"
order=$(grep -o -- '--- Phase: [a-z_]*' <<< "${out}" | awk '{print $3}' | paste -sd' ' -)
assert_eq "kolejność faz wewnętrznych" \
    "system_config users fstab swap initrd bootloader services desktop snapshots finalize" "${order}"
expected=$(printf '%s\n' "${CHECKPOINTS[@]}" | sed -n '/^chroot$/,$p' | tail -n +2 | paste -sd' ' -)
assert_eq "…zgodna z listą CHECKPOINTS" "${expected}" "${order}"

assert_contains "próba na sucho tylko nazywa kroki" "Would run generate_fstab" "${out}"

# Próba na sucho i pomyłkowe wywołanie poza chrootem nie mogą ruszyć /etc
# maszyny, na której działają. Kroki podmienione są na takie, które zostawiają
# ślad: plik wczytywany przed main przez BASH_ENV tu nie wystarczy, bo moduły
# definiują je później, więc podmieniany jest sam moduł w kopii repo.
K="${T}/kopia"; mkdir -p "${K}"
cp -a "${SCRIPT_DIR}"/{install.sh,lib,tui,data} "${K}/"
{
    for f in "${PLANNED_FUNCTIONS[@]%%:*}" system_configure install_staged_wifi_profile system_create_users generate_fstab \
             luks_configure_system setup_periodic_trim swap_setup hibernation_configure hibernation_finish initrd_build verify_luks_discards bootloader_install \
             services_enable system_finalize; do
        echo "${f}() { echo ${f} >> '${T}/kroki'; }"
    done
} >> "${K}/lib/preset.sh"
I="${K}/install.sh"
rm -rf "${T}/kroki"
printf "ENABLE_SNAPSHOTS='yes'\n" >> "${T}/run.conf"
_run --dry-run __chroot_phase >/dev/null
assert_false "próba na sucho nie wywołuje żadnego kroku" test -e "${T}/kroki"
sed -i 's|LOG_FILE="/var/log/|LOG_FILE="'"${T}"'/|; s|SKIPPED_LOG="/var/log/|SKIPPED_LOG="'"${T}"'/|' "${I}"
rc=0; out=$(_run __chroot_phase) || rc=$?
assert_eq "wywołanie poza chrootem: kod 1" "1" "${rc}"
assert_contains "…z powodem" "must run inside the target" "${out}"
assert_false "…i bez żadnego kroku" test -e "${T}/kroki"
# Kontrola: ta sama kopia, gdy / nie jest korzeniem procesu 1, wykonuje kroki.
sed -i "s|PROC1_ROOT:-/proc/1/root|PROC1_ROOT:-${T}|" "${I}"
# Proces zewnętrzny eksportuje CHECKPOINT_DIR ze ścieżką widzianą z live ISO.
# Odziedziczona trafiała w chroocie do /mnt/…/mnt/… (void#36, gentoo#12).
rc=0; CP="${T}/cel/odziedziczone" _run __chroot_phase >/dev/null || rc=$?
assert_false "nic pod ścieżką odziedziczoną z live ISO" test -e "${T}/cel/odziedziczone"
assert_true "punkty tam, gdzie szuka ich --resume" test -f "${T}/w-chroocie/users"
assert_contains "drugi przebieg pomija zrobione" "Skipping users" "$(_run __chroot_phase)"
assert_eq "w chroocie wykonuje wszystkie kroki, w kolejności faz" \
    "0 install_staged_wifi_profile system_configure system_create_users generate_fstab luks_configure_system setup_periodic_trim swap_setup hibernation_configure initrd_build verify_luks_discards bootloader_install services_enable desktop_install snapshots_setup hibernation_finish system_finalize install_staged_wifi_profile" \
    "${rc} $(paste -sd' ' "${T}/kroki")"
rm -rf "${T}/kroki" "${T}/w-chroocie"
( umask 077; _run __chroot_phase >/dev/null )
assert_eq "pliki systemu czytelne, nawet gdy live ISO ma umask 077" "rw-r--r--" "$(file_mode "${T}/kroki")"
rm -rf "${T}/kroki" "${T}/w-chroocie"
sed -i "/ENABLE_SNAPSHOTS/d" "${T}/run.conf"; echo "PACKAGE_SET='minimal'" >> "${T}/run.conf"
_run __chroot_phase >/dev/null
assert_eq "kroki niewybranych części są pomijane" "0" "$(grep -cE 'desktop|snapshots' "${T}/kroki")"
assert_true "…a ich fazy zaliczone" test -f "${T}/w-chroocie/desktop"
cp "${T}/pelny.conf" "${T}/run.conf"
I="${SCRIPT_DIR}/install.sh"

echo "=== Lista faz ==="
source "${LIB_DIR}/logging.sh"
source "${TUI_DIR}/progress.sh"
outer=$(printf '%s\n' "${INSTALL_PHASES[@]%%|*}" | paste -sd' ' -)
assert_eq "fazy zewnętrzne zgodne z CHECKPOINTS" "$(printf '%s\n' "${CHECKPOINTS[@]}" | sed '/^chroot$/q' | paste -sd' ' -)" "${outer}"

echo "=== Podpisu pakietu nie da się pominąć przez try ==="
# try() ma opcję „pomiń ten krok”; weryfikacja nie może przez nią przechodzić.
assert_eq "żadne try nie woła pkg_verify ani gpg" "" \
    "$(sed -e ':a' -e '/\\$/N; s/\\\n//; ta' "${SCRIPT_DIR}/install.sh" "${SCRIPT_DIR}"/lib/*.sh "${SCRIPT_DIR}"/tui/*.sh | grep -E '\btry(_must)?\b.*(pkg_verify|_pkg_signed|_pkg_gpg|--verify)' || true)"

echo "=== Próba na sucho nie zostawia śladu ==="
mkdir -p "${T}/pbin" "${T}/haki" "${T}/cp" "${T}/cel${TARGET_STATE_DIR}/checkpoints"
printf '#!/bin/sh\nexit 0\n' > "${T}/pbin/dialog"
printf '#!/bin/sh\ntouch "%s/hak"\n' "${T}" > "${T}/haki/before_disks.sh"
chmod +x "${T}/pbin/dialog" "${T}/haki/before_disks.sh"
touch "${T}/cp/disks" "${T}/cel${TARGET_STATE_DIR}/checkpoints/users"
before=$(find "${T}/cp" "${T}/cel" "${T}/run.conf" -type f -exec cksum {} + | sort)
rc=0; out=$(PATH="${T}/pbin:${PATH}" _run --dry-run --install --non-interactive --config "${T}/run.conf") || rc=$?
assert_eq "kod 0" "0" "${rc}"
assert_contains "doszła do końca" "Dry Run Finished" "${out}"
assert_eq "punkty przerwanej instalacji i konfiguracja bez zmian" "${before}" \
    "$(find "${T}/cp" "${T}/cel" "${T}/run.conf" -type f -exec cksum {} + | sort)"
assert_false "hak użytkownika nie ruszył" test -e "${T}/hak"
assert_contains "…tylko jest nazwany" "Would run hook: before_disks" "$(cat "${T}/run.log")"
assert_eq "katalog roboczy posprzątany" "" "$(find "${T}" -maxdepth 1 -name 'slackware-dry-run.*')"
rm -rf "${T}/cp" "${T}/cel" "${T}/haki"

echo "=== Preset z repo ==="
rm -rf "${T}/kopia0"; mkdir "${T}/kopia0"; cp -a "${SCRIPT_DIR}"/{lib,tui,data,hooks} "${T}/kopia0/"
{ sed '$d' "${SCRIPT_DIR}/install.sh"; echo 'preset_import "${SCRIPT_DIR}/presets/example.conf"; missing_phase_functions; echo "koniec: ${LUKS_ENABLED}"'; } > "${T}/kopia0/install.sh"
# Nie ${K}: tam brakujące funkcje mają zaślepki
cp -a "${SCRIPT_DIR}/presets" "${T}/kopia0/"; I="${T}/kopia0/install.sh"
assert_eq "da się z niego zainstalować: nie wybiera nic, czego brakuje" "koniec: yes" "$(_run 2>/dev/null | tail -2 | grep -v INFO)"
I="${SCRIPT_DIR}/install.sh"

echo "=== Drugi instalator nie psuje pierwszego ==="
# mountpoint mówi, że chroot jest zamontowany (robi to inny proces).
printf '#!/bin/sh\nexit 0\n' > "${T}/pbin/mountpoint"
printf '#!/bin/sh\necho "umount $*" >> "%s/umount"\n' "${T}" > "${T}/pbin/umount"
chmod +x "${T}/pbin/mountpoint" "${T}/pbin/umount"
for a in --help --nie-ma; do
    out=$(PATH="${T}/pbin:${PATH}" _run "${a}") || true
    assert_not_contains "${a} nie rozbiera cudzego chroota" "Tearing down" "${out}"
done
assert_false "…i niczego nie odmontowuje" test -e "${T}/umount"
bash -c 'exec -a install.sh sleep 60' & other=$!
sleep 0.3; echo "${other}" > "${T}/lock"; echo "cudzy log" > "${T}/run.log"
rc=0; out=$(_run --dry-run __chroot_phase; _run --dry-run --install) || rc=$?
assert_eq "drugi start: odmowa" "1" "${rc}"
assert_contains "…z numerem procesu" "already running (process ${other})" "${out}"
kill "${other}" 2>/dev/null || true; wait "${other}" 2>/dev/null || true
rc=0; out=$(_run --install) || rc=$?
assert_contains "blokada po zabitym procesie nie zatrzymuje" "block device does not exist" "${out}"
assert_false "…i jest zdejmowana na końcu" test -e "${T}/lock"

echo "=== Argumenty ==="
assert_contains "--help" "--resume" "$(_run --help)"
rc=0; _run --nie-ma >/dev/null || rc=$?
assert_eq "nieznany argument: kod 1" "1" "${rc}"
rc=0; out=$(_run --dry-run --install --config "${T}/nie-ma.conf") || rc=$?
assert_eq "brak pliku konfiguracji: kod 1" "1" "${rc}"
assert_contains "…z powodem" "Configuration file not found" "${out}"

rc=0; out=$(_run --resume --config "${T}/run.conf") || rc=$?
assert_contains "--resume z --config: odmowa, bo nadpisałby ten plik" "cannot be combined" "${out}"
assert_eq "…a plik zostaje" "1" "$(grep -c "^HOSTNAME='proba'" "${T}/run.conf")"

echo "=== Środowisko chroota ==="
load_libs utils config chroot
DRY_RUN=0 LIVE_OUTPUT=1
export CHECKPOINT_DIR=/mnt/x HOSTNAME=live PATH_Z_LIVE=1
chroot() { shift; "$@"; }
# env -i dostaje PATH ze Slackware; bash z hosta wystarczy do sprawdzenia
env_in=$(chroot_exec /usr/bin/env)
assert_not_contains "zmienne live ISO nie przechodzą" "PATH_Z_LIVE" "${env_in}"
assert_not_contains "…ani CHECKPOINT_DIR" "CHECKPOINT_DIR" "${env_in}"
assert_contains "PATH ma katalogi sbin" "/usr/sbin:/sbin" "${env_in}"
assert_contains "wypisywanie na żywo przechodzi" "LIVE_OUTPUT=1" "${env_in}"
unset -f chroot

assert_contains "sieć ustawiona dopiero przy wznowieniu trafia do systemu, choć faza system_config już była" "install_staged_wifi_profile" \
    "$(sed -n '/^_do_chroot_phases() {/,/^}/p' "${SCRIPT_DIR}/install.sh" | grep '^    run_step ')"

echo "=== Ctrl+C w trakcie oglądania cudzej partycji ==="
# W podpowłoce, jak większość podglądów. Partycja nie może zostać tylko do odczytu.
K3="${T}/ctrlc"; mkdir -p "${K3}/katalog"; for _x in lib tui data presets hooks; do [[ ! -e "${SCRIPT_DIR}/${_x}" ]] || ln -s "${SCRIPT_DIR}/${_x}" "${K3}/${_x}"; done
{ sed '$d' "${SCRIPT_DIR}/install.sh"; cat <<'PODGLAD'
findmnt() { return 1; }; blockdev() { echo "$*" >> "${SLAD}"; [[ "$1" != --getro ]] || echo 0; }; umount() { echo "umount" >> "${SLAD}"; }
mount() { kill -INT $$; sleep 1; }; x=$(mount_untouched /dev/x1 ext4 "${K3}/katalog"); echo NIE-PRZERWANE
PODGLAD
} > "${K3}/install.sh"
out=$(export SLAD="${K3}/slad" K3 TMPDIR="${K3}"; bash "${K3}/install.sh" 2>&1 < /dev/null || true)
assert_eq "sprzątanie odmontowuje i zdejmuje blokadę" "--getro /dev/x1|--setro /dev/x1|umount|--setrw /dev/x1" "$(paste -sd'|' - < "${K3}/slad")"
assert_eq "…i nic po sobie nie zostawia" "" "$(find "${K3}" -maxdepth 1 \( -name 'slackware-untouched*' -o -name katalog \); grep -o NIE-PRZERWANE <<< "${out}" || true)"

echo "=== Wi-Fi także poza kreatorem ==="
_oferta() { ( eval "$(sed -n '/^offer_network() {/,/^}/p' "${SCRIPT_DIR}/install.sh")"; NON_INTERACTIVE="$1" DRY_RUN=0; n=0
              eval "screen_wifi_config() { n=\$(( n + 1 )); [[ \${n} -ge $2 ]]; }"; _wifi_list_interfaces() { echo "${KARTA-wlan0}"; }; ensure_dns() { DNS="dns "; }
              offer_network && echo "${DNS:-}${n}" ); }
# _oferta potrzebuje terminala: bez niego nie ma kogo pytać
eval "$(declare -f _oferta | sed '1s/_oferta/_oferta_tu/')"
_oferta() { local w="${T}/oferta"; ( export -f _oferta_tu; export SCRIPT_DIR; [[ -z "${KARTA+x}" ]] || export KARTA; script -qec "bash -c '_oferta_tu $1 $2 > ${w}'" /dev/null >/dev/null 2>&1 < /dev/null ); cat "${w}"; }
assert_eq "od razu się udaje, a przedtem serwer nazw" "dns 1" "$(_oferta 0 1)"
assert_eq "złe hasło: jeszcze raz" "dns 2" "$(_oferta 0 2)"
assert_eq "najwyżej trzy razy, dalej rozstrzyga preflight" "dns 3" "$(_oferta 0 9)"
assert_eq "bez karty Wi-Fi: jeden komunikat, nie trzy" "dns 1" "$(KARTA='' _oferta 0 9)"
assert_eq "bez terminala nie pyta" "0" "$(setsid -w bash -c "$(declare -f _oferta_tu); SCRIPT_DIR='${SCRIPT_DIR}'; _oferta_tu 0 1" < /dev/null 2>/dev/null)"
assert_eq "bez obsługi nie pyta" "0" "$(_oferta 1 1)"
assert_eq "--install i --resume pytają, zanim ruszą fazy" "2" "$(sed -n '/^main() {/,/^}/p' "${SCRIPT_DIR}/install.sh" | grep -c '^            offer_network$')"

echo "=== Opcje docierają do chroota ==="
# install.sh bez ostatniej linii (main) i z chroot_exec, który wypisuje argumenty
{ sed '$d' "${SCRIPT_DIR}/install.sh"; echo 'chroot_exec() { echo "CHROOT $*"; }; run_chroot_phase'; } > "${K}/install.sh"
I="${K}/install.sh"
assert_contains "--non-interactive" "CHROOT ${TARGET_STATE_DIR}/run/install.sh __chroot_phase --config ${TARGET_STATE_DIR}/run/run.conf --non-interactive" \
    "$(_run --non-interactive)"
assert_not_contains "bez tej opcji nie jest dokładana" "--non-interactive" "$(_run)"
I="${SCRIPT_DIR}/install.sh"

echo "=== Koniec instalacji ==="
# _post <zmienne i zaślepki> — run_post_install z install.sh, bez main
_post() {
    rm -rf "${T}/cel" "${T}/run.skipped"; mkdir -p "${T}/cel/var/log"
    { sed '$d' "${SCRIPT_DIR}/install.sh"
      echo 'mountpoint() { return 0; }; unmount_filesystems() { echo ODMONTOWANE; }; reboot() { echo RESTART; }'
      echo 'dialog_msgbox() { echo "OKNO: $1: $2"; return 1; }; dialog_yesno() { echo "PYTANIE: $1"; return 1; }'
      echo "$1"; echo run_post_install; } > "${K}/install.sh"
    I="${K}/install.sh"; _run "${@:2}"; I="${SCRIPT_DIR}/install.sh"
}
# Kreator na sucho zaczyna od nowa, czyli czyści uwagi poprzedniej próby: swoje, nie prawdziwej
echo "uwaga z prawdziwej instalacji" > "${T}/run.skipped"
{ sed '$d' "${SCRIPT_DIR}/install.sh"; echo 'take_lock() { :; }; init_dialog() { :; }'
  echo 'run_configuration_wizard() { checkpoint_clear; record_problem sucho; echo KREATOR; exit 0; }; main'; } > "${K}/install.sh"
out=$(I="${K}/install.sh"; _run --dry-run)
assert_eq "próba na sucho nie rusza uwag prawdziwej, przerwanej instalacji" "KREATOR uwaga z prawdziwej instalacji" "$(grep -o KREATOR <<< "${out}") $(cat "${T}/run.skipped" 2>/dev/null)"
out=$(_post '') && rc=0 || rc=$?
assert_eq "Esc na ostatnim oknie nie przerywa (dialog zwraca 1)" "0" "${rc}"
assert_contains "udana instalacja" "OKNO: Installation Complete" "${out}"
assert_contains "…odmontowana" "ODMONTOWANE" "${out}"
out=$(_post 'printf "czas\tAdding keyfile\tcmd: x\n" >> "${SKIPPED_LOG}"')
assert_contains "krok pominięty przed chrootem jest zgłoszony" "Adding keyfile" "${out}"
assert_not_contains "…i nie ma słowa o sukcesie" "successfully" "${out}"
assert_true "…a zapis jest w nowym systemie" grep -q "Adding keyfile" "${T}/cel/var/log/slackware-installer-skipped.log"
out=$(_post 'printf "czas\tuseradd\tcmd: x\n" >> "${MOUNTPOINT}/var/log/slackware-installer-skipped.log"')
assert_contains "krok pominięty w chroocie też" "useradd" "${out}"
out=$(_post '' --non-interactive)
assert_not_contains "bez obsługi: żadnych okien" "OKNO" "${out}"
assert_not_contains "…ani pytań" "PYTANIE" "${out}"
assert_not_contains "…ani restartu" "RESTART" "${out}"

echo "=== Błąd w chroocie daje wybór ==="
# W chroocie nie ma init_dialog, a Slackware ma w PATH własny program dialog.
out=$( env -i PATH="${T}/pbin:${PATH}" LIB_DIR="${LIB_DIR}" LOG_FILE=/dev/null SKIPPED_LOG=/dev/null _SLACKWARE_INSTALLER=1 \
    setsid bash -c 'set -Eeuo pipefail; for m in constants logging utils dialog; do source "${LIB_DIR}/${m}.sh"; done
        try "krok" false' 2>&1 < /dev/null || true )
assert_contains "menu tekstowe" "(r)etry" "${out}"
assert_not_contains "bez błędu nieustawionej zmiennej" "DIALOG_CMD" "${out}"

echo "=== Krok niezbędny nie ma w menu pominięcia ==="
_menu() { ( load_libs logging dialog; DIALOG_CMD=bash NON_INTERACTIVE=0 DRY_RUN=0
            dialog_menu() { shift; printf '%s|' "$@" > "${T}/menu"; echo abort; }; "$1" "krok" false ) >/dev/null 2>&1 || true; cat "${T}/menu"; }
assert_contains "try: pominąć wolno" "|continue|Skip this step and continue|" "$(_menu try)"
assert_eq "try_must: nie wolno, reszta bez zmian" \
    "retry|Retry the command|shell|Drop to a shell (type 'exit' to return)|log|View last 50 lines of log|abort|Abort installation|" "$(_menu try_must)"

echo "=== Powód zatrzymania widać na ekranie, nie tylko w logu ==="
out=$( { ( exec 4>&2 2>>"${LOG_FILE}"; die "powód na ekran" ); } 2>&1 || true )
assert_contains "die przy stderr przekierowanym do logu" "powód na ekran" "${out}"

finish
