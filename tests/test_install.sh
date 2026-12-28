#!/usr/bin/env bash
# tests/test_install.sh — prawdziwy install.sh jako osobny proces
#
# Reszta testów wczytuje moduły. Tu sprawdzane jest to, co widać dopiero po
# uruchomieniu całości: bramka, tryby, zmienne środowiska i kolejność faz.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants

I="${SCRIPT_DIR}/install.sh"
# _run <argumenty...> — czyste środowisko, własne ścieżki, bez terminala
_run() {
    env -i PATH="${PATH}" HOME="${T}" TERM=dumb TMPDIR="${T}" \
        LOG_FILE="${T}/run.log" SKIPPED_LOG="${T}/run.skipped" CONFIG_FILE="${T}/run.conf" \
        MOUNTPOINT="${T}/cel" CHECKPOINT_DIR="${CP:-${T}/cp}" CHECKPOINT_DIR_SUFFIX="${T}/w-chroocie" \
        GUM_BACKEND=0 bash "${I}" "$@" 2>&1 < /dev/null
}

echo "=== Niedokończony instalator nie dotyka dysku ==="
cat > "${T}/run.conf" <<'CONF'
TARGET_DISK='/dev/nie-ma-takiego'
FILESYSTEM='btrfs'
HOSTNAME='proba'
TIMEZONE='Europe/Warsaw'
LOCALE='pl_PL.UTF-8'
USERNAME='jan'
ROOT_PASSWORD_HASH='$6$a$b'
USER_PASSWORD_HASH='$6$c$d'
CONF
for mode in "" --install --resume "--install --force --non-interactive"; do
    rc=0
    # shellcheck disable=SC2086  # argumenty mają się rozdzielić
    out=$(_run ${mode}) || rc=$?
    assert_eq "tryb '${mode:-pełny}': kod 1" "1" "${rc}"
    assert_contains "…mówi, czego brakuje i w którym etapie" "pkg_install (stage 1)" "${out}"
    assert_not_contains "…nie zaczyna żadnej fazy" "Phase:" "${out}"
done
assert_false "żaden punkt kontrolny nie powstał" test -e "${T}/cp"

echo "=== Faza w chroocie (próba na sucho) ==="
# Proces zewnętrzny eksportuje CHECKPOINT_DIR ze ścieżką widzianą z live ISO.
# Odziedziczona trafiała w chroocie do /mnt/…/mnt/… (void#36, gentoo#12).
rc=0
out=$(CP="${T}/cel/odziedziczone" _run --dry-run __chroot_phase) || rc=$?
assert_eq "kod 0" "0" "${rc}"
assert_false "nic pod ścieżką odziedziczoną z live ISO" test -e "${T}/cel/odziedziczone"
assert_true "punkty tam, gdzie szuka ich --resume" test -f "${T}/w-chroocie/users"
order=$(grep -o -- '--- Phase: [a-z_]*' <<< "${out}" | awk '{print $3}' | paste -sd' ' -)
assert_eq "kolejność faz wewnętrznych" \
    "system_config users fstab initrd bootloader swap services desktop desktop_build snapshots finalize" "${order}"
expected=$(printf '%s\n' "${CHECKPOINTS[@]}" | sed -n '/^chroot$/,$p' | tail -n +2 | paste -sd' ' -)
assert_eq "…zgodna z listą CHECKPOINTS" "${expected}" "${order}"
out=$(CP="${T}/cel/odziedziczone" _run --dry-run __chroot_phase)
assert_contains "drugi przebieg pomija zrobione" "Skipping users" "${out}"

assert_contains "próba na sucho tylko nazywa kroki" "Would run generate_fstab" "$(CP=x _run --dry-run __chroot_phase; rm -rf "${T}/w-chroocie"; _run --dry-run __chroot_phase)"

# Próba na sucho i pomyłkowe wywołanie poza chrootem nie mogą ruszyć /etc
# maszyny, na której działają. Kroki podmienione są na takie, które zostawiają
# ślad: plik wczytywany przed main przez BASH_ENV tu nie wystarczy, bo moduły
# definiują je później, więc podmieniany jest sam moduł w kopii repo.
K="${T}/kopia"; mkdir -p "${K}"
cp -a "${SCRIPT_DIR}"/{install.sh,lib,tui,data} "${K}/"
{
    for f in "${PLANNED_FUNCTIONS[@]%%:*}" install_staged_wifi_profile system_create_users generate_fstab \
             luks_configure_system setup_periodic_trim verify_luks_discards bootloader_install swap_setup; do
        echo "${f}() { echo ${f} >> '${T}/kroki'; }"
    done
} >> "${K}/lib/preset.sh"
I="${K}/install.sh"
rm -rf "${T}/w-chroocie" "${T}/kroki"
_run --dry-run __chroot_phase >/dev/null
assert_false "próba na sucho nie wywołuje żadnego kroku" test -e "${T}/kroki"
rm -rf "${T}/w-chroocie"
sed -i 's|LOG_FILE="/var/log/|LOG_FILE="'"${T}"'/|; s|SKIPPED_LOG="/var/log/|SKIPPED_LOG="'"${T}"'/|' "${I}"
rc=0; out=$(_run __chroot_phase) || rc=$?
assert_eq "wywołanie poza chrootem: kod 1" "1" "${rc}"
assert_contains "…z powodem" "must run inside the target" "${out}"
assert_false "…i bez żadnego kroku" test -e "${T}/kroki"
# Kontrola: ta sama kopia, gdy / nie jest korzeniem procesu 1, wykonuje kroki.
sed -i "s|PROC1_ROOT:-/proc/1/root|PROC1_ROOT:-${T}|" "${I}"
rc=0; _run __chroot_phase >/dev/null || rc=$?
assert_eq "w chroocie wykonuje wszystkie kroki, w kolejności faz" \
    "0 system_configure install_staged_wifi_profile system_create_users generate_fstab luks_configure_system setup_periodic_trim initrd_build verify_luks_discards bootloader_install swap_setup services_enable desktop_install desktop_build snapshots_setup system_finalize" \
    "${rc} $(paste -sd' ' "${T}/kroki")"
I="${SCRIPT_DIR}/install.sh"

echo "=== Lista faz ==="
source "${LIB_DIR}/logging.sh"
source "${TUI_DIR}/progress.sh"
outer=$(printf '%s\n' "${INSTALL_PHASES[@]%%|*}" | paste -sd' ' -)
assert_eq "fazy zewnętrzne zgodne z CHECKPOINTS" "$(printf '%s\n' "${CHECKPOINTS[@]}" | sed '/^chroot$/q' | paste -sd' ' -)" "${outer}"

echo "=== Podpisu pakietu nie da się pominąć przez try ==="
# try() ma opcję „pomiń ten krok”; weryfikacja nie może przez nią przechodzić.
assert_eq "żadne try nie woła pkg_verify ani gpg" "" \
    "$(grep -rnE '\btry\b.*(pkg_verify|gpg)' "${SCRIPT_DIR}/install.sh" "${SCRIPT_DIR}"/lib "${SCRIPT_DIR}"/tui || true)"

echo "=== Argumenty ==="
assert_contains "--help" "--resume" "$(_run --help)"
rc=0; _run --nie-ma >/dev/null || rc=$?
assert_eq "nieznany argument: kod 1" "1" "${rc}"
rc=0; out=$(_run --dry-run --install --config "${T}/nie-ma.conf") || rc=$?
assert_eq "brak pliku konfiguracji: kod 1" "1" "${rc}"
assert_contains "…z powodem" "Configuration file not found" "${out}"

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

echo "=== Opcje docierają do chroota ==="
# install.sh bez ostatniej linii (main) i z chroot_exec, który wypisuje argumenty
{ sed '$d' "${SCRIPT_DIR}/install.sh"; echo 'chroot_exec() { echo "CHROOT $*"; }; run_chroot_phase'; } > "${K}/install.sh"
I="${K}/install.sh"
assert_contains "--non-interactive" "CHROOT ${TARGET_STATE_DIR}/run/install.sh __chroot_phase --config ${TARGET_STATE_DIR}/run/run.conf --non-interactive" \
    "$(_run --non-interactive)"
assert_not_contains "bez tej opcji nie jest dokładana" "--non-interactive" "$(_run)"
I="${SCRIPT_DIR}/install.sh"

echo "=== Powód zatrzymania widać na ekranie, nie tylko w logu ==="
out=$( { ( exec 4>&2 2>>"${LOG_FILE}"; die "powód na ekran" ); } 2>&1 || true )
assert_contains "die przy stderr przekierowanym do logu" "powód na ekran" "${out}"

finish
