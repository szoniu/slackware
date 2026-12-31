#!/usr/bin/env bash
# tests/e2e/w-gosciu.sh — ta część instalacja.sh, która działa w maszynie, na live ISO
#
#   uruchom <plik z hasłem> [argumenty]   install.sh bez obsługi, wynik w /root/wynik.log
#   tajemnice                             po instalacji: gdzie zostało hasło i klucz LUKS
#   klucz_ssh                             klucz, sshd i certyfikat dla zimnego startu
#   postep                                ile pakietów ma przerwana instalacja
#   obcy_dysk                             na drugim dysku (vm.sh, VM_DRUGI) cudze systemy, zostawione zamontowane
#   suma_obcego                           sha256 całego drugiego dysku
#   podglad                               to, co kreator i --resume robią z cudzymi partycjami, zanim ktoś coś wybierze
#   kto_trzyma                            dlaczego /dev/mapper/cryptroot nie daje się zamknąć
#   punkt <faza>                          czy przerwana instalacja ma już zapisany punkt tej fazy
#   odetnij <faza> <przed|w|po> <sekundy> hak, który w tej fazie startuje maszynę od nowa bez zapisu (fazy.sh)
#
# Hasło LUKS leży w /root/.haslo. Istnieje tylko w maszynie testowej.
set -uo pipefail
HASLO=/root/.haslo
# Po numerze seryjnym z vm.sh: przy dwóch dyskach nazwa raz jest nasza, raz cudza
dysk_o_numerze() { lsblk -dnro NAME,SERIAL | awk -v s="$1" '$2 == s { print "/dev/" $1; exit }'; }
CZESC="$(dysk_o_numerze SLACKWARE-TEST)"
# Z partycją wymiany system jest na trzeciej
if [[ "$(blkid -s TYPE -o value "${CZESC}2" 2>/dev/null)" == sw* ]]; then CZESC="${CZESC}3"; else CZESC="${CZESC}2"; fi

# cel <opcje> — zamontuj zainstalowany system w /mnt, otwierając kontener, gdy jest
cel() {
    local p="${CZESC}"
    if [[ "$(blkid -s TYPE -o value "${p}")" == crypto_LUKS ]]; then
        cryptsetup open --key-file "${HASLO}" "${p}" proba || exit 1
        p=/dev/mapper/proba
    fi
    local opcje="$1"
    if [[ "$(blkid -s TYPE -o value "${p}")" != btrfs ]]; then opcje=$(sed 's/,\{0,1\}subvol=@//' <<< "${opcje}"); fi
    mount ${opcje:+-o "${opcje}"} "${p}" /mnt || exit 1
}
bez_celu() {
    cd / || exit 1
    umount /mnt
    if [[ -b /dev/mapper/proba ]]; then cryptsetup close proba; fi
}

uruchom() {
    local haslo="$1"; shift
    cd /root || exit 1
    rm -f wynik.log przeciek.log
    # Strażnik: czy hasło pojawia się w argumentach któregokolwiek procesu
    ( while ! grep -qs '^KOD ' wynik.log; do
          if cat /proc/[0-9]*/cmdline 2>/dev/null | tr '\0' ' ' | grep -aF -f "${HASLO}" >/dev/null; then echo przeciek >> przeciek.log; fi
          sleep 0.2
      done ) &
    # Certyfikat serwera testowego przez zmienną curla; instalator o nim nie wie.
    # Drzewo jest zamrożone, stąd duży dopuszczalny wiek listy.
    local kod=0 od=${SECONDS}
    CURL_CA_BUNDLE=/root/serwer.crt PKG_MAX_AGE_DAYS=3650 \
        bash slackware/install.sh "$@" --non-interactive --passphrase-stdin < "${haslo}" > wynik.log 2>&1 || kod=$?
    printf 'CZAS %d min %d s\nKOD %d\n' $(( (SECONDS - od) / 60 )) $(( (SECONDS - od) % 60 )) "${kod}" >> wynik.log
}

tajemnice() {
    local zle=0 p r=/mnt k wzory=/root/.wzory haslo
    # Także w postaci, w jakiej hasło zapisałby config_save (@Q) i try (%q)
    haslo=$(cat "${HASLO}")
    ( umask 077; { printf '%s\n' "${haslo}"; p="${haslo@Q}"; printf '%s\n' "${p:1:-1}"; printf '%q\n' "${haslo}"; } | sort -u > "${wzory}" )
    _zle() { echo "ŹLE: $*"; zle=1; }
    if [[ -s /root/przeciek.log ]]; then _zle "hasło w argumentach procesu"; fi
    if [[ -b /dev/mapper/cryptroot ]]; then _zle "instalator nie zamknął kontenera"; fi
    # /run/overlayfs to te same pliki live ISO drugi raz, razem z /root/.haslo i testami
    p=$(grep -rlaF --exclude-dir=overlayfs -f "${wzory}" /tmp /var/tmp /var/log /run /root/wynik.log 2>/dev/null)
    if [[ -n "${p}" ]]; then _zle "hasło na live ISO: ${p}"; fi
    cel ro
    if [[ -d /mnt/@ ]]; then r=/mnt/@; fi    # btrfs od samej góry; ext4 i xfs nie mają @
    k="${r}/boot/luks-keyfile"
    if [[ ! -s "${r}/etc/shadow" ]]; then _zle "nie widzę zainstalowanego systemu w ${r}"; fi
    p=$(grep -rlaF -f "${wzory}" "${r}"/{etc,var,root,tmp,boot,home} /mnt/@var-log /mnt/@home 2>/dev/null)
    if [[ -n "${p}" ]]; then _zle "hasło w zainstalowanym systemie: ${p}"; fi
    if [[ ! -s "${k}" ]]; then _zle "brak klucza"; fi
    # Subwolumeny btrfs to dla find osobne urządzenia, więc /mnt bez -xdev. Sam klucz ma
    # się znaleźć: bez tego pusty wynik mógłby znaczyć, że szukanie nie działa.
    p=$( { find /tmp /var/tmp /run /root -xdev -type f -size 4096c -exec cmp -s {} "${k}" \; -print
           find /mnt -type f -size 4096c -exec cmp -s {} "${k}" \; -print; } 2>/dev/null | paste -sd' ' -)
    if [[ "${p}" != "${k}" ]]; then _zle "klucz powinien być tylko w ${k}, a jest w: ${p:-nigdzie}"; fi
    bez_celu
    if [[ ${zle} -eq 0 ]]; then echo "hasło i klucz: tylko tam, gdzie mają być"; fi
    return "${zle}"
}

klucz_ssh() {
    cel subvol=@
    if [[ -x /mnt/etc/rc.d/rc.sshd ]]; then bez_celu; echo "instalator zostawił włączone sshd" >&2; exit 1; fi
    mkdir -p /mnt/root/.ssh; chmod 700 /mnt/root/.ssh
    cat /root/.ssh/authorized_keys > /mnt/root/.ssh/authorized_keys
    chmod 755 /mnt/etc/rc.d/rc.sshd
    mkdir -p /mnt/usr/local/share/ca-certificates
    cp /root/serwer.crt /mnt/usr/local/share/ca-certificates/
    sync; bez_celu
}

postep() {
    cel ro,subvol=@
    ( cd /mnt/var/lib/slackware-installer/packages && ls -d started index files; cat installed 2>/dev/null | wc -l )
    bez_celu
}

kto_trzyma() {
    local p n k; n=$(lsblk -dnro MAJ:MIN /dev/mapper/cryptroot 2>/dev/null) || { echo "zamknięty"; return 0; }
    dmsetup info -c --noheadings -o name,open cryptroot; lsblk -nro NAME,TYPE,MOUNTPOINTS /dev/mapper/cryptroot; losetup -a
    for p in /proc/[0-9]*; do
        k=$(tr '\0' ' ' < "${p}/cmdline" 2>/dev/null | cut -c1-90)
        if grep -q cryptroot "${p}/mountinfo" 2>/dev/null; then echo "montowanie: ${p#/proc/} ${k}: $(grep cryptroot "${p}/mountinfo" | awk '{ print $5, $7 }' | head -3 | paste -sd';' -)"; fi
        find "${p}/cwd" "${p}/root" "${p}/exe" "${p}/fd" -type l -printf '%l\n' 2>/dev/null | grep -E '/mnt/slackware|cryptroot' | sort -u | head -2 | sed "s|^|plik: ${p#/proc/} ${k}: |" || true
    done
    echo "numer urządzenia ${n}"
}
punkt() { cel ro,subvol=@; if [[ -e "/mnt/var/lib/slackware-installer/checkpoints/$1" ]]; then echo zapisany; else echo brak; fi; bez_celu; }

# Komputer z innymi systemami, wyłączony nagle: EFI z Windows, trzy Linuksy z otwartym
# dziennikiem, zamknięty kontener z innym hasłem i wymiana
obcy_dysk() {
    local d p n; d=$(dysk_o_numerze OBCY-DYSK); [[ -b "${d}" ]] || exit 1
    command -v mkfs.xfs >/dev/null || xbps-install -Sy xfsprogs >/dev/null 2>&1
    printf 'label: gpt\nsize=200M, type=uefi\nsize=1G\nsize=1G\nsize=1G\nsize=200M\nsize=300M, type=swap\n' | sfdisk -q "${d}" || exit 1
    udevadm settle
    mkfs.vfat "${d}1" >/dev/null; mkfs.ext4 -q "${d}2"; mkfs.xfs -q "${d}3"; mkfs.btrfs -q "${d}4"
    printf 'inne haslo' | cryptsetup luksFormat --batch-mode --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --key-file - "${d}5"
    mkswap "${d}6" > /dev/null
    for n in 1 2 3 4; do
        p="/obcy/${n}"; mkdir -p "${p}"; mount "${d}${n}" "${p}" || exit 1
        if [[ ${n} -eq 4 ]]; then btrfs -q subvolume create "${p}/@"; p+="/@"; fi
        if [[ ${n} -eq 1 ]]; then mkdir -p "${p}/EFI/Microsoft/Boot"; echo windows > "${p}/EFI/Microsoft/Boot/bootmgfw.efi"; continue; fi
        mkdir -p "${p}/etc" "${p}/home/ktos"; echo "PRETTY_NAME=\"Obcy Linux ${n}\"" > "${p}/etc/os-release"
        head -c 20M /dev/urandom > "${p}/home/ktos/dane"
    done
    sync
    # Już po zapisie całości: to jest tylko w dzienniku, gdy zgaśnie światło
    for p in /obcy/2 /obcy/3 /obcy/4/@; do mkdir "${p}/ostatni"; echo x > "${p}/ostatni/plik"; sync "${p}/ostatni/plik" "${p}/ostatni"; done
    # Plik skasowany, ale otwarty: ext4 dokańcza to przy montowaniu, także tylko do odczytu.
    # Zamrożenie wypycha listę takich plików do superbloku.
    exec 8<> "/obcy/2/home/ktos/otwarty"; head -c 1M /dev/urandom >&8; sync; rm "/obcy/2/home/ktos/otwarty"; sync
    fsfreeze -f /obcy/2; fsfreeze -u /obcy/2
    dumpe2fs -h "${d}2" 2>/dev/null | grep -i 'orphan inode'
    echo "obcy dysk: ${d}"
}
stan_obcego() {
    local d; d=$(dysk_o_numerze OBCY-DYSK)
    echo "  obcy: $(for p in 2 3 4 6; do blkid -s TYPE -o value "${d}${p}"; done | paste -sd' ' -); ext4: $(dumpe2fs -h "${d}2" 2>/dev/null | grep -oE 'needs_recovery|orphan_present|First orphan inode.*' | tr -s ' ' | paste -sd', ' -)"
}
# Czy bez --setro na urządzeniu wystarczyłoby samo noload? Na kopii partycji w pamięci.
sam_noload() {
    local p; p="$(dysk_o_numerze OBCY-DYSK)2"
    cp --sparse=always "${p}" /root/kopia.img; local przed po l; przed=$(sha256sum < /root/kopia.img)
    l=$(losetup -f --show /root/kopia.img); mkdir -p /k2; mount -o ro,noload "${l}" /k2 && umount /k2; losetup -d "${l}"; sync
    po=$(sha256sum < /root/kopia.img); rm /root/kopia.img
    if [[ "${przed}" == "${po}" ]]; then echo "  (samo ro,noload tego ext4 nie zmienia)"; else echo "  OK   samo ro,noload zmienia ten ext4, więc urządzenie musi być tylko do odczytu"; fi
}
uuid_naszego() { blkid -s UUID -o value "${CZESC}"; }
suma_obcego() { sha256sum < "$(dysk_o_numerze OBCY-DYSK)" | cut -d' ' -f1; }
podglad() {
    # shellcheck source=/dev/null
    source /root/slackware/tests/helpers.sh; load_libs; DRY_RUN=0
    detect_all_hardware > /dev/null 2>&1
    echo "kreator widzi: ${DETECTED_OSES_SERIALIZED:-nic}"
    _scan_filesystems && echo "ŹLE: --resume coś znalazło: ${RESUME_FOUND_PARTITION}"
    return 0
}

# Hak idzie razem z instalatorem do chroota, więc działa też w fazach wewnętrznych
odetnij() {
    local hak="/root/slackware/hooks/before_$1.sh"
    if [[ "$2" == po ]]; then hak="/root/slackware/hooks/after_$1.sh"; fi
    if [[ "$2" == w ]]; then
        printf '#!/bin/sh\n( sleep %s; echo b > /proc/sysrq-trigger ) > /dev/null 2>&1 < /dev/null &\n' "$3" > "${hak}"
    else
        printf '#!/bin/sh\necho b > /proc/sysrq-trigger\nsleep 60\n' > "${hak}"
    fi
    chmod 755 "${hak}"
}

"$@"
