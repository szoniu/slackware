#!/usr/bin/env bash
# tests/helpers.sh — wspólne środowisko i asercje. Wczytywany przez test_*.sh.
#
# Każdy plik testu to osobny proces z własnym katalogiem tymczasowym, więc
# testy mogą iść równolegle (tests/run.sh) i niczego po sobie nie zostawiają.
# Te same opcje co w install.sh: bez inherit_errexit testy nie widziały, że
# x=$(funkcja) przerywa instalator, zanim zadziała obsługa błędu.
set -Eeuo pipefail
shopt -s inherit_errexit

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export _SLACKWARE_INSTALLER=1
export SCRIPT_DIR
export LIB_DIR="${SCRIPT_DIR}/lib"
export TUI_DIR="${SCRIPT_DIR}/tui"
export DATA_DIR="${SCRIPT_DIR}/data"
export NON_INTERACTIVE=1
export DRY_RUN=1

T="$(mktemp -d "${TMPDIR:-/tmp}/slackware-test.XXXXXX")"
trap 'rm -rf "${T}"' EXIT
export T
export LOG_FILE="${T}/test.log"
export SKIPPED_LOG="${T}/skipped.log"
export CONFIG_FILE="${T}/config.conf"
export CHECKPOINT_DIR="${T}/checkpoints"
export MOUNTPOINT="${T}/mnt"
: > "${LOG_FILE}"

# load_libs — wczytaj moduły w kolejności z install.sh (albo tylko podane)
load_libs() {
    local m
    local -a all=(constants logging utils resume dialog config hardware livetools disk pkg network
                  initrd bootloader system services clock swap hibernation luks desktop snapshots chroot hooks preset)
    if [[ $# -gt 0 ]]; then all=("$@"); fi
    for m in "${all[@]}"; do source "${LIB_DIR}/${m}.sh"; done
}

PASS=0
FAIL=0
_pass() { echo "  PASS: $1"; (( PASS++ )) || true; }
_fail() { echo "  FAIL: $1"; (( FAIL++ )) || true; }

assert_eq() {
    if [[ "$2" == "$3" ]]; then _pass "$1"; else _fail "$1 — oczekiwano '$2', jest '$3'"; fi
}
assert_contains() {
    if [[ "$3" == *"$2"* ]]; then _pass "$1"; else _fail "$1 — brak '$2' w: ${3:0:300}"; fi
}
assert_not_contains() {
    if [[ "$3" != *"$2"* ]]; then _pass "$1"; else _fail "$1 — jest '$2', a nie powinno"; fi
}
assert_true()  { local d="$1"; shift; if "$@"; then _pass "${d}"; else _fail "${d}"; fi; }
assert_false() { local d="$1"; shift; if "$@"; then _fail "${d}"; else _pass "${d}"; fi; }

# rc_of <polecenie...> — kod wyjścia; w podpowłoce, bo die robi exit
rc_of() { local rc=0; ( "$@" ) >/dev/null 2>&1 || rc=$?; echo "${rc}"; }

# file_mode — "rw-------" z ls, bo składnia stat różni się między GNU a BSD
file_mode() { command ls -ld "$1" | cut -c2-10; }

finish() {
    echo ""
    echo "Passed: ${PASS}  Failed: ${FAIL}"
    [[ ${FAIL} -eq 0 ]]
}
