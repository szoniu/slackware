#!/usr/bin/env bash
# tests/e2e/dwa-dyski.sh <dysk> [ZMIENNA=w...] — drugi dysk z cudzymi systemami zostaje bez zmian
#
# Suma całego drugiego dysku przed i po: obejrzeniu go przez kreator i --resume, instalacji
# przerwanej odcięciem prądu, dokończeniu jej przy ZAMIENIONEJ kolejności dysków i zimnym
# starcie. Na końcu próba kontrolna: zwykłe "mount -o ro" tę sumę zmienia, więc test
# potrafi to wykryć. Przedtem: vm.sh setup i vm.sh drzewo.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
vm()   { bash "${HERE}/vm.sh" "$@"; }
inst() { bash "${HERE}/instalacja.sh" "$@"; }
die()  { echo "dwa-dyski.sh: $*" >&2; exit 1; }
ok()   { if [[ "$2" == "$3" ]]; then echo "  OK   $1: $3"; else die "$1: oczekiwano '$2', jest '$3'"; fi; }
g()    { vm ssh "bash /root/slackware/tests/e2e/w-gosciu.sh $*"; }
bez_zmian() { local s; s=$(g suma_obcego); if [[ "${s}" == "${SUMA}" ]]; then echo "  OK   obcy dysk bez zmian: $1"; else die "OBCY DYSK ZMIENIONY: $1"; fi; }

dysk="${1:?dysk}"; shift
export VM_DRUGI=obcy VM_ZAMIANA=0
vm stop >/dev/null; rm -f "${VM_DIR}/${dysk}".{qcow2,vars.fd} "${VM_DIR}/obcy.qcow2"

echo "== Obcy dysk i nagłe wyłączenie"
inst live "${dysk}" >/dev/null; g obcy_dysk; vm odetnij >/dev/null
inst live "${dysk}" >/dev/null
g stan_obcego
SUMA=$(g suma_obcego)
g podglad | sed 's/^/  /'
bez_zmian "obejrzany przez kreator i --resume"

echo "== Instalacja przerwana"
# Nazwy zamieniają się same między startami, więc cel wskazuje numer seryjny
cel=$(vm ssh 'lsblk -dnro NAME,SERIAL' | awk '$2 == "SLACKWARE-TEST" { print "/dev/" $1 }')
inst konf TARGET_DISK="${cel}" "$@"; 
# Hak w maszynie, nie liczenie pakietów przez SSH: gdy ono na chwilę stanie, instalacja
# zdąży się skończyć
g odetnij pkg_install w 12; inst start
cicho=0
for _ in $(seq 1 200); do
    if vm ssh true 2>/dev/null; then cicho=0; else cicho=$(( cicho + 1 )); fi
    [[ ${cicho} -lt 2 ]] || break
    sleep 1
done
[[ ${cicho} -ge 2 ]] || die "prąd nie zgasł w trakcie instalowania pakietów"

echo "== Kolejność dysków zamieniona"
teraz="${cel}"
for z in 1 0 1; do
    [[ "${teraz}" == "${cel}" ]] || break
    export VM_ZAMIANA="${z}"; vm stop >/dev/null
    inst live "${dysk}" >/dev/null
    teraz=$(vm ssh 'lsblk -dnro NAME,SERIAL' | awk '$2 == "SLACKWARE-TEST" { print "/dev/" $1 }')
done
[[ "${teraz}" != "${cel}" ]] || die "nazwy dysków nie dały się zamienić"
echo "  OK   nasz dysk nazywał się ${cel}, a teraz ${teraz}"
bez_zmian "po instalacji przerwanej odcięciem prądu"
nasz=$(g uuid_naszego); g postep | tail -1 | sed 's/^/  pakietów w dzienniku: /'
inst start --resume; inst czekaj
ok "instalacja dokończona na tym samym dysku, bez formatowania" "${nasz}" "$(g uuid_naszego)"
bez_zmian "po --resume przy zamienionej kolejności"

echo "== Zimny start, w obu kolejnościach"
inst zimny "${dysk}" | tail -1; inst sprawdz | tail -1
VM_ZAMIANA=0; vm stop >/dev/null; inst start_z_dysku "${dysk}" | tail -1

inst live "${dysk}" >/dev/null 2>&1 || { vm stop >/dev/null; inst live "${dysk}" >/dev/null; }
bez_zmian "po dwóch startach zainstalowanego systemu"
g sam_noload
vm ssh 'mkdir -p /k; mount -o ro "$(lsblk -dnpro NAME,SERIAL | awk "\$2 == \"OBCY-DYSK\" { print \$1 }")2" /k && umount /k'
[[ "$(g suma_obcego)" != "${SUMA}" ]] || die "próba kontrolna: zwykłe montowanie do odczytu niczego nie zmieniło, więc ten test niczego nie dowodzi"
echo "  OK   próba kontrolna: samo 'mount -o ro' zmienia obcy ext4"
vm stop >/dev/null
echo "DWA DYSKI OK"
