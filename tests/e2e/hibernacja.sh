#!/usr/bin/env bash
# tests/e2e/hibernacja.sh — co się dzieje, gdy z hibernacją coś pójdzie źle
#
# Przedtem: instalacja.sh calosc <dysk> SWAP_TYPE=file SWAP_SIZE_MIB=5120 HIBERNATION=yes ...
# i "hibernacja.sh wzor <dysk>": pozostałe próby zaczynają od tej kopii. Zwykły VGA: z VM_GPU=3d
# jądro odmawia hibernacji. Dobrą drogę sprawdza "pulpit.sh hibernacja", a z programem i tekstem
# na ekranie "pulpit.sh praca".
#
#   hibernacja.sh wzor <dysk>            kopia dysku dla pozostałych prób
#   hibernacja.sh wraca <dysk>           dobra droga: zapis, zimny start, ta sama sesja, dysk cały
#   hibernacja.sh kolejnosc <dysk>       z dziennika initrd: kontener, wznowienie, porzucenie obrazu, montowanie
#   hibernacja.sh kontrolna <dysk>       bez hibernacji: co sprawdzanie dysku mówi po odcięciu i po wyłączeniu
#   hibernacja.sh migawka <dysk>         hibernacja, start z migawki, zmiany na dysku, zwykły start
#   hibernacja.sh cofniecie <dysk>       slackpkg-snapshot rollback: do restartu bez hibernacji, potem działa
#   hibernacja.sh obcy <dysk>            to samo z systemem, który pisze na dysku i gaśnie, zanim włączy wymianę
#   hibernacja.sh bez_haka <dysk>        zepsuty most: initrd, który nie porzuca obrazu. Stara sesja MA wstać na
#                                        zmienionym dysku; inaczej próba "obcy" niczego nie dowodzi
#   hibernacja.sh prad <dysk> [sekundy]  prąd odcięty w trakcie zapisu pamięci
#   hibernacja.sh mala <dysk>            wymiana mniejsza od pamięci: narzędzie, elogind i samo jądro
#   hibernacja.sh zle_miejsce <dysk>     zły resume_offset, potem menu bez resume=
#   hibernacja.sh zmiany <dysk>          co wolno zmienić między ostatnim startem a hibernacją: initrd, GRUB, jądro
#   hibernacja.sh jadro <dysk>           aktualizacja z nowym jądrem: do restartu bez hibernacji, potem działa.
#                                        Obie: dysk z "aktualizacja.sh stary" i HIBERNATION=yes
#   hibernacja.sh cudza_sesja <dysk>     na drugim dysku (VM_DRUGI, z dwa-dyski.sh) leży zapisana sesja innego
#                                        systemu: nasz start jej nie wczytuje i nie kasuje. Hibernacja włączona albo nie
#   hibernacja.sh dysk <dysk>            sam odczyt: btrfs check albo e2fsck z live ISO
#   hibernacja.sh caly <dysk>            to samo po zwykłym wyłączeniu działającej maszyny; pada, gdy coś jest nie tak
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
vm()   { bash "${HERE}/vm.sh" "$@"; }
inst() { bash "${HERE}/instalacja.sh" "$@"; }
akt()  { bash "${HERE}/aktualizacja.sh" "$@"; }
die()  { echo "hibernacja.sh: $*" >&2; exit 1; }
ok()   { if [[ "$2" == "$3" ]]; then echo "  OK   $1: $3"; else echo "  ŹLE  $1: oczekiwano '$2', jest '$3'"; exit 1; fi; }
haslo() { if grep -q '^LUKS_ENABLED=yes' "${VM_DIR}/konf.txt"; then inst otworz >/dev/null; fi; }
zimny() { vm stop >/dev/null 2>&1; inst start_z_dysku "$1" 2>/dev/null | tail -1; }

wzor() {
    zimny "$1"; vm ssh 'hibernation-setup check; sync' ; vm stop >/dev/null
    cp --reflink=auto "${VM_DIR}/$1.qcow2" "${VM_DIR}/$1-hib.qcow2"
    cp "${VM_DIR}/$1.vars.fd" "${VM_DIR}/$1-hib.vars.fd"; cp "${VM_DIR}/konf.txt" "${VM_DIR}/$1-hib.txt"
}
od_nowa() {
    vm stop >/dev/null 2>&1
    cp --reflink=auto "${VM_DIR}/$1-hib.qcow2" "${VM_DIR}/$1.qcow2"
    cp "${VM_DIR}/$1-hib.vars.fd" "${VM_DIR}/$1.vars.fd"; cp "${VM_DIR}/$1-hib.txt" "${VM_DIR}/konf.txt"
    zimny "$1"
    # Narzędzia z tego drzewa, nie z dnia, w którym powstał wzór
    tar -C "${HERE}/../../data/system" -cf - hibernation-setup slackpkg-snapshot 43_slackpkg-snapshot drop-image.sh | vm ssh 'd=$(mktemp -d) && tar -C "$d" -xf - &&
        install -m 755 "$d/hibernation-setup" /usr/local/sbin/ && install -m 755 "$d/43_slackpkg-snapshot" /etc/grub.d/ && install -m 755 "$d/slackpkg-snapshot" /usr/local/sbin/ &&
        mkdir -p /etc/dracut/hooks/pre-mount && install -m 755 "$d/drop-image.sh" /etc/dracut/hooks/pre-mount/11-drop-image.sh && rm -r "$d" && hibernation-setup on | tail -1; sync'
}
# praca — coś, co żyje tylko w pamięci: plik w /run i proces z liczbą, której nie ma na dysku
praca() { vm ssh 'n=$RANDOM$RANDOM; echo $n > /run/niezapisana-praca; setsid sh -c "x=$n; while :; do echo \$x > /run/z-procesu; sleep 1; done" > /dev/null 2>&1 < /dev/null & sleep 2; cat /run/niezapisana-praca'; }
zywa()  { vm ssh 'rm -f /run/z-procesu; sleep 2; cat /run/z-procesu 2>/dev/null || echo przepadła'; }
# zahibernuj [polecenie] — i poczekaj, aż maszyna się wyłączy
zahibernuj() {
    local i; vm ssh "sync; nohup sh -c 'sleep 1; ${1:-loginctl hibernate}' > /root/hibernacja.log 2>&1 < /dev/null &"
    for i in $(seq 1 90); do vm stan >/dev/null || { echo "  pamięć zapisana, maszyna wyłączona po ${i} s"; return 0; }; sleep 1; done
    return 1
}
# dysk — z live ISO, bez montowania; ocenia program, który sprawdza system plików. Przedtem
# maszyna ma się wyłączyć jak zwykle: po odcięciu prądu btrfs check zgłasza niedokończony
# dziennik (csum missing in log) także na zdrowym dysku, bez hibernacji (próba "kontrolna")
wylacz() {
    local i; vm stan >/dev/null 2>&1 || return 0
    vm ssh 'nohup sh -c "sleep 1; poweroff" > /dev/null 2>&1 < /dev/null &' 2>/dev/null || return 0
    for i in $(seq 1 60); do vm stan >/dev/null || return 0; sleep 1; done
    echo "  (maszyna nie wyłączyła się sama w 60 s)" >&2
}
dysk() {
    vm stop >/dev/null 2>&1; vm live "$1" >/dev/null 2>&1; vm wpusc >/dev/null
    sed -n 's/^HASLO_LUKS="\(.*\)" .*/\1/p' "${HERE}/instalacja.sh" | tr -d '\n' | vm ssh 'umask 077; cat > /root/.haslo'
    local wy; wy=$(vm ssh 'd=$(lsblk -dnrpo NAME,SERIAL | awk "\$2 == \"SLACKWARE-TEST\" { print \$1 }"); p=${d}2; for k in ${d}?; do t=$(blkid -s TYPE -o value $k); case $t in crypto_LUKS|btrfs|ext4|xfs) p=$k ;; esac; done
        if [ "$(blkid -s TYPE -o value $p)" = crypto_LUKS ]; then cryptsetup open --key-file /root/.haslo $p proba || exit 9; p=/dev/mapper/proba; fi
        case $(blkid -s TYPE -o value $p) in
            btrfs) btrfs check --readonly $p > /root/check.log 2>&1; k=$?; mkdir -p /m; mount -o ro $p /m 2>>/root/check.log && btrfs scrub start -Br /m >> /root/check.log 2>&1; s=$?; umount /m; echo "btrfs check: $k, scrub: $s" ;;
            ext4)  e2fsck -fn $p > /root/check.log 2>&1; echo "e2fsck: $?" ;;
            xfs)   xfs_repair -n $p > /root/check.log 2>&1; echo "xfs_repair: $?" ;;
        esac; [ -b /dev/mapper/proba ] && cryptsetup close proba; grep -iE "error|mismatch|failed|corrupt" /root/check.log | grep -v "no error" | head -6 >&2')
    vm stop >/dev/null; echo "${wy}"
}
caly() { local w; wylacz; w=$(dysk "$1" 2>"${VM_DIR}/log/hib-dysk.log"); [[ "${w}" == "btrfs check: 0, scrub: 0" || "${w}" == "e2fsck: 0" || "${w}" == "xfs_repair: 0" ]] || { cat "${VM_DIR}/log/hib-dysk.log"; die "system plików uszkodzony: ${w}"; }; echo "  OK   system plików cały: ${w}"; }

wraca() {
    od_nowa "$1"; local n; n=$(praca); zahibernuj || die "nie zahibernowała"; zimny "$1"
    ok "sesja wraca" "${n}" "$(zywa)"; caly "$1"; echo "WRACA OK"
}
kolejnosc() {
    od_nowa "$1"
    # rd.debug: powłoka initrd zapisuje każde swoje polecenie. Samo jądro milczy, gdy obrazu nie ma
    vm ssh 'echo "GRUB_CMDLINE_LINUX=\"\${GRUB_CMDLINE_LINUX} rd.debug\"" > /etc/default/grub.d/zzz-proba.cfg; grub-mkconfig -o /boot/grub/grub.cfg 2>/dev/null; sync'
    zimny "$1"
    vm ssh 'cat /run/initramfs/init.log' > "${VM_DIR}/log/hib-kolejnosc.log"
    # Pierwsze wystąpienie każdego zdarzenia, w kolejności z dziennika
    local wynik; wynik=$(awk '
        !k && /[:+] cryptsetup .*(luksOpen|open)/   { k = 1; print "kontener" }
        !w && /resume\.sh.*: readlink -fn/          { w = 1; print "wznowienie" }
        !p && /_drop_image\): dd /                  { p = 1; print "porzucenie" }
        !m && /[:+] mount -t (btrfs|ext4|xfs) /     { m = 1; print "montowanie" }' "${VM_DIR}/log/hib-kolejnosc.log" | paste -sd' ' -)
    ok "initrd, z dziennika" "$(if grep -q '^LUKS_ENABLED=yes' "${VM_DIR}/konf.txt"; then echo 'kontener '; fi)wznowienie porzucenie montowanie" "${wynik}"
}

# obcy_start <dysk> — start, który nie wznawia, ale zapisuje na dysku; jak migawka albo system ratunkowy
WPIS='menuentry "proba" {
$(sed -n "/^menuentry /,/^}/p" /boot/grub/grub.cfg | awk "/^}/ { exit } NR > 1" | sed -E "s#^([[:space:]]*linux.*)#\1 noresume init=/root/psuj.sh#")
}'
przygotuj_obcy() {
    vm ssh "cat > /root/psuj.sh; chmod 755 /root/psuj.sh" <<'PSUJ'
#!/bin/bash
# Zamiast init: zapisuje, kasuje i startuje maszynę od nowa, zanim cokolwiek włączy wymianę
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
mount -o remount,rw /; mount -t proc proc /proc 2>/dev/null
for i in $(seq 1 400); do head -c 300000 /dev/urandom > "/opt/obcy-$i"; done
rm -rf /usr/doc /usr/man; sync
# Wiele zapisów z rzędu, jak w dzień pracy: btrfs pisze w nowe miejsca, a zwolnione zajmuje dopiero po chwili
for r in $(seq 1 60); do
    mkdir "/opt/r$r"; for i in $(seq 1 1200); do echo "$r $i $RANDOM" > "/opt/r$r/$i"; done; sync
    rm -rf "/opt/r$(( r - 2 ))"; sync
done
sync; echo "psuj: zapisane" > /dev/kmsg; echo zapisane > /opt/obcy-koniec; sync; sleep 1
echo 1 > /proc/sys/kernel/sysrq; echo o > /proc/sysrq-trigger; sleep 60
PSUJ
    vm ssh "cat > /boot/grub/custom.cfg <<K
${WPIS}
K
grep -c 'noresume init=/root/psuj.sh' /boot/grub/custom.cfg; sync" | sed 's/^/  wpisów obcego startu: /'
}
obcy_start() {
    vm disk "$1" >/dev/null 2>&1; haslo
    local i; for i in $(seq 1 100); do if grep -aF 'proba' "${VM_DIR}/serial.log" >/dev/null; then break; fi; sleep 0.2; done
    # Od końca: migawki (gdy są), "Detect and boot other operating systems", nasz wpis
    vm qmp key end; sleep 0.5; vm qmp key up; sleep 0.5
    if grep -aF 'Snapshots of the system' "${VM_DIR}/serial.log" >/dev/null; then vm qmp key up; sleep 0.5; fi
    vm shot "${VM_DIR}/hib-menu.png" >/dev/null; vm qmp key ret
    for i in $(seq 1 240); do vm stan >/dev/null || { echo "  obcy start zapisał na dysku i wyłączył maszynę"; return 0; }; sleep 1; done
    vm shot "${VM_DIR}/hib-blad.png" >/dev/null; die "obcy start się nie skończył (hib-blad.png)"
}

kontrolna() {
    od_nowa "$1"; vm ssh 'for i in $(seq 1 200); do head -c 300000 /dev/urandom > /home/obcy-$i; done; sync'
    zimny "$1"; echo "  bez hibernacji, odcięta: $(dysk "$1" 2>&1 | paste -sd'|' - | cut -c1-250)"
    zimny "$1"; caly "$1"; echo "KONTROLNA OK"
}
migawka() {
    od_nowa "$1"; vm ssh 'slackpkg-snapshot create | tail -1; sync'
    local n; n=$(praca); zahibernuj || die "nie zahibernowała"
    akt z_migawki "$1"
    ok "działa system z migawki" "/@snapshots" "$(vm ssh 'findmnt -nro FSROOT / | cut -d/ -f1-2')"
    ok "initrd porzucił zapisaną sesję" "1" "$(vm ssh 'dmesg | grep -c "was not resumed and is dropped"')"
    ok "z migawki elogind nie hibernuje" "no" "$(vm ssh 'gdbus call --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1 --method org.freedesktop.login1.Manager.CanHibernate' | sed "s/('\(.*\)',)/\1/; s/^na$/no/")"
    vm ssh 'for i in $(seq 1 200); do head -c 300000 /dev/urandom > /home/obcy-$i; done; sync'
    zimny "$1"
    ok "zwykły start: od zera, nie ze starego obrazu" "przepadła" "$(zywa)"
    ok "…a to, co zapisała migawka, jest" "200" "$(vm ssh 'ls /home | grep -c obcy')"
    caly "$1"; echo "MIGAWKA OK (praca ${n} przepadła, tak jak ma być)"
}
MOZE='gdbus call --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1 --method org.freedesktop.login1.Manager.CanHibernate'
cofniecie() {
    od_nowa "$1"; local m n; vm ssh 'slackpkg-snapshot create >/dev/null; sync'; m=$(vm ssh 'slackpkg-snapshot list' | awk '/-manual/ { print $1; exit }')
    ok "przed cofnięciem elogind hibernuje" "('yes',)" "$(vm ssh "${MOZE}")"
    vm ssh "slackpkg-snapshot --yes rollback ${m}" | tail -2 | head -1
    ok "po cofnięciu, a przed restartem: odmawia" "('no',)" "$(vm ssh "${MOZE}")"
    vm ssh sync; wylacz; zimny "$1"
    ok "po restarcie znów hibernuje" "('yes',)" "$(vm ssh "${MOZE}")"
    n=$(praca); zahibernuj || die "nie zahibernowała"; zimny "$1"
    ok "cofnięty system wstaje z hibernacji" "${n}" "$(zywa)"
    caly "$1"; echo "COFNIĘCIE OK"
}
obcy() {
    od_nowa "$1"; przygotuj_obcy; praca >/dev/null; zahibernuj || die "nie zahibernowała"
    obcy_start "$1"; zimny "$1"
    ok "po obcym zapisie: start od zera" "przepadła" "$(zywa)"
    ok "…z tym, co tamten zapisał" "401 r59 r60" "$(vm ssh 'ls /opt | grep -c obcy; ls -d /opt/r* | sed s,/opt/,,' | paste -sd' ' -)"
    caly "$1"; echo "OBCY START OK"
}
bez_haka() {
    od_nowa "$1"; przygotuj_obcy
    # Sam moduł resume dracuta, jak w poradnikach. Blokadę zakłada wtedy nasza kontrola, więc hibernuje jądro wprost
    vm ssh "rm /etc/dracut.conf.d/zz-drop-image.conf; geninitrd 2>&1 | grep 'Hibernation is off'; sync"
    praca >/dev/null; zahibernuj 'echo disk > /sys/power/state' || die "nie zahibernowała"
    obcy_start "$1"
    vm disk "$1" >/dev/null 2>&1; haslo; sleep 25
    local stara; stara=$(vm ssh 'cat /run/z-procesu 2>/dev/null; ls /opt | grep -c obcy' 2>/dev/null | paste -sd' ' -) || true
    vm shot "${VM_DIR}/hib-bez-haka.png" >/dev/null || true
    # Pierwsza liczba: proces sprzed hibernacji. Druga: pliki obcego startu, których obudzony system nie widzi
    echo "  proces sprzed hibernacji i pliki obcego startu: ${stara:-maszyna nie odpowiada}"
    vm ssh 'echo 3 > /proc/sys/vm/drop_caches; find / -xdev -type f -exec md5sum {} + > /dev/null 2>/root/odczyt.log; wc -l < /root/odczyt.log; for i in $(seq 1 50); do head -c 300000 /dev/urandom > /home/dalej-$i; done; sync; dmesg | grep -iE "btrfs.*(error|transid|corrupt|csum)" | tail -4' 2>&1 | cut -c1-160 | sed 's/^/    /' || true
    wylacz
    local w; w=$(dysk "$1" 2>"${VM_DIR}/log/hib-bez-haka.log"); echo "  po zwykłym wyłączeniu: ${w}"; head -5 "${VM_DIR}/log/hib-bez-haka.log" | cut -c1-160
    [[ "${stara}" =~ ^[0-9]+\ [0-9]+$ ]] || die "bez haka stary obraz nie wstał: próba nie widzi tego, przed czym ma chronić"
    echo "MOST: bez porzucenia obrazu system wstaje ze starej pamięci na zmienionym dysku"
}

# Ile miejsca zajmuje plik z dyskiem maszyny. Wymiana jest w nim pusta, więc zapis pamięci widać jako przyrost
zajete() { echo $(( $(stat -c %b "${VM_DIR}/$1.qcow2") / 2048 )); }
prad() {
    local dysk="$1" t wynik od calosc="" trafione=0; shift; [[ $# -gt 0 ]] || set -- 2.5 3.5 4.5
    # Pierwszy przebieg bez odcięcia: ile zajmuje cały obraz
    for t in caly "$@"; do
        od_nowa "${dysk}"
        # Losowe dane: nie dają się spakować, więc zapis trwa dłużej
        vm ssh 'mkdir -p /tmp/ram && mount -t tmpfs -o size=2500M tmpfs /tmp/ram && head -c 2200M /dev/urandom > /tmp/ram/x'
        praca >/dev/null; vm ssh sync; sleep 2; od=$(zajete "${dysk}")
        if [[ "${t}" == caly ]]; then
            zahibernuj || die "nie zahibernowała"
            calosc=$(( $(zajete "${dysk}") - od )); echo "  cały obraz: ${calosc} MiB na dysku"; continue
        fi
        vm ssh 'nohup sh -c "loginctl hibernate" > /dev/null 2>&1 < /dev/null &'
        sleep "${t}"
        if ! vm stan >/dev/null; then wynik="zapis skończony przed odcięciem"; else vm odetnij >/dev/null; wynik="prąd odcięty"; fi
        od=$(( $(zajete "${dysk}") - od ))
        if [[ "${wynik}" == prąd* && ${od} -gt $(( calosc / 20 )) && ${od} -lt $(( calosc * 19 / 20 )) ]]; then trafione=$(( trafione + 1 )); fi
        zimny "${dysk}"
        echo "  po ${t} s: ${wynik}, na dysku ${od} z ${calosc} MiB obrazu; praca: $(zywa)"
        ok "wymiana działa dalej" "1" "$(vm ssh 'grep -cE " (file|partition)|[[:space:]](file|partition)[[:space:]]" /proc/swaps')"
        caly "${dysk}"
    done
    [[ ${trafione} -gt 0 ]] || die "żadne odcięcie nie trafiło w środek zapisu: podaj inne czasy"
    echo "PRĄD OK: w środek zapisu trafiło ${trafione} z $#"
}

# Wymiana 1500 MiB i samo jądro ustawione na nią, z pominięciem naszego narzędzia i elogind
mala_wymiana() {
    od_nowa "$1"
    vm ssh 'swapoff /swap/swapfile; rm /swap/swapfile; btrfs filesystem mkswapfile --size 1500m /swap/swapfile > /dev/null && swapon /swap/swapfile'
    vm ssh 'btrfs inspect-internal map-swapfile -r /swap/swapfile > /sys/power/resume_offset; lsblk -dnro MAJ:MIN /dev/mapper/cryptroot > /sys/power/resume'
}
mala() {
    # Próba kontrolna: ta sama wymiana przy pustej pamięci wystarcza. Bez niej odmowa niżej mogłaby mieć inny powód
    mala_wymiana "$1"; praca > /dev/null
    zahibernuj 'echo disk > /sys/power/state' || die "jądro odmawia też przy pustej pamięci: próba nie mierzy braku miejsca"
    mala_wymiana "$1"
    ok "narzędzie odmawia i mówi dlaczego" "hibernation-setup: the swap area has 1500 MiB, the memory 4908 MiB - it has to be at least as large - hibernation is off now" "$(vm ssh 'hibernation-setup on 2>&1 || true')"
    ok "kontrola zakłada blokadę" "Hibernation is off" "$(vm ssh 'hibernation-setup check || true' | cut -d: -f1)"
    ok "elogind jej nie proponuje" "('no',)" "$(vm ssh 'gdbus call --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1 --method org.freedesktop.login1.Manager.CanHibernate')"
    local n mib; n=$(praca)
    # 3000 MiB: jądro samo zapełnia wymianę, zanim zacznie zapis. 1800 MiB: miejsce kończy się w połowie obrazu.
    # Dane losowe, bo zwykłe jądro pakuje i mieszczą się mimo wszystko
    for mib in 3000 1800; do
        vm ssh "mkdir -p /tmp/ram; mountpoint -q /tmp/ram || mount -t tmpfs -o size=3500M tmpfs /tmp/ram; rm -f /tmp/ram/x; swapoff /swap/swapfile; swapon /swap/swapfile; dmesg -C; head -c ${mib}M /dev/urandom > /tmp/ram/x"
        ok "samo jądro, ${mib} MiB danych: odmowa" "nie" "$(vm ssh 'timeout 60 sh -c "echo disk > /sys/power/state" 2>/dev/null && echo tak || echo nie')"
        vm ssh 'dmesg' > "${VM_DIR}/log/hib-mala-${mib}.log"
        grep -E 'PM: (Image|Cannot|Not|Error|Wrote)|Allocated .* kbytes' "${VM_DIR}/log/hib-mala-${mib}.log" | tail -4 | cut -c1-110 || true
        ok "…a system działa dalej, z pracą" "${n}" "$(zywa)"
    done
    vm ssh 'rm /tmp/ram/x; sync'
    caly "$1"; echo "MAŁA WYMIANA OK"
}

zle_miejsce() {
    od_nowa "$1"
    vm ssh 'sed -i -E "s/resume_offset=([0-9]+)/resume_offset=1\1/g" /boot/grub/grub.cfg; sync'; zimny "$1"
    ok "zły resume_offset: elogind nie hibernuje" "nie" "$(vm ssh 'gdbus call --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1 --method org.freedesktop.login1.Manager.CanHibernate' | grep yes >/dev/null && echo tak || echo nie)"
    local n; n=$(praca)
    if zahibernuj 'echo disk > /sys/power/state'; then echo "  samo jądro zapisało pamięć mimo złego numeru"; zimny "$1"; echo "  po starcie praca: $(zywa) (było ${n})"
    else echo "  samo jądro też odmawia, praca: $(zywa) (było ${n})"; fi
    caly "$1"
    od_nowa "$1"; vm ssh 'sed -i -E "s/ resume(_offset)?=[^ ]*//g" /boot/grub/grub.cfg; hibernation-setup check || true; rm /etc/elogind/sleep.conf.d/10-no-hibernation.conf; sync'; zimny "$1"
    praca >/dev/null
    if zahibernuj; then zimny "$1"; ok "menu bez resume=, blokada zdjęta ręcznie: start od zera" "przepadła" "$(zywa)"; fi
    caly "$1"
    # Obraz bez resume= porzuca dopiero swapon; następny start już z resume= nie może z niego wstać
    zimny "$1"; vm ssh 'hibernation-setup on | tail -1; sync'; zimny "$1"
    ok "po przywróceniu resume=: od zera, bez starego obrazu" "przepadła" "$(zywa)"
    caly "$1"; echo "ZŁE MIEJSCE OK"
}

# _wgraj_narzedzia — do systemu ze starszego drzewa; aktualizacja.sh wgrywa resztę
_wgraj_narzedzia() {
    akt od_nowa "$1" | tail -1
    tar -C "${HERE}/../../data/system" -cf - hibernation-setup drop-image.sh | vm ssh 'd=$(mktemp -d) && tar -C "$d" -xf - && install -m 755 "$d/hibernation-setup" /usr/local/sbin/ &&
        mkdir -p /etc/dracut/hooks/pre-mount && install -m 755 "$d/drop-image.sh" /etc/dracut/hooks/pre-mount/11-drop-image.sh; hibernation-setup on | tail -1; sync'
    zimny "$1"; akt przygotuj >/dev/null
}
# po_zmianie <dysk> <opis> <polecenie> — zmiana bez restartu, hibernacja z pominięciem elogind i start
po_zmianie() {
    local n; _wgraj_narzedzia "$1" >/dev/null; vm ssh "$3" 2>&1 | tail -2 | cut -c1-150 | sed 's/^/    /'
    n=$(praca); zahibernuj 'echo disk > /sys/power/state' || die "nie zahibernowała"; zimny "$1" >/dev/null
    echo "  $2: $([[ "$(zywa)" == "${n}" ]] && echo 'sesja wraca' || echo 'SESJA PRZEPADA'), jądro $(vm ssh 'uname -r')"
    vm ssh 'dmesg | grep -iE "mismatch|inconsistent|Failed to load|resume failed" | tail -3 | cut -c1-120' | sed 's/^/    /'
}
zmiany() {
    po_zmianie "$1" "bez zmian" 'true'
    po_zmianie "$1" "nowy initrd" 'geninitrd >/dev/null 2>&1; ls -l /boot/initrd-7*; sync'
    po_zmianie "$1" "nowy GRUB" 'cd /tmp && slackpkg update >/dev/null 2>&1; slackpkg -batch=on -default_answer=y upgrade grub 2>&1 | grep -i upgraded; /boot/grub/grub-install-slackware.sh 2>&1 | tail -1; sync'
    po_zmianie "$1" "nowe jądro" 'slackpkg update >/dev/null 2>&1; slackpkg -batch=on -default_answer=y upgrade kernel-generic 2>&1 | grep -i upgraded; ls /boot/vmlinuz-7*; sync'
}

jadro() {
    _wgraj_narzedzia "$1"; akt aktualizuj 6
    echo "  działa $(vm ssh 'uname -r'), na dysku $(vm ssh 'readlink /boot/vmlinuz-generic')"
    ok "do restartu elogind odmawia" "('no',)" "$(vm ssh "${MOZE}")"
    ok "…i wiadomo dlaczego" "tak" "$(vm ssh 'hibernation-setup check || true' | grep -E 'restart' >/dev/null && echo tak || echo nie)"
    vm ssh sync; wylacz; zimny "$1"
    ok "po restarcie hibernuje" "('yes',)" "$(vm ssh "${MOZE}")"
    local n; n=$(praca); zahibernuj || die "nie zahibernowała"; zimny "$1"
    ok "nowe jądro wstaje z hibernacji" "${n}" "$(zywa)"
    caly "$1"; echo "JĄDRO OK: $(vm ssh 'uname -r' 2>/dev/null || true)"
}

# Znak zapisuje działający system, nie live ISO: initrd z dracutem na live ISO sam takie sesje kasuje
cudza_sesja() {
    export VM_DRUGI="${VM_DRUGI:-obcy}"; zimny "$1"
    local p='p=$(lsblk -dnrpo NAME,SERIAL | awk "\$2 == \"OBCY-DYSK\" { print \$1 }")6; [ -b $p ] || { echo "nie ma partycji $p"; exit 1; }; ' przed
    przed=$(vm ssh "${p}"'printf "SWAPSPACE2S1SUSPEND\\0" | dd of=$p bs=1 seek=4076 conv=notrunc,fsync status=none; blkid -p -s TYPE -o value $p; sha256sum < $p' | paste -sd' ' -)
    [[ "${przed}" == swsuspend* ]] || die "znak zapisanej sesji się nie zapisał: ${przed}"
    vm ssh sync; wylacz; zimny "$1"
    ok "cudza zapisana sesja nietknięta po naszym starcie" "${przed}" "$(vm ssh "${p}"'blkid -p -s TYPE -o value $p; sha256sum < $p' | paste -sd' ' -)"
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    wzor|od_nowa|praca|zywa|zahibernuj|wraca|kolejnosc|kontrolna|cofniecie|migawka|obcy|bez_haka|prad|mala|zle_miejsce|zmiany|jadro|cudza_sesja|dysk|caly) "${cmd}" "$@" ;;
    *) sed -n '2,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
