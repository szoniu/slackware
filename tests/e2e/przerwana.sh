#!/usr/bin/env bash
# tests/e2e/przerwana.sh — aktualizacja z nowym jądrem, prąd odcięty w dziesięciu chwilach, i hibernacja po tym
#
# Przedtem: aktualizacja.sh stary <dysk> LUKS_ENABLED=yes SWAP_TYPE=file SWAP_SIZE_MIB=5120 HIBERNATION=yes
#   przerwana.sh kopie <dysk>             jedna aktualizacja; w każdej chwili kopia dysku, jak po odcięciu prądu
#   przerwana.sh sprawdz <dysk> <chwila>  start z tej kopii: co wstaje, czy hibernacja nie gubi pracy, cofnięcie
#   przerwana.sh calosc <dysk> [chwila...]  kopie i wszystkie chwile, na końcu tabela
#
# Chwile, w kolejności aktualizacji. slackpkg wymienia jądro na końcu, a upgradepkg kasuje stare,
# zanim skrypt nowego zmieni dowiązania i zbuduje initrd:
#   pakiety       wymienione pierwsze pakiety, jądro jeszcze stare
#   grub          program GRUB-a na partycji EFI zapisany od nowa, reszta wymiany GRUB-a w toku
#   polowa        wymienione 40 pakietów, jądro jeszcze stare
#   bez_starego   starego jądra już nie ma, nowe jest
#   przed_initrd  dowiązania wskazują nowe jądro, jego initrd jeszcze nie ma
#   w_initrd      dracut w trakcie
#   po_initrd     nowy initrd jest, a kontrola hibernacji jeszcze nie szła
#   drugi_initrd  wszystkie pakiety nowe, slackpkg-snapshot buduje initrd od nowa
#   menu          slackpkg-snapshot pisze nowe menu obok starego
#   koniec        aktualizacja skończona, bez restartu
# Przed kopią idzie sync. Bez niego btrfs po odcięciu cofa się o całą niezapisaną partię (do 30 s), wszystkie
# chwile od "bez_starego" do "drugi_initrd" wstają na starym jądrze i niczego o sobie nie mówią (31.12.2026).
# Prąd może jednak zgasnąć tuż po takim zapisie, i ten gorszy przypadek jest tutaj. BEZ_SYNC=1 go wyłącza.
#
# Co ma być po każdej: system wstaje sam albo z migawki, na starym albo nowym jądrze. Gdy elogind
# proponuje hibernację, sesja z niej wraca; gdy odmawia, a jądro dostaje polecenie wprost, następny
# start jest czysty. Po cofnięciu każdy plik jest jak przed aktualizacją i hibernacja działa.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
vm()   { bash "${HERE}/vm.sh" "$@"; }
inst() { bash "${HERE}/instalacja.sh" "$@"; }
akt()  { bash "${HERE}/aktualizacja.sh" "$@"; }
hib()  { bash "${HERE}/hibernacja.sh" "$@"; }
die()  { echo "przerwana.sh: $*" >&2; exit 1; }
ok()   { if [[ "$2" == "$3" ]]; then echo "  OK   $1: $3"; else echo "  ŹLE  $1: oczekiwano '$2', jest '$3'"; exit 1; fi; }
CHWILE="pakiety grub polowa bez_starego przed_initrd w_initrd po_initrd drugi_initrd menu koniec"
# Czas, nie treść: pakiety GRUB-a 2.16-4 i 2.16-5 mają te same moduły, więc program wychodzi ten sam
LOADER='stat -c %Y /boot/efi/EFI/Slackware/grubx64.efi'
MOZE='gdbus call --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1 --method org.freedesktop.login1.Manager.CanHibernate'

# W maszynie: kto dochodzi do chwili, pisze jej nazwę na konsolę szeregową. Haki geninitrd i grub.d czekają,
# aż gospodarz zrobi kopię. Obserwator nie zatrzymuje niczego, więc kopia bywa odrobinę późniejsza. Czy to
# dalej ta sama chwila, wychodzi w "sprawdz" z tego, co jest na dysku
CZEKA=" przed_initrd po_initrd drugi_initrd menu "
CZUJNIKI='S="${1% *}"; N="${1#* }"
chwila() { [ -e /run/chwila-$1 ] && return 1; : > /run/chwila-$1; [ -e /run/bez-sync ] || { sync -f /; sync -f /boot/efi; }; echo "@@CHWILA $1@@" > /dev/ttyS0; }
czekaj() { i=0; while [ ! -e /run/dalej-$1 ] && [ $i -lt 600 ]; do sleep 0.1; i=$((i + 1)); done; }
case "$2" in
    pre)  if chwila przed_initrd; then czekaj przed_initrd; ( sleep 4; [ -e /run/chwila-po_initrd ] || chwila w_initrd ) & elif [ ! -e /boot/vmlinuz-$S ] && chwila drugi_initrd; then czekaj drugi_initrd; fi ;;
    post) if chwila po_initrd; then czekaj po_initrd; fi ;;
    menu) if [ -e /run/chwila-drugi_initrd ] && [ -e /boot/grub/grub.cfg.next.new ] && chwila menu; then czekaj menu; fi ;;
    obserwuj)
        : > /run/od-kiedy; R=/var/lib/pkgtools/removed_packages; bylo=$(ls $R | wc -l)
        while :; do
            jest=$(( $(ls $R | wc -l) - bylo ))
            if [ ! -e /boot/vmlinuz-$N ]; then [ $jest -lt 5 ] || chwila pakiety; [ $jest -lt 40 ] || chwila polowa; fi
            if [ -e /boot/vmlinuz-$N ] && [ ! -e /boot/vmlinuz-$S ]; then chwila bez_starego; fi
            [ ! /boot/efi/EFI/Slackware/grubx64.efi -nt /run/od-kiedy ] || chwila grub
            sleep 0.05
        done ;;
esac
exit 0'

kopie() {
    local dysk="$1" stare nowe i c zrobione="" koniec
    akt od_nowa "${dysk}" >/dev/null
    # Haki przed spisem plików i przed migawką, bo mają być takie same po cofnięciu. Bez pliku w /run,
    # którego po odcięciu prądu nie ma, nic nie robią
    vm ssh "for h in pre post; do mkdir -p /etc/geninitrd.d/\$h-install; printf '#!/bin/sh\n[ ! -e /run/czujniki.sh ] || sh /run/czujniki.sh \"\$(cat /run/jadra)\" %s\n' \$h > /etc/geninitrd.d/\$h-install/19-proba.sh; chmod 755 /etc/geninitrd.d/\$h-install/19-proba.sh; done
        printf '#!/bin/sh\n[ ! -e /run/czujniki.sh ] || sh /run/czujniki.sh \"\$(cat /run/jadra)\" menu > /dev/null\nexit 0\n' > /etc/grub.d/09_proba; chmod 755 /etc/grub.d/09_proba"
    akt przygotuj >/dev/null
    stare=$(cat "${VM_DIR}/jadro-przed.txt"); nowe=$(command ls "${VM_DIR}"/drzewo/slackware64/a/kernel-generic-*.txz | sed -E 's/.*kernel-generic-([0-9.]+)-.*/\1/')
    echo "${stare} ${nowe}" > "${VM_DIR}/${dysk}-jadra.txt"
    cp "${VM_DIR}/spis-przed.txt" "${VM_DIR}/${dysk}-spis.txt"; cp "${VM_DIR}/braki-przed.txt" "${VM_DIR}/${dysk}-braki.txt"
    vm ssh "${LOADER}" > "${VM_DIR}/${dysk}-loader.txt"
    ok "przed aktualizacją elogind hibernuje" "('yes',)" "$(vm ssh "${MOZE}")"
    vm ssh "echo '${stare} ${nowe}' > /run/jadra; [ -z '${BEZ_SYNC:-}' ] || : > /run/bez-sync; cat > /run/czujniki.sh" <<< "${CZUJNIKI}"
    vm ssh "nohup sh /run/czujniki.sh '${stare} ${nowe}' obserwuj > /dev/null 2>&1 < /dev/null &
        nohup sh -c 'slackpkg-snapshot --yes; echo KOD \$?; [ -e /run/bez-sync ] || sync; echo @@CHWILA koniec@@ > /dev/ttyS0' > /root/akt.log 2>&1 < /dev/null &"
    echo "== Aktualizacja ${stare} -> ${nowe}, kopie w trakcie"
    koniec=$(( SECONDS + 1200 ))
    while [[ ${SECONDS} -lt ${koniec} && " ${zrobione} " != *" koniec "* ]]; do
        for c in $(grep -aoE '@@CHWILA [a-z_]+@@' "${VM_DIR}/serial.log" | sed 's/@@CHWILA \(.*\)@@/\1/'); do
            [[ " ${zrobione} " != *" ${c} "* ]] || continue
            vm kopia "${dysk}" "${dysk}-${c}"; zrobione+=" ${c}"
            printf '  %-13s %s\n' "${c}" "$(date +%T)"
            [[ "${CZEKA}" == *" ${c} "* ]] || continue
            for i in 1 2 3 4 5 6; do if vm ssh "touch /run/dalej-${c}" 2>/dev/null; then break; fi; [[ ${i} -lt 6 ]] || die "${c}: maszyna nie odpowiada"; sleep 0.5; done
        done
        sleep 0.1
    done
    vm ssh 'tail -4 /root/akt.log' | sed 's/^/    /'
    ok "aktualizacja się udała" "KOD 0" "$(vm ssh 'grep ^KOD /root/akt.log')"
    for c in ${CHWILE}; do [[ " ${zrobione} " == *" ${c} "* ]] || die "chwila ${c} nie nadeszła"; done
    vm stop >/dev/null
}

# _wstal <sekundy>
_wstal() { local k=$(( SECONDS + $1 )); while [[ ${SECONDS} -lt ${k} ]]; do if vm ssh true 2>/dev/null; then return 0; fi; sleep 1; done; return 1; }
# _start <dysk> — zwykły wpis; jak nie wstanie, migawka. Ustawia JAK
_start() {
    vm stop >/dev/null; vm disk "$1" >/dev/null 2>&1; inst otworz >/dev/null
    if _wstal 60; then JAK="sam"; return 0; fi
    vm shot "${VM_DIR}/zrzuty/$1-nie-wstal.png" >/dev/null || true
    akt z_migawki "$1" >/dev/null || die "nie wstaje ani sam, ani z migawki"
    JAK="z migawki"
}

# _na_dysku — co kopia zawiera w @, bez względu na to, z czego wstał system: jądra, initrd i znacznik aktualizacji
_na_dysku() {
    vm ssh 'mkdir -p /run/dysk; mountpoint -q /run/dysk || mount -o ro,subvol=@ "$(findmnt -nro SOURCE / | sed "s/\[.*//")" /run/dysk || exit 1
        cd /run/dysk/boot; ls vmlinuz-[0-9]* | sed s/vmlinuz-//; echo "|"; ls initrd-[0-9]*.img 2>/dev/null | sed "s/initrd-//; s/.img//"; echo "| wpis: $(readlink vmlinuz-generic) $(readlink initrd-generic.img)"
        echo "| znacznik: $(cut -d" " -f2 ../var/lib/slackpkg-snapshot/unfinished 2>/dev/null || echo brak)"; cd /; umount /run/dysk' | paste -sd' ' -
}

sprawdz() {
    local dysk="$1" c="$2" pierwszy stare jadro moze stan n h
    [[ " ${CHWILE} " == *" ${c} "* ]] || die "nie ma takiej chwili: ${c}"
    read -r stare NOWE < "${VM_DIR}/${dysk}-jadra.txt"
    echo "== ${c}"
    vm stop >/dev/null
    cp --reflink=auto "${VM_DIR}/${dysk}-${c}.qcow2" "${VM_DIR}/${dysk}.qcow2"; cp "${VM_DIR}/${dysk}-${c}.vars.fd" "${VM_DIR}/${dysk}.vars.fd"
    cp "${VM_DIR}/${dysk}-wzor.txt" "${VM_DIR}/konf.txt"
    _start "${dysk}"; pierwszy="${JAK}"; jadro=$(vm ssh 'uname -r')
    local dysk_ma; dysk_ma=$(_na_dysku); stan="${dysk_ma##*znacznik: }"
    moze=$(vm ssh "${MOZE}" | sed "s/('\(.*\)',)/\1/")
    # Próba ma widzieć tę chwilę, a nie cofnięty stan sprzed niej ani następną: co wstaje, na jakim jądrze,
    # znacznik aktualizacji, elogind o hibernacji; na dysku jądra, initrd i dowiązania
    local jest="${pierwszy}, ${jadro}, ${stan}, ${moze}; ${dysk_ma%% | znacznik*}" ma loader="zapisany od nowa"
    case "${c}" in
        pakiety|grub|polowa)   ma="sam, ${stare}, running, yes; ${stare} | ${stare} | wpis: vmlinuz-${stare} initrd-${stare}.img" ;;
        bez_starego)           ma="z migawki, ${stare}, running, na; ${NOWE} | ${stare} | wpis: vmlinuz-${stare} initrd-${stare}.img" ;;
        przed_initrd|w_initrd) ma="sam, ${NOWE}, running, yes; ${NOWE} | ${stare} | wpis: vmlinuz-${NOWE} initrd-${stare}.img" ;;
        koniec)                ma="sam, ${NOWE}, brak, yes; ${NOWE} | ${NOWE} | wpis: vmlinuz-${NOWE} initrd-${NOWE}.img" ;;
        *)                     ma="sam, ${NOWE}, running, yes; ${NOWE} | ${NOWE} | wpis: vmlinuz-${NOWE} initrd-${NOWE}.img" ;;
    esac
    if [[ -n "${BEZ_SYNC:-}" ]]; then echo "  ${jest}"; else
        ok "co wstało i co jest na dysku" "${ma}" "${jest}"
        if [[ "$(vm ssh "${LOADER}")" == "$(cat "${VM_DIR}/${dysk}-loader.txt")" ]]; then loader="nietknięty"; fi
        ok "program GRUB-a na partycji EFI" "$(if [[ "${c}" == pakiety ]]; then echo nietknięty; else echo "zapisany od nowa"; fi)" "${loader}"
    fi
    n=$(hib praca)
    if [[ "${moze}" == yes ]]; then
        hib zahibernuj || die "elogind obiecał hibernację, a maszyna się nie wyłączyła"
        _start "${dysk}"; ok "sesja wraca po hibernacji przez elogind" "${n}" "$(hib zywa)"; h="wraca"
    elif hib zahibernuj 'echo disk > /sys/power/state' >/dev/null; then
        _start "${dysk}"; ok "stara sesja nie wstała" "przepadła" "$(hib zywa)"; h="odmowa (wprost: start od zera)"
        # Bez tego "od zera" mogłoby znaczyć, że obrazu nigdy nie było
        ok "…bo initrd porzucił jej obraz" "1" "$(vm ssh 'dmesg | grep -c "was not resumed and is dropped"')"
    else
        ok "jądro też odmawia, praca zostaje" "${n}" "$(hib zywa)"; h="odmowa"
    fi
    # Dopiero teraz: kontrola sama zakłada i zdejmuje zakaz, a liczyło się to, co zastałby użytkownik
    echo "  $(vm ssh 'hibernation-setup check 2>&1 || true' | head -1 | cut -c1-170)"
    # Z migawki ten plik poszedłby do przywróconego systemu
    vm ssh 'rm -f /root/hibernacja.log'
    if [[ "${stan}" == running ]]; then
        ok "ponowna aktualizacja odmawia, z właściwego powodu" "$(if [[ "${JAK}" == sam ]]; then echo 'an upgrade was cut off'; else echo 'not the installed system'; fi) 1" \
            "$(vm ssh 'o=$(slackpkg-snapshot --yes 2>&1); k=$?; grep -oE "an upgrade was cut off|not the installed system" <<< "$o"; echo $k' | paste -sd' ' -)"
        akt cofnij >/dev/null; akt zimny "${dysk}"
        cp "${VM_DIR}/${dysk}-spis.txt" "${VM_DIR}/spis-przed.txt"; cp "${VM_DIR}/${dysk}-braki.txt" "${VM_DIR}/braki-przed.txt"; echo "${stare}" > "${VM_DIR}/jadro-przed.txt"
        akt kontrola
    else
        ok "aktualizacja skończona: nic nie zostało" "There is nothing to upgrade." "$(vm ssh 'slackpkg-snapshot --yes 2>/dev/null' | tail -1)"
        # Proces z pierwszej hibernacji dalej żyje i pisałby do tego samego pliku co następny
        vm ssh sync; akt zimny "${dysk}"
    fi
    ok "na końcu elogind hibernuje" "('yes',)" "$(vm ssh "${MOZE}")"
    n=$(hib praca); hib zahibernuj || die "nie zahibernowała"; akt zimny "${dysk}"
    ok "…i sesja wraca" "${n}" "$(hib zywa)"
    hib caly "${dysk}"
    printf '%-13s | %-10s | %-8s | %-8s | %-32s | OK\n' "${c}" "${pierwszy}" "${jadro}" "${stan}" "${h}" >> "${VM_DIR}/log/${dysk}-tabela.txt"
}

calosc() {
    local dysk="$1" c zle=0; shift
    local -a chwile=("$@"); [[ $# -gt 0 ]] || read -r -a chwile <<< "${CHWILE}"
    kopie "${dysk}"; : > "${VM_DIR}/log/${dysk}-tabela.txt"
    for c in "${chwile[@]}"; do
        # Osobny proces: funkcja w warunku działałaby bez set -e i nieudane cofnięcie nie zatrzymałoby próby
        if ! bash "${BASH_SOURCE[0]}" sprawdz "${dysk}" "${c}"; then zle=1; printf '%-13s | ŹLE\n' "${c}" >> "${VM_DIR}/log/${dysk}-tabela.txt"; fi
    done
    vm stop >/dev/null; echo; cat "${VM_DIR}/log/${dysk}-tabela.txt"
    [[ ${zle} -eq 0 ]] || die "są błędy"
    echo "PRZERWANA AKTUALIZACJA OK"
}

mkdir -p "${VM_DIR}/log" "${VM_DIR}/zrzuty"
cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    kopie|sprawdz|calosc) "${cmd}" "$@" ;;
    *) sed -n '2,28p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
