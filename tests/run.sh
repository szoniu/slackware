#!/usr/bin/env bash
# tests/run.sh — wszystkie testy jednostkowe i shellcheck, równolegle
# Usage: tests/run.sh [nazwa...]   np. tests/run.sh config disk
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1

out="$(mktemp -d)"
trap 'rm -rf "${out}"' EXIT

declare -a files=()
if [[ $# -gt 0 ]]; then
    for n in "$@"; do
        if [[ "${n}" == "shellcheck" ]]; then files+=("shellcheck.sh"); else files+=("test_${n}.sh"); fi
    done
else
    files=(test_*.sh shellcheck.sh)
fi

declare -A pid=()
for f in "${files[@]}"; do
    # /dev/null na wejściu: test, który czeka na klawisz, ma paść, a nie wisieć
    timeout 120 bash "${f}" > "${out}/${f}" 2>&1 < /dev/null &
    pid["${f}"]=$!
done

bad=0
for f in "${files[@]}"; do
    rc=0
    wait "${pid[${f}]}" || rc=$?
    # Sam kod 0 nie wystarcza: plik, który przerwał w połowie, nie ma podsumowania
    if [[ ${rc} -eq 0 ]] && grep -qE '^(Passed: [1-9][0-9]*  Failed: 0|PASSED)' "${out}/${f}"; then
        printf 'OK    %-26s %s\n' "${f}" "$(grep -E '^(Passed:|PASSED)' "${out}/${f}" | tail -1)"
    else
        bad=1
        printf 'BŁĄD  %-26s kod %s\n' "${f}" "${rc}"
        grep -E 'FAIL|ERR|error|line [0-9]+:' "${out}/${f}" | head -20 | sed 's/^/        /'
        tail -3 "${out}/${f}" | sed 's/^/      | /'
    fi
done
exit "${bad}"
