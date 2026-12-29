#!/usr/bin/env bash
# tests/shellcheck.sh — shellcheck na wszystkich plikach .sh repo
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if ! command -v shellcheck &>/dev/null; then
    echo "ERROR: brak shellcheck" >&2
    exit 1
fi

mapfile -d '' files < <(find . \( -name '*.sh' -o -path './data/system/*' -type f \) -not -name '*.js' -not -path './.git/*' -print0 | sort -z)
echo "Plików: ${#files[@]}"
# Moduły są wczytywane przez install.sh, stąd wyłączenia o nieznanych źródłach
# (1090, 1091) i zmiennych z innych plików (2034, 2154).
shellcheck --shell=bash --severity=warning --exclude=SC1090,SC1091,SC2034,SC2154,SC2155 "${files[@]}"
echo "PASSED: ${#files[@]} plików bez uwag"
