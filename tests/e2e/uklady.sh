#!/usr/bin/env bash
# tests/e2e/uklady.sh [układ...] — co daje klawiatura US na innych układach live ISO
#
#   vm.sh live <dysk> && vm.sh wpusc && uklady.sh us pl de
#
# GRUB czyta klawiaturę jako US. Hasło ustawione na innym układzie otworzy dysk
# tylko wtedy, gdy te same klawisze dają tu te same znaki. Skrypt naciska je po
# kolei (przez QMP) na konsoli maszyny i wypisuje różnice.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
vm() { bash "${HERE}/vm.sh" "$@"; }
[[ $# -gt 0 ]] || set -- us pl de

znaki=""
for (( i = 33; i < 127; i++ )); do
    printf -v osemkowo '%03o' "${i}"
    printf -v znak '%b' "\\${osemkowo}"
    znaki+="${znak}"
done
vm qmp type 'root\n'; sleep 1; vm qmp type 'voidlinux\n'; sleep 2
for uklad in "$@"; do
    vm ssh "loadkeys -C /dev/tty1 us; rm -f /tmp/klawisze"
    vm qmp type 'cat > /tmp/klawisze\n'; sleep 1
    vm ssh "loadkeys -C /dev/tty1 ${uklad}" || { echo "${uklad}: brak układu na live ISO"; continue; }
    # Dwie spacje po każdym znaku: martwy klawisz zjada pierwszą i oddaje sam siebie,
    # druga rozdziela. QEMU kolejkuje klawisze i gubi nadmiar, stąd kawałki z przerwami.
    for (( i = 0; i < ${#znaki}; i += 24 )); do
        vm qmp type "$(sed 's/./&  /g; s/\\/\\\\/g' <<< "${znaki:i:24}")"; sleep 5
    done
    vm qmp key ret; sleep 1; vm qmp key ctrl-d
    for (( i = 0; i < 20; i++ )); do if vm ssh 'test -s /tmp/klawisze'; then break; fi; sleep 1; done
    vm ssh 'cat /tmp/klawisze' > "${TMPDIR:-/tmp}/klawisze.$$"
    python3 - "${uklad}" "${znaki}" "${TMPDIR:-/tmp}/klawisze.$$" <<'PY'
import re
import sys
uklad, znaki, plik = sys.argv[1:]
jest = re.findall(r"(\S+) {1,2}", open(plik, encoding="utf-8", errors="replace").read())
if len(jest) != len(znaki):
    print("%s: odczytane %d z %d klawiszy, porównanie niepewne" % (uklad, len(jest), len(znaki)))
rozne = ["%s->%s" % (a, b or "nic") for a, b in zip(znaki, jest) if a != b]
print("%s: %s" % (uklad, "bez różnic" if not rozne else "%d różnic: %s" % (len(rozne), " ".join(rozne))))
PY
    rm -f "${TMPDIR:-/tmp}/klawisze.$$"
done
vm ssh "loadkeys -C /dev/tty1 us"
